// wow-span: one big virtual display, mirrored slice-by-slice onto the physical screens.
// WoW runs Windowed on the virtual display, so Offhand sees one wide monitor; the mirror hides
// the title bar. Ctrl-C to quit: the virtual display vanishes with the process.
import AppKit
@preconcurrency import ScreenCaptureKit
import Darwin

let refreshRate = 60.0  // calibration knob: match your slowest screen
let scale = CommandLine.arguments.contains("--retina") ? 2 : 1  // --retina: 2x pixels, sharp on 4K, heavier on the GPU
let titleBar: CGFloat = 28

func gameResolution(canvas: CGSize, pixels: CGSize) -> CGSize {
    CGSize(width: pixels.width, height: ((canvas.height - titleBar) * pixels.height / canvas.height).rounded())
}

// Top-left coordinates relative to the physical screen. Use the same scale on both
// axes so a game window that does not fill the canvas is letterboxed, not stretched.
func aspectFit(_ image: CGSize, in screen: CGSize) -> CGRect {
    let k = min(screen.width / image.width, screen.height / image.height)
    let width = image.width * k, height = image.height * k
    return CGRect(x: (screen.width - width) / 2, y: (screen.height - height) / 2, width: width, height: height)
}

if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--selftest-preferences" {
    let prefs = SpanPreferences(domain: CommandLine.arguments[2])
    let expected = CommandLine.arguments[3] == "on"
    exit(prefs.enabled == expected && prefs.showsMenuBar == expected ? 0 : 1)
}

if CommandLine.arguments.contains("--selftest") {
    func normalWindow(_ owner: String, _ pid: pid_t, _ id: Int) -> [String: Any] {
        [kCGWindowOwnerName as String: owner, kCGWindowOwnerPID as String: pid,
         kCGWindowNumber as String: id, kCGWindowLayer as String: 0, kCGWindowIsOnscreen as String: true]
    }
    let desktopWindows = [normalWindow("Pangolin", 101, 1), normalWindow("Wow", 202, 2)]
    precondition(foregroundGameWindow(in: desktopWindows, frontPID: 202, bundleID: "com.blizzard.worldofwarcraft")?[kCGWindowNumber as String] as? Int == 2,
                 "an unrelated window above WoW must not prevent the foreground game from spanning")
    precondition(foregroundGameWindow(in: desktopWindows, frontPID: 101, bundleID: "example.pangolin") == nil,
                 "the helper must not capture WoW when a different app is active")
    let relaunched = desktopWindows + [normalWindow("World of Warcraft", 303, 3)]
    precondition(foregroundGameWindow(in: relaunched, frontPID: 303, bundleID: "com.blizzard.worldofwarcraft")?[kCGWindowNumber as String] as? Int == 3,
                 "use the new game PID after relaunch regardless of the window owner label")
    precondition(foregroundGameWindow(in: relaunched, frontPID: nil, bundleID: nil) == nil,
                 "do not infer focus from window order when the foreground app is unknown")
    let acer = SpanDisplay(uuid: "acer", id: 1, name: "Acer", bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), isMain: true)
    let portrait = SpanDisplay(uuid: "portrait", id: 2, name: "Portrait", bounds: CGRect(x: 1920, y: -328, width: 792, height: 1408), isMain: false)
    let extra = SpanDisplay(uuid: "extra", id: 3, name: "Extra", bounds: CGRect(x: 0, y: 1080, width: 1866, height: 1206), isMain: false)
    let automatic = DisplayLayout(selection: nil, in: [acer, portrait])!
    precondition(automatic.geometry.size == CGSize(width: 2528, height: 1080))
    let fullCanvas = CGSize(width: 2528, height: 1108)
    precondition(gameResolution(canvas: fullCanvas, pixels: fullCanvas) == CGSize(width: 2528, height: 1080))
    precondition(gameResolution(canvas: fullCanvas, pixels: CGSize(width: 5056, height: 2216)) == CGSize(width: 5056, height: 2160))
    precondition(aspectFit(CGSize(width: 1440, height: 1080), in: acer.bounds.size) == CGRect(x: 240, y: 0, width: 1440, height: 1080))
    precondition(aspectFit(acer.bounds.size, in: acer.bounds.size) == CGRect(origin: .zero, size: acer.bounds.size))
    precondition(automatic.geometry.slices[1] == CGRect(x: 1920, y: 0, width: 608, height: 1080))
    let selection = DisplaySelection(game: acer.uuid, offhand: portrait.uuid, gameOnLeft: false)
    let reversed = DisplayLayout(selection: selection, in: [acer, extra, portrait])!
    precondition(reversed.displays == [portrait, acer] && reversed.geometry.slices[1].minX == 608)
    precondition(DisplayLayout(selection: nil, in: [acer, extra, portrait]) == nil)
    precondition(DisplayLayout(selection: selection, in: [acer, extra]) == nil)
    precondition(DisplayLayout(selection: nil, in: [acer]) == nil)
    precondition(DisplayLayout(selection: DisplaySelection(game: acer.uuid, offhand: acer.uuid, gameOnLeft: true), in: [acer, portrait]) == nil)
    let installRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wow-span-install-test-\(UUID().uuidString)")
    let manager = FileManager.default
    try! manager.createDirectory(at: installRoot.appendingPathComponent("WTF/Account"), withIntermediateDirectories: true)
    try! manager.createDirectory(at: installRoot.appendingPathComponent("World of Warcraft.app"), withIntermediateDirectories: true)
    precondition(GameInstall.validated(installRoot)?.path == installRoot.path)
    precondition(GameInstall.validated(installRoot.appendingPathComponent("World of Warcraft.app"))?.path == installRoot.path)
    let emptyRoot = installRoot.appendingPathComponent("empty")
    try! manager.createDirectory(at: emptyRoot, withIntermediateDirectories: true)
    precondition(GameInstall.validated(emptyRoot) == nil)
    let configRoot = installRoot.appendingPathComponent("config-only")
    try! manager.createDirectory(at: configRoot.appendingPathComponent("WTF/Account"), withIntermediateDirectories: true)
    manager.createFile(atPath: configRoot.appendingPathComponent("WTF/Config.wtf").path, contents: Data())
    precondition(GameInstall.validated(configRoot)?.path == configRoot.path)
    precondition(GameInstall.validated(installRoot.appendingPathComponent("empty/WTF/Account")) == nil)
    try! manager.removeItem(at: installRoot)
    let game = CGRect(x: -2528, y: 28, width: 1815, height: 1049)
    precondition(clamp(CGPoint(x: -2000, y: 4), to: game) == CGPoint(x: -2000, y: 28))
    precondition(clamp(CGPoint(x: -700, y: 1000), to: game) == CGPoint(x: -714, y: 1000),
                 "a pointer at the crop's right edge must stay inside the game")
    let span = CGRect(x: -2528, y: 0, width: 2528, height: 1080)
    precondition(Span.gameContent(in: span, on: span) == CGRect(x: 0, y: 28, width: 2528, height: 1052))
    let displaced = CGRect(x: -2548, y: 31, width: 1815, height: 1049)
    precondition(Span.gameContent(in: span.offsetBy(dx: -20, dy: 0), on: span) == CGRect(x: 0, y: 28, width: 2508, height: 1052))
    precondition(Span.gameContent(in: displaced, on: span) == CGRect(x: 0, y: 59, width: 1795, height: 1021),
                 "a narrow window still needs its entire client area mirrored")
    precondition(Span.windowNeedsPlacement(displaced, on: span) && !Span.windowNeedsPlacement(span, on: span))
    precondition(clamp(CGPoint(x: 1950, y: 540), to: CGRect(x: 0, y: 0, width: 1920, height: 1080), allowRightEdge: true).x == 1920,
                 "keeping the pointer off the span must not block Lan Mouse's hand-off")
    // The mirrored strip is upright: a pointer at the top of the game area is at the top of the
    // window, a pointer at the bottom of the game area is at the bottom of the window.
    let strip = CGRect(x: 0, y: 59, width: 1795, height: 1021)
    let canvasBounds = CGRect(x: -2528, y: 0, width: 2528, height: 1080)
    precondition(layerY(forCanvasY: strip.minY, source: strip, canvas: canvasBounds, windowHeight: 1080) == 1080,
                 "the top of the game area must be the top of the window")
    precondition(layerY(forCanvasY: strip.maxY, source: strip, canvas: canvasBounds, windowHeight: 1080) == 0,
                 "the bottom of the game area must be the bottom of the window")
    precondition(layerY(forCanvasY: (strip.minY + strip.maxY) / 2, source: strip, canvas: canvasBounds, windowHeight: 1080) == 540,
                 "the middle of the game area must be the middle of the window")
    let offsetCanvas = canvasBounds.offsetBy(dx: 0, dy: -376)
    precondition(layerY(forCanvasY: offsetCanvas.minY + strip.minY, source: strip, canvas: offsetCanvas, windowHeight: 1312) == 1312,
                 "a display offset above the main display must not shift the arrow hotspot")
    let suite = SpanPreferences.domain + ".selftest." + UUID().uuidString
    let prefs = SpanPreferences(domain: suite)
    func checkChild(_ expected: String) {
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = ["--selftest-preferences", suite, expected]
        try! child.run()
        child.waitUntilExit()
        precondition(child.terminationStatus == 0, "both preferences must persist across processes")
    }
    precondition(prefs.enabled && prefs.showsMenuBar)
    prefs.setEnabled(false)
    prefs.setShowsMenuBar(false)
    prefs.setDisplaySelection(selection)
    precondition(SpanPreferences(domain: suite).displaySelection == selection)
    checkChild("off")
    prefs.setEnabled(true)
    prefs.setShowsMenuBar(true)
    checkChild("on")
    prefs.defaults.removePersistentDomain(forName: suite)
    print("ok"); exit(0)
}

