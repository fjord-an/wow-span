import AppKit

let spanVendor: UInt32 = 0xF0F0

func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
}

struct SpanDisplay: Equatable {
    let uuid: String
    let id: CGDirectDisplayID
    let name: String
    let bounds: CGRect
    let isMain: Bool

    var title: String { "\(name) — \(Int(bounds.width))×\(Int(bounds.height))\(isMain ? " (Main)" : "")" }

    static func connected() -> [Self] {
        NSScreen.screens.compactMap { screen -> Self? in
            guard let id = displayID(screen),
                  !(CGDisplayVendorNumber(id) == spanVendor && CGDisplayModelNumber(id) == 1 && CGDisplaySerialNumber(id) == 1),
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            return Self(uuid: CFUUIDCreateString(nil, uuid) as String, id: id,
                        name: screen.localizedName, bounds: CGDisplayBounds(id), isMain: id == CGMainDisplayID())
        }.sorted { ($0.bounds.minX, $0.bounds.minY, $0.id) < ($1.bounds.minX, $1.bounds.minY, $1.id) }
    }
}

struct DisplaySelection: Equatable {
    let game: String
    let offhand: String
    let gameOnLeft: Bool

    init(game: String, offhand: String, gameOnLeft: Bool) {
        self.game = game
        self.offhand = offhand
        self.gameOnLeft = gameOnLeft
    }

    init?(stored: [String]) {
        guard stored.count == 3, ["left", "right"].contains(stored[2]) else { return nil }
        self.init(game: stored[0], offhand: stored[1], gameOnLeft: stored[2] == "left")
    }

    var stored: [String] { [game, offhand, gameOnLeft ? "left" : "right"] }

    static func automatic(in displays: [SpanDisplay]) -> Self? {
        guard displays.count == 2 else { return nil }
        let game = displays.firstIndex(where: \.isMain) ?? 0
        return Self(game: displays[game].uuid, offhand: displays[1 - game].uuid, gameOnLeft: game == 0)
    }
}

/// The identity of the canvas a layout needs.
///
/// Only the things that change the VIRTUAL DISPLAY belong here: which physical displays feed
/// it, which one is the game, and how big the canvas is. The display's name, its place on the
/// desktop and whether it is the main display do NOT: the helper itself changes those while it
/// places the canvas, and treating them as a new layout made the helper tear its own canvas
/// down and build it again, over and over.
struct CanvasKey: Equatable {
    let gameID: Int
    let offhandID: Int
    let gameUUID: String
    let offhandUUID: String
    let width: Int
    let height: Int
    /// Which side of the canvas the game sits on: the slices are mirrored in this order.
    let gameOnLeft: Bool
}

/// How often the helper is allowed to rebuild its canvas.
///
/// The canvas is a virtual display, and creating it can make macOS re-arrange the physical
/// displays. The helper then sees a layout that looks new and rebuilds - which re-arranges the
/// displays again, and the cycle never ends. So the changes are counted: the first one
/// rebuilds, a second one inside the settle window holds, and only a change that survives the
/// settle window rebuilds again.
struct CanvasRecovery {
    enum Action { case none, rebuild, hold }

    /// How long a rebuilt canvas is given to settle before the next change counts as real.
    static let settleInterval: TimeInterval = 5

    /// The key the running canvas was built from.
    private(set) var runningKey: CanvasKey?
    /// Set when the helper gave up: no automatic rebuild until the user takes over.
    private(set) var holding = false
    private var settleUntil: TimeInterval?
    private var settleDone = false

    /// Feed the topology the helper sees right now.
    mutating func note(topology: CanvasKey?, at now: TimeInterval) -> Action {
        guard !holding else { return .hold }
        guard let topology else {
            // Nothing to mirror: there is no canvas identity left to keep, so the next layout
            // is a fresh one and gets a fresh budget.
            runningKey = nil
            settleUntil = nil
            settleDone = false
            return .none
        }
        if runningKey == topology { return .none }
        if let until = settleUntil, !settleDone, now < until {
            holding = true
            return .hold
        }
        runningKey = topology
        settleUntil = now + Self.settleInterval
        settleDone = false
        return .rebuild
    }

    /// The settle window closed: the next change is a real one.
    mutating func settleExpired() { settleDone = true }

    /// The user took over again: toggled Enabled, or changed the display selection.
    mutating func reset() {
        runningKey = nil
        settleUntil = nil
        settleDone = false
        holding = false
    }

    /// A failure inside the canvas must not turn into a rebuild loop either.
    mutating func hold() { holding = true }
}

struct DisplayLayout {
    let displays: [SpanDisplay]
    let gameIndex: Int

    init?(selection: DisplaySelection?, in connected: [SpanDisplay]) {
        guard let selection = selection ?? DisplaySelection.automatic(in: connected),
              selection.game != selection.offhand,
              let game = connected.first(where: { $0.uuid == selection.game }),
              let offhand = connected.first(where: { $0.uuid == selection.offhand }) else { return nil }
        // A display with no size cannot be mirrored: the canvas would be built from a division
        // by zero, or from a placeholder.
        guard Self.mirrorable(game), Self.mirrorable(offhand) else { return nil }
        gameIndex = selection.gameOnLeft ? 0 : 1
        displays = selection.gameOnLeft ? [game, offhand] : [offhand, game]
    }

    private static func mirrorable(_ display: SpanDisplay) -> Bool {
        let size = display.bounds.size
        return size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    var geometry: (size: CGSize, slices: [CGRect]) {
        let height = displays[gameIndex].bounds.height
        var x: CGFloat = 0
        let slices = displays.map { display -> CGRect in
            let size = display.bounds.size
            let width = (size.width * height / size.height).rounded()
            defer { x += width }
            return CGRect(x: x, y: 0, width: width, height: height)
        }
        return (CGSize(width: x, height: height), slices)
    }

    /// The identity of the canvas this layout needs.
    var canvasKey: CanvasKey {
        let game = displays[gameIndex]
        let offhand = displays[1 - gameIndex]
        let size = geometry.size
        return CanvasKey(gameID: Int(game.id), offhandID: Int(offhand.id),
                         gameUUID: game.uuid, offhandUUID: offhand.uuid,
                         width: Int(size.width.rounded()), height: Int(size.height.rounded()),
                         gameOnLeft: gameIndex == 0)
    }

    /// Whether the canvas has to be rebuilt for this layout.
    ///
    /// The comparison is on the canvas identity only: the helper's own placement changes a
    /// display's name, origin or main-display flag, and none of that needs a new canvas.
    func needsCanvasRebuild(comparedTo current: DisplayLayout) -> Bool {
        canvasKey != current.canvasKey
    }
}
