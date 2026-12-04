import AppKit

let spanVendor: UInt32 = 0xF0F0

func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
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
            let id = displayID(screen)
            guard !(CGDisplayVendorNumber(id) == spanVendor && CGDisplayModelNumber(id) == 1 && CGDisplaySerialNumber(id) == 1),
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

struct DisplayLayout: Equatable {
    let displays: [SpanDisplay]
    let gameIndex: Int

    init?(selection: DisplaySelection?, in connected: [SpanDisplay]) {
        guard let selection = selection ?? DisplaySelection.automatic(in: connected),
              selection.game != selection.offhand,
              let game = connected.first(where: { $0.uuid == selection.game }),
              let offhand = connected.first(where: { $0.uuid == selection.offhand }) else { return nil }
        gameIndex = selection.gameOnLeft ? 0 : 1
        displays = selection.gameOnLeft ? [game, offhand] : [offhand, game]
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
}