setvbuf(stdout, nil, _IONBF, 0)

func fail(_ message: String) -> Never {
    print("wow-span: \(message)")
    exit(1)
}

// The two permissions, and how to get them.
//
// macOS keys a permission to the CODE SIGNATURE, not to the path, so an ad-hoc signed binary that
// is rebuilt becomes a different app as far as macOS is concerned - the old entry still shows as
// enabled and the new binary is rejected. build.sh pins the designated requirement to the bundle
// identifier so the grant survives rebuilds.
//
// macOS asks each app ONCE for each permission. If the user says no - or the dialog is missed -
// macOS remembers the answer and never asks again, so the app has to be able to explain itself
// and point at the right settings pane. That is what the onboarding window below is for.
//
// --grant raises the standard macOS prompts and opens the matching System Settings panes, the
// same way any other Mac app does it. It is the ONLY code path that asks for anything, and the
// watcher never uses it, so there is no way to end up in a dialog loop.
func hasAccessibility() -> Bool { AXIsProcessTrusted() }
func hasScreenRecording() -> Bool { CGPreflightScreenCaptureAccess() }
let settingsURLs = [
    "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
]

if CommandLine.arguments.contains("--grant") {
    print("wow-span: asking macOS for the permissions this app needs...")
    _ = CGRequestScreenCaptureAccess()
    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    for url in settingsURLs { NSWorkspace.shared.open(URL(string: url)!) }
    print("wow-span: System Settings is open. Turn on WowSpan under both lists, then quit and reopen the app.")
    print("wow-span: the grant sticks across rebuilds, so this is only needed once.")
    exit(0)
}

// Two helpers would fight over the same virtual display identity. Hold the lock for our
// lifetime. Non-display commands run before the lock so they work while the helper is live.
let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("com.scottlandes.wow-span.lock")
let lockFD = open(lockPath, O_CREAT | O_RDWR, 0o644)
if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    print("wow-span: another instance is already running; exiting")
    exit(0)
}

// A small window that walks the user through the two permissions.
//
// macOS only ever asks an app once per permission, and it remembers a refusal, so there is no
// prompt to fall back on: the app has to say what it needs and open the right pane. The window
// keeps itself up while the user is in System Settings and starts the helper by itself the
// moment both permissions are granted - no relaunch, no manual step.
final class OnboardingActions: NSObject {
    var openScreenRecording: () -> Void = {}
    var openAccessibility: () -> Void = {}
    var revealApp: () -> Void = {}
    @objc func screenRecording() { openScreenRecording() }
    @objc func accessibility() { openAccessibility() }
    @objc func reveal() { revealApp() }
}

func makeOnboarding() -> (NSWindow, OnboardingActions, (Bool, Bool, Bool) -> Void) {
    let size = NSSize(width: 560, height: 330)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
    window.title = "WowSpan — permissions"
    window.isReleasedWhenClosed = false
    let content = NSView(frame: NSRect(origin: .zero, size: size))
    window.contentView = content

    func label(_ text: String, _ frame: NSRect, size: CGFloat = 13, bold: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = frame
        field.isBezeled = false
        field.isEditable = false
        field.drawsBackground = false
        field.font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 3
        return field
    }

    let title = label("WowSpan needs two permissions", NSRect(x: 20, y: 286, width: 520, height: 20), size: 15, bold: true)
    content.addSubview(title)
    let intro = label("It mirrors your game onto both screens, so macOS has to allow it to record the screen and to move the game window. macOS only asks an app once, so if no prompt appears, turn them on below.",
                      NSRect(x: 20, y: 214, width: 520, height: 62))
    content.addSubview(intro)

    let actions = OnboardingActions()
    func button(_ title: String, _ frame: NSRect, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: actions, action: action)
        b.frame = frame
        b.bezelStyle = .rounded
        return b
    }

    let screenLabel = label("Screen Recording", NSRect(x: 20, y: 166, width: 200, height: 18), size: 13, bold: true)
    let screenStatus = label("", NSRect(x: 210, y: 166, width: 105, height: 18))
    let screenButton = button("Open Screen Recording settings", NSRect(x: 315, y: 162, width: 225, height: 24), #selector(OnboardingActions.screenRecording))
    content.addSubview(screenLabel); content.addSubview(screenStatus); content.addSubview(screenButton)

    let accessLabel = label("Accessibility", NSRect(x: 20, y: 126, width: 200, height: 18), size: 13, bold: true)
    let accessStatus = label("", NSRect(x: 210, y: 126, width: 105, height: 18))
    let accessButton = button("Open Accessibility settings", NSRect(x: 315, y: 122, width: 225, height: 24), #selector(OnboardingActions.accessibility))
    content.addSubview(accessLabel); content.addSubview(accessStatus); content.addSubview(accessButton)

    let revealButton = button("Reveal WowSpan.app in Finder", NSRect(x: 20, y: 88, width: 210, height: 24), #selector(OnboardingActions.reveal))
    content.addSubview(revealButton)
    let revealNote = label("If WowSpan is missing from the Accessibility list, press + there and add this app.",
                           NSRect(x: 240, y: 88, width: 300, height: 36))
    content.addSubview(revealNote)

    let status = label("", NSRect(x: 20, y: 44, width: 520, height: 34), size: 12)
    content.addSubview(status)
    let quitButton = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:)))
    quitButton.frame = NSRect(x: 480, y: 10, width: 80, height: 24)
    quitButton.bezelStyle = .rounded
    content.addSubview(quitButton)

    actions.openScreenRecording = { NSWorkspace.shared.open(URL(string: settingsURLs[0])!) }
    actions.openAccessibility = { NSWorkspace.shared.open(URL(string: settingsURLs[1])!) }
    actions.revealApp = {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Bundle.main.bundlePath)])
    }

    window.center()
    return (window, actions, { screen, access, enabled in
        screenStatus.stringValue = screen ? "granted" : "not granted"
        screenStatus.textColor = screen ? .systemGreen : .systemRed
        accessStatus.stringValue = access ? "granted" : "not granted"
        accessStatus.textColor = access ? .systemGreen : .systemRed
        if screen && access {
            status.stringValue = enabled ? "All set — WowSpan is enabled." : "All set — turn on Enabled to start the canvas."
        } else {
            status.stringValue = "Turn on what is missing above. This window updates itself. If macOS requests a restart for Screen Recording, quit and reopen WowSpan."
        }
    })
}

@MainActor final class Span {
    let layout: DisplayLayout
    let vsize: CGSize
    var canvasSize: CGSize { CGSize(width: vsize.width, height: vsize.height + titleBar) }
    let readyFile = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".wow-span-canvas")
    let rects: [CGRect]
    let saved: [(CGDirectDisplayID, CGDisplayMode, CGRect)]
    var vd: CGVirtualDisplay!
    let mirror = Mirror()
    var tickTimer: Timer?
    var cursorMonitor: Any?
    var focusObserver: NSObjectProtocol?
    var onVisibilityChanged: (() -> Void)?
    var display: SCDisplay?
    var stream: SCStream?
    var captureTask: Task<Void, Never>?
    var preparation: Task<Void, Never>?
    var onPlaced: (() -> Void)?

    init(layout: DisplayLayout, connected: [SpanDisplay]) {
        self.layout = layout
        (vsize, rects) = layout.geometry
        let screens = NSScreen.screens
        let physical = layout.displays.compactMap { display in screens.first { displayID($0) == display.id } }
        // Creating the virtual display can disturb even a screen not selected for mirroring.
        saved = connected.compactMap { d in CGDisplayCopyDisplayMode(d.id).map { (d.id, $0, d.bounds) } }

        let desc = CGVirtualDisplayDescriptor()
        desc.queue = .main
        desc.name = "WoW Span"
        desc.maxPixelsWide = UInt32(vsize.width) * UInt32(scale)
        desc.maxPixelsHigh = UInt32(canvasSize.height) * UInt32(scale)
        desc.sizeInMillimeters = CGSize(width: vsize.width * 0.265, height: canvasSize.height * 0.265)
        desc.vendorID = spanVendor; desc.productID = 1; desc.serialNum = 1
        guard let display = CGVirtualDisplay(descriptor: desc) else { fail("could not create virtual display") }
        vd = display
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = scale == 2 ? 1 : 0
        settings.modes = [CGVirtualDisplayMode(width: UInt32(canvasSize.width) * UInt32(scale), height: UInt32(canvasSize.height) * UInt32(scale), refreshRate: refreshRate)!]
        guard vd.apply(settings) else { fail("could not configure virtual display") }
        makeWindows(on: physical)
    }

    // macOS auto-mirrors a new display onto the main one, and leaves the real screens mirrored
    // when it goes away. Force it standalone.
    func placeVirtual() -> Bool {
        var cfg: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&cfg)
        CGConfigureDisplayMirrorOfDisplay(cfg, vd.displayID, kCGNullDirectDisplay)
        for (id, mode, b) in saved {
            CGConfigureDisplayMirrorOfDisplay(cfg, id, kCGNullDirectDisplay)
            // Re-applying an unchanged mode resets rotation, so only restore what macOS actually changed.
            if CGDisplayCopyDisplayMode(id)?.ioDisplayModeID != mode.ioDisplayModeID {
                CGConfigureDisplayWithDisplayMode(cfg, id, mode, nil)
            }
            CGConfigureDisplayOrigin(cfg, id, Int32(b.minX), Int32(b.minY))
        }
        // Put the canvas to the LEFT of every physical screen, not to the right.
        //
        // Lan Mouse (and other edge-barrier tools) compute ONE union box over ALL active displays
        // and put their right-edge barrier at that box's right edge. With the canvas on the right,
        // the union box's right edge sits off the physical desktop - so the pointer
        // hand-off to the other machine silently stops working. On the left, the union box's right
        // edge stays at the real right edge of the physical screens and the barrier lands where
        // it belongs.
        let left = saved.map { $0.2.minX }.min()!
        CGConfigureDisplayOrigin(cfg, vd.displayID, Int32(left - vsize.width), 0)
        // Pick the mode with room for the full game area plus its title bar.
        let opts = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        if let modes = CGDisplayCopyAllDisplayModes(vd.displayID, opts) as? [CGDisplayMode],
           let m = modes.first(where: { $0.width == Int(canvasSize.width) && $0.height == Int(canvasSize.height)
               && $0.pixelWidth == Int(canvasSize.width) * scale && $0.pixelHeight == Int(canvasSize.height) * scale }) {
            CGConfigureDisplayWithDisplayMode(cfg, vd.displayID, m, nil)
        } else { print("wow-span: no \(scale)x mode offered; continuing at default") }
        return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
    }

    @MainActor final class Mirror: NSObject, SCStreamOutput, SCStreamDelegate {
        var layers: [CALayer] = []
        weak var currentStream: SCStream?
        var onFirstFrame: (() -> Void)?
        // Screen output is delivered on the main queue, alongside the mirror and cursor timers.
        private(set) var hasFrame = false
        private(set) var lastDelivery: TimeInterval?
        private(set) var deliveredFirstFrame = false

        nonisolated func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
            MainActor.assumeIsolated { receive(sb, of: type, from: s) }
        }

        private func receive(_ sb: CMSampleBuffer, of type: SCStreamOutputType, from s: SCStream) {
            guard s === currentStream, type == .screen,
                  let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let rawStatus = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: rawStatus) else { return }
            switch status {
            case .complete, .started:
                guard let pb = sb.imageBuffer,
                      let surface = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { return }
                lastDelivery = ProcessInfo.processInfo.systemUptime
                CATransaction.begin(); CATransaction.setDisableActions(true)
                for layer in layers { layer.contents = surface }
                CATransaction.commit()
                hasFrame = true
                if !deliveredFirstFrame {
                    deliveredFirstFrame = true
                    print("wow-span: capture is delivering frames")
                    onFirstFrame?()
                }
            case .idle:
                lastDelivery = ProcessInfo.processInfo.systemUptime
            case .blank, .suspended, .stopped:
                hasFrame = false
            @unknown default:
                break
            }
        }

        nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
            let id = ObjectIdentifier(stream)
            DispatchQueue.main.async {
                if self.currentStream.map(ObjectIdentifier.init) == id { fail("capture stopped: \(error)") }
            }
        }

        func reset() {
            currentStream = nil
            hasFrame = false
            lastDelivery = nil
            deliveredFirstFrame = false
            for layer in layers { layer.contents = nil }
        }
    }

    // One borderless, click-through window per physical screen, showing its slice.
    var windows: [NSWindow] = []
    var windowDisplays: [CGDirectDisplayID] = []
    // A LOCAL cursor, drawn on the physical screens at the live pointer position.
    //
    // WoW's own cursor is baked into the game frame, so the pointer you see is one game frame plus
    // capture plus present behind your real pointer - which makes clicking on bags and targets feel
    // imprecise. Instead the game stops drawing a cursor (HardwareCursor 1), macOS's cursor is kept
    // out of the capture (showsCursor = false), and this draws the system arrow at the pointer's
    // current position without waiting for the next captured frame.
    let cursorHeightInCanvasPoints: CGFloat = 34   // calibration knob: how tall the arrow is on the span
    let arrow = NSCursor.arrow
    var arrowSize: CGSize { arrow.image.size }
    var cursorLayers: [CALayer] = []
    func makeWindows(on physical: [NSScreen]) {
        let arrowImage = arrow.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        for screen in physical {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .stationary]
            w.backgroundColor = .black
            let v = NSView(); v.wantsLayer = true
            let image = CALayer()
            image.contentsGravity = .resize
            v.layer!.addSublayer(image)
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            if let arrowImage {
                let cursor = CALayer()
                // A pointer should jump to the latest position, never animate toward it.
                cursor.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
                cursor.anchorPoint = CGPoint(x: arrow.hotSpot.x / arrowSize.width, y: 1 - arrow.hotSpot.y / arrowSize.height)
                cursor.contents = arrowImage
                cursor.contentsGravity = .resize
                cursor.isHidden = true
                v.layer!.addSublayer(cursor)
                cursorLayers.append(cursor)
            }
            windows.append(w); mirror.layers.append(image)
            windowDisplays.append(displayID(screen))
        }
    }

    // Mirror the foreground WoW client's normal window, independent of global window order.
    // Windowed WoW (which Offhand requires) keeps the display's shape for its game area and puts a
    // title bar on top, so it never quite fills the display. Mirror only the game area: the bottom
    // `width / aspect` rows of the window. Returns that rect in virtual-display points, top-left origin.
    var active = false

    // Anything else that opens on the invisible display (e.g. a browser link clicked in WoW) can't be
    // seen or reached, so move it onto the main display.
    func rescueStrayWindows(in list: [[String: Any]], on vb: CGRect) {
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: b as! CFDictionary),
                  r.width > 100, r.height > 100, vb.contains(CGPoint(x: r.midX, y: r.midY)),
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let app = NSRunningApplication(processIdentifier: pid),
                  !isWoWBundle(app.bundleIdentifier) else { continue }
            var wins: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &wins) == .success,
                  let axWindows = wins as? [AXUIElement] else { continue }
            for ax in axWindows {
                var pos: CFTypeRef?
                guard AXUIElementCopyAttributeValue(ax, kAXPositionAttribute as CFString, &pos) == .success else { continue }
                var p = CGPoint.zero
                AXValueGetValue(pos as! AXValue, .cgPoint, &p)
                guard vb.contains(CGPoint(x: p.x + 50, y: p.y + 50)) else { continue }
                var target = CGPoint(x: 50, y: 50)  // top-left of the main display
                AXUIElementSetAttributeValue(ax, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &target)!)
            }
        }
    }
    // Mission Control / App Exposé draw as big Dock windows above everything; step aside while they're up.
    func missionControlOpen(in list: [[String: Any]]) -> Bool {
        return list.contains {
            isOnScreen($0) && ($0[kCGWindowOwnerName as String] as? String) == "Dock" && ($0[kCGWindowLayer as String] as? Int ?? 0) >= 18
                && (($0[kCGWindowBounds as String]).flatMap { CGRect(dictionaryRepresentation: $0 as! CFDictionary) }?.width ?? 0) > 300
        }
    }

    func isOnScreen(_ window: [String: Any]) -> Bool {
        window[kCGWindowIsOnscreen as String] as? Bool == true
    }

    // Try once per WoW window: the client may impose a size limit, and repeatedly fighting that
    // limit would move the game under the player's cursor.
    var placedWoWWindow: CGWindowID?
    nonisolated static func windowNeedsPlacement(_ frame: CGRect, on canvas: CGRect) -> Bool {
        abs(frame.minX - canvas.minX) > 1 || abs(frame.minY - canvas.minY) > 1
            || abs(frame.width - canvas.width) > 1 || abs(frame.height - canvas.height) > 1
    }

    func placeWoWWindow(_ window: [String: Any], on canvas: CGRect) {
        guard let id = window[kCGWindowNumber as String] as? CGWindowID, id != placedWoWWindow,
              let pid = window[kCGWindowOwnerPID as String] as? pid_t else { return }
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let focusedWindow else { return }
        placedWoWWindow = id
        let ax = focusedWindow as! AXUIElement
        var origin = canvas.origin, size = canvas.size
        let moved = AXUIElementSetAttributeValue(ax, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
        let resized = AXUIElementSetAttributeValue(ax, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
        if moved != .success || resized != .success {
            print("wow-span: WoW did not accept full-span placement (position \(moved.rawValue), size \(resized.rawValue)); mirroring the visible game area")
        }
    }

    nonisolated static func gameContent(in frame: CGRect, on canvas: CGRect) -> CGRect? {
        // Never mirror the title bar or map cursor positions into it.
        guard frame.height > titleBar else { return nil }
        let content = CGRect(x: frame.minX, y: frame.minY + titleBar, width: frame.width, height: frame.height - titleBar)
            .intersection(canvas)
        guard !content.isEmpty else { return nil }
        return content.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
    }

    func gameRectOnVirtual(in list: [[String: Any]], on canvas: CGRect, foreground: NSRunningApplication?) -> CGRect? {
        guard let front = foregroundGameWindow(in: list, frontPID: foreground?.processIdentifier,
                                              bundleID: foreground?.bundleIdentifier),
              let b = front[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: b as! CFDictionary),
              frame.width > 400
        else { return nil }
        if Self.windowNeedsPlacement(frame, on: canvas) {
            placeWoWWindow(front, on: canvas)
        }
        guard canvas.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
        return Self.gameContent(in: frame, on: canvas)
    }
    // Each physical screen shows one slice of `source` (WoW's game area); map a global point between a
    // screen and the matching spot on the virtual display. nil if the point isn't on a mirrored area.
    func mapCursor(_ p: CGPoint, toVirtual: Bool) -> CGPoint? {
        guard let src = source else { return nil }
        let vb = CGDisplayBounds(vd.displayID), k = src.width / vsize.width
        for (r, id) in zip(rects, windowDisplays) {
            let virt = CGRect(x: vb.minX + src.minX + r.minX * k, y: vb.minY + src.minY, width: r.width * k, height: src.height)
            let screen = CGDisplayBounds(id)
            let phys = aspectFit(virt.size, in: screen.size).offsetBy(dx: screen.minX, dy: screen.minY)
            let (from, to) = toVirtual ? (phys, virt) : (virt, phys)
            if from.contains(p) {
                return CGPoint(x: to.minX + (p.x - from.minX) * to.width / from.width, y: to.minY + (p.y - from.minY) * to.height / from.height)
            }
        }
        return nil
    }
    let contentsYFromTop = false  // calibration knob: flip if the mirror shows the title bar instead of the bottom
    var source: CGRect?
    func applyCrop(_ src: CGRect) {
        let k = src.width / vsize.width
        let canvasHeight = CGDisplayBounds(vd.displayID).height
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, layer) in mirror.layers.enumerated() {
            let r = rects[i]
            let top = src.minY / canvasHeight, h = src.height / canvasHeight
            layer.contentsRect = CGRect(x: (src.minX + r.minX * k) / vsize.width, y: contentsYFromTop ? top : 1 - top - h,
                                        width: r.width * k / vsize.width, height: h)
            let screen = windows[i].frame.size
            let viewport = aspectFit(CGSize(width: r.width * k, height: src.height), in: screen)
            layer.frame = CGRect(x: viewport.minX, y: screen.height - viewport.maxY,
                                 width: viewport.width, height: viewport.height)
        }
        CATransaction.commit()
    }
    // Display reconfiguration (ours, or macOS reshuffling) can leave a mirror window off its screen.
    // Recompute from CGDisplayBounds (always fresh; NSScreen frames can be stale) in Cocoa coordinates.
    func realign() {
        let mainH = CGDisplayBounds(CGMainDisplayID()).height
        var resized = false
        for (w, id) in zip(windows, windowDisplays) {
            let b = CGDisplayBounds(id)
            let f = CGRect(x: b.minX, y: mainH - b.maxY, width: b.width, height: b.height)
            if w.frame != f {
                resized = resized || w.frame.size != f.size
                w.setFrame(f, display: true)
            }
        }
        if resized, let source { applyCrop(source) }
    }
    var captureStartedAt: TimeInterval?
    var wantsCapture = false
    var shuttingDown = false
    func tick() {
        guard !shuttingDown else { return }
        let canvas = CGDisplayBounds(vd.displayID)
        let list = CGWindowListCopyWindowInfo(.excludeDesktopElements, kCGNullWindowID) as? [[String: Any]] ?? []
        let foreground = NSWorkspace.shared.frontmostApplication
        let src = missionControlOpen(in: list) ? nil : gameRectOnVirtual(in: list, on: canvas, foreground: foreground)
        rescueStrayWindows(in: list, on: canvas)
        wantsCapture = src != nil
        if wantsCapture, let started = captureStartedAt {
            let now = ProcessInfo.processInfo.systemUptime
            if !mirror.deliveredFirstFrame && now - started > 3 {
                fail("capture started but never delivered a game-display frame")
            }
            if active, mirror.hasFrame, let last = mirror.lastDelivery, now - last > 3 {
                fail("capture stalled; releasing the virtual display")
            }
        }
        // Mission Control shrinks WoW to a thumbnail; only take the game area from the real window, so leaving
        // maps the cursor through the last true one.
        if let src, src != source { source = src; applyCrop(src) }
        if wantsCapture && mirror.hasFrame { realign() }
        setVisible(wantsCapture && mirror.hasFrame)
        guardCursor()
        reconcileCapture()
    }

    func setVisible(_ now: Bool) {
        guard now != active else { return }
        // Keep the cursor where it appears: map it through the mirror in whichever direction we switch.
        if let p = CGEvent(source: nil)?.location, let q = mapCursor(p, toVirtual: now) { CGWarpMouseCursorPosition(q) }
        active = now
        windows.forEach { now ? $0.orderFrontRegardless() : $0.orderOut(nil) }
        onVisibilityChanged?()
    }

}

func isWoWBundle(_ bundleID: String?) -> Bool {
    bundleID?.caseInsensitiveCompare("com.blizzard.worldofwarcraft") == .orderedSame
}

func foregroundGameWindow(in list: [[String: Any]], frontPID: pid_t?, bundleID: String?) -> [String: Any]? {
    guard let frontPID, isWoWBundle(bundleID) else { return nil }
    return list.first {
        ($0[kCGWindowOwnerPID as String] as? pid_t) == frontPID
            && ($0[kCGWindowIsOnscreen as String] as? Bool) == true
            && ($0[kCGWindowLayer as String] as? Int) == 0
            && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
    }
}

// The virtual display is invisible: while mirroring keep the cursor on it, otherwise keep it off it.
func clamp(_ p: CGPoint, to r: CGRect, allowRightEdge: Bool = false) -> CGPoint {
    let maxX = allowRightEdge ? r.maxX : max(r.minX, r.maxX - 1)
    return CGPoint(x: min(max(p.x, r.minX), maxX), y: min(max(p.y, r.minY), max(r.minY, r.maxY - 1)))
}
// Put the local arrow where the pointer is. The pointer lives on the virtual display while the
// game is in front, so its position is mapped through the same crop the mirror shows.
// `virtualPoint` is in display space (y down), the same space as the captured picture.
// The mirrored strip is upright, so the pointer's distance from the TOP of the strip becomes the
// layer's distance from the BOTTOM.
func layerY(forCanvasY y: CGFloat, source: CGRect, canvas: CGRect, windowHeight: CGFloat) -> CGFloat {
    let scale = windowHeight / source.height
    return windowHeight - (y - canvas.minY - source.minY) * scale
}
extension Span {
    func updateLocalCursor(at virtualPoint: CGPoint, on canvas: CGRect) {
        guard let source, active, !cursorLayers.isEmpty else {
            for layer in cursorLayers where !layer.isHidden { layer.isHidden = true }
            return
        }
        let k = source.width / vsize.width
        for (i, layer) in cursorLayers.enumerated() {
            let slice = rects[i]
            let shownWidth = slice.width * k
            let shownMinX = source.minX + slice.minX * k
            let sliceX = virtualPoint.x - canvas.minX - shownMinX
            guard sliceX >= 0, sliceX < shownWidth else {
                if !layer.isHidden { layer.isHidden = true }
                continue
            }
            let view = mirror.layers[i].frame
            let point = CGPoint(x: view.minX + sliceX * view.width / shownWidth,
                                y: view.minY + layerY(forCanvasY: virtualPoint.y, source: source, canvas: canvas, windowHeight: view.height))
            let height = cursorHeightInCanvasPoints * view.height / source.height
            let bounds = CGRect(x: 0, y: 0, width: arrowSize.width * height / arrowSize.height, height: height)
            if layer.bounds != bounds { layer.bounds = bounds }
            if layer.position != point { layer.position = point }
            if layer.isHidden { layer.isHidden = false }
        }
    }
    func guardCursor() {
        // Event locations, display bounds, and warps all use Quartz global coordinates.
        guard !shuttingDown, let p = CGEvent(source: nil)?.location else { return }
        let vb = CGDisplayBounds(vd.displayID)
        var c = p
        if active, let source {
            let game = source.offsetBy(dx: vb.minX, dy: vb.minY)
            // If the pointer crosses onto a physical panel, map it back to the matching point
            // instead of jumping straight to the far edge of the game.
            let target = vb.contains(p) ? p : mapCursor(p, toVirtual: true) ?? p
            c = clamp(target, to: game)
        }
        else if vb.contains(p) {
            // The physical screen touching the virtual one. The canvas sits to the LEFT of every
            // physical screen, so that is the leftmost one - not the one with the largest maxX.
            let edge = saved.min { $0.2.minX < $1.2.minX }!.2
            c = clamp(p, to: edge, allowRightEdge: true)  // preserve the Lan Mouse hand-off edge
        }
        if c != p { CGWarpMouseCursorPosition(c) }
        updateLocalCursor(at: c, on: vb)
    }
    func makeStream(_ display: SCDisplay) throws -> SCStream {
        let cfg = SCStreamConfiguration()
        guard let mode = CGDisplayCopyDisplayMode(vd.displayID) else { fail("could not read the virtual display mode") }
        cfg.width = mode.pixelWidth; cfg.height = mode.pixelHeight
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(refreshRate))
        // Leave buffers available while the compositor is still displaying a previous IOSurface.
        cfg.queueDepth = 3
        cfg.showsCursor = false
        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: mirror)
        try s.addStreamOutput(mirror, type: .screen, sampleHandlerQueue: .main)
        return s
    }

    func start() {
        preparation = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard !shuttingDown else { return }
            guard placeVirtual() else { fail("could not place virtual display") }
            guard let mode = CGDisplayCopyDisplayMode(vd.displayID),
                  CGDisplayBounds(vd.displayID).size == canvasSize else { fail("virtual display did not accept the full canvas size") }
            let resolution = gameResolution(canvas: canvasSize, pixels: CGSize(width: mode.pixelWidth, height: mode.pixelHeight))
            do {
                try "\(getpid()) \(Int(resolution.width))x\(Int(resolution.height))\n"
                    .write(to: readyFile, atomically: true, encoding: .utf8)
            } catch { print("wow-span: could not record the game resolution: \(error)") }
            preparation = nil
            print("wow-span: WoW Span is live; game area \(Int(vsize.width))×\(Int(vsize.height)) points, \(Int(resolution.width))×\(Int(resolution.height)) pixels")
            mirror.onFirstFrame = { [weak self] in
                guard let self, self.wantsCapture else { return }
                self.realign()
                self.setVisible(true)
                self.guardCursor()
            }
            cursorMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) {
                [weak self] _ in self?.guardCursor()
            }
            focusObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
            tick()
            onPlaced?()
        }
    }

    // Only one start/stop may be in flight. Focus can change again while ScreenCaptureKit is
    // answering; re-read the latest intent after each transition rather than queueing old ones.
    func reconcileCapture() {
        guard captureTask == nil, wantsCapture != (stream != nil) else { return }
        captureTask = Task { @MainActor in
            if let s = stream {
                mirror.reset()
                captureStartedAt = nil
                do {
                    try await s.stopCapture()
                    print("wow-span: capture paused")
                } catch {
                    if !shuttingDown { fail("could not pause capture: \(error)") }
                }
                stream = nil
            } else {
                do {
                    if display == nil {
                        for _ in 0..<20 where wantsCapture {
                            display = try await SCShareableContent.current.displays.first { $0.displayID == vd.displayID }
                            if display != nil { break }
                            try await Task.sleep(for: .milliseconds(250))
                        }
                    }
                    if wantsCapture {
                        guard let display else { fail("virtual display never appeared") }
                        let s = try makeStream(display)
                        stream = s
                        mirror.currentStream = s
                        try await s.startCapture()
                        captureStartedAt = ProcessInfo.processInfo.systemUptime
                    }
                } catch {
                    mirror.reset()
                    stream = nil
                    if wantsCapture { fail("capture failed: \(error)") }
                }
            }
            captureTask = nil
            reconcileCapture()
        }
    }

    func stop() async {
        shuttingDown = true
        if FileManager.default.fileExists(atPath: readyFile.path) {
            do { try FileManager.default.removeItem(at: readyFile) }
            catch { print("wow-span: could not clear the game resolution: \(error)") }
        }
        preparation?.cancel()
        tickTimer?.invalidate()
        if let cursorMonitor { NSEvent.removeMonitor(cursorMonitor) }
        if let focusObserver { NSWorkspace.shared.notificationCenter.removeObserver(focusObserver) }
        setVisible(false)
        wantsCapture = false
        mirror.onFirstFrame = nil
        if let pending = captureTask { await pending.value }
        reconcileCapture()
        if let pending = captureTask { await pending.value }
        display = nil
        vd = nil
        print("wow-span: virtual display released")
    }
}

@MainActor final class SpanApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let prefs = SpanPreferences()
    private var item: NSStatusItem?
    private let menu = NSMenu()
    private var enabledItem: NSMenuItem!
    private var span: Span?
    private var stopping = false
    private var terminating = false
    private var permissionsTimer: Timer?
    private var onboarding: (NSWindow, OnboardingActions, (Bool, Bool, Bool) -> Void)?
    private var screen = false
    private var access = false
    private var reportedMissing = false
    private var layoutAvailable = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        enabledItem = add("Enabled", #selector(toggleEnabled))
        _ = add("Open WowSpan Control", #selector(openControl))
        menu.addItem(.separator())
        _ = add("Permissions…", #selector(showPermissions))
        _ = add("Reveal WowSpan.app in Finder", #selector(revealApp))
        _ = add("Reveal run.log in Finder", #selector(revealLog))
        menu.addItem(.separator())
        _ = add("Quit WowSpan", #selector(quit))
        menu.delegate = self
        let events = DistributedNotificationCenter.default()
        events.addObserver(self, selector: #selector(preferencesChanged(_:)), name: SpanPreferences.changed, object: nil)
        events.addObserver(self, selector: #selector(openPermissionsRequested(_:)), name: SpanPreferences.openPermissions, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        refresh()
    }

    private func add(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    @objc private func preferencesChanged(_ note: Notification) {
        prefs.defaults.synchronize()
        refresh()
    }

    @objc private func openPermissionsRequested(_ note: Notification) { showPermissions() }
    @objc private func screenParametersChanged(_ note: Notification) { scheduleLayoutRefresh() }

    private func scheduleLayoutRefresh() {
        // Coalesce the display notifications generated while the virtual display is being positioned.
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(refresh), object: nil)
        perform(#selector(refresh), with: nil, afterDelay: 0.5)
    }
    @objc private func toggleEnabled() { prefs.setEnabled(!prefs.enabled); refresh() }

    @objc private func openControl() {
        NSWorkspace.shared.open(Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("WowSpan Control.app", isDirectory: true))
    }

    @objc private func showPermissions() {
        screen = hasScreenRecording()
        access = hasAccessibility()
        if screen && access {
            // macOS exposes one System Settings window. Open the panes in sequence.
            NSWorkspace.shared.open(URL(string: settingsURLs[0])!, configuration: .init()) { _, _ in
                DispatchQueue.main.async { NSWorkspace.shared.open(URL(string: settingsURLs[1])!) }
            }
        } else {
            if onboarding == nil { onboarding = makeOnboarding() }
            if let (window, _, _) = onboarding {
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
        refresh()
    }

    @objc private func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
    @objc private func revealLog() {
        let log = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("run.log")
        if FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            let alert = NSAlert()
            alert.messageText = "No run.log yet"
            alert.informativeText = "The watcher creates run.log when it launches WowSpan."
            alert.runModal()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func refresh() {
        let enabled = prefs.enabled
        screen = hasScreenRecording()
        access = hasAccessibility()
        let ready = screen && access
        onboarding?.2(screen, access, enabled)
        if enabled && !ready && !reportedMissing {
            print("wow-span: missing permissions (Screen Recording: \(screen), Accessibility: \(access)); open Permissions to finish setup")
        }
        reportedMissing = enabled && !ready
        let needsTimer = (enabled || onboarding?.0.isVisible == true) && !ready
        if needsTimer && permissionsTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.25
            RunLoop.main.add(timer, forMode: .common)
            permissionsTimer = timer
        } else if !needsTimer {
            permissionsTimer?.invalidate()
            permissionsTimer = nil
        }

        let connected = SpanDisplay.connected()
        let layout = DisplayLayout(selection: prefs.displaySelection, in: connected)
        layoutAvailable = layout != nil
        updateMenu()
        if enabled && ready && span == nil && !stopping && !terminating, let layout {
            let newSpan = Span(layout: layout, connected: connected)
            span = newSpan
            newSpan.onVisibilityChanged = { [weak self] in self?.updateMenu() }
            newSpan.onPlaced = { [weak self] in self?.scheduleLayoutRefresh() }
            newSpan.start()
        } else if let span, !enabled || !ready || (span.preparation == nil && layout != span.layout) {
            // Adding the canvas can temporarily mirror a physical display, removing it from
            // NSScreen. Recheck the layout after placeVirtual restores the physical displays.
            stopSpan()
        }
    }

    private func updateMenu() {
        if !prefs.showsMenuBar {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item?.menu = menu
        }
        let enabled = prefs.enabled
        enabledItem.state = enabled ? .on : .off
        if enabled && (!screen || !access) {
            item?.button?.attributedTitle = NSAttributedString(string: "⚠ WoW Span")
            item?.button?.toolTip = "WowSpan needs permissions"
        } else if !enabled {
            item?.button?.attributedTitle = NSAttributedString(string: "WoW Span Off", attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            item?.button?.toolTip = "WowSpan is disabled"
        } else if !layoutAvailable {
            item?.button?.attributedTitle = NSAttributedString(string: "⚠ WoW Span")
            item?.button?.toolTip = "Choose two connected displays in WowSpan Control"
        } else {
            let active = span?.active == true
            item?.button?.attributedTitle = NSAttributedString(string: "WoW Span")
            item?.button?.toolTip = active ? "WowSpan is mirroring" : "WowSpan is waiting for WoW"
        }
    }

    private func stopSpan() {
        guard let span, !stopping else { return }
        stopping = true
        Task { @MainActor in
            await span.stop()
            self.span = nil
            stopping = false
            if terminating { NSApp.reply(toApplicationShouldTerminate: true) }
            else { refresh() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminating = true
        guard span != nil else { return .terminateNow }
        stopSpan()
        return .terminateLater
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = SpanApp()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
