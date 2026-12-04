// wow-span: one big virtual display, mirrored slice-by-slice onto the physical screens.
// WoW runs Windowed on the virtual display, so Offhand sees one wide monitor; the mirror hides
// the title bar. Ctrl-C to quit: the virtual display vanishes with the process.
import AppKit
import ScreenCaptureKit
import Darwin

let refreshRate = 60.0  // calibration knob: match your slowest screen
let scale = CommandLine.arguments.contains("--retina") ? 2 : 1  // --retina: 2x pixels, sharp on 4K, heavier on the GPU

// Physical screens left→right. Every slice is as tall as the biggest screen (the game screen, 1:1);
// the others keep their own shape and are scaled, so no part of the canvas is ever off-screen.
func slices(_ sizes: [CGSize]) -> (CGSize, [CGRect]) {
    let h = sizes.max { $0.width * $0.height < $1.width * $1.height }?.height ?? 0
    var x: CGFloat = 0
    let rects = sizes.map { s -> CGRect in
        let w = (s.width * h / s.height).rounded()
        defer { x += w }
        return CGRect(x: x, y: 0, width: w, height: h)
    }
    return (CGSize(width: x, height: h), rects)
}

if CommandLine.arguments.contains("--selftest") {
    var (size, r) = slices([CGSize(width: 1920, height: 1080), CGSize(width: 900, height: 1600)])  // 16:9 game screen + portrait side screen
    precondition(size == CGSize(width: 2528, height: 1080))
    precondition(r[1] == CGRect(x: 1920, y: 0, width: 608, height: 1080))
    (size, r) = slices([CGSize(width: 1920, height: 1080), CGSize(width: 1600, height: 900)])  // + landscape 1600x900 side screen
    precondition(size == CGSize(width: 3840, height: 1080) && r[0].width == 1920)
    let game = CGRect(x: -2528, y: 28, width: 1815, height: 1049)
    precondition(clamp(CGPoint(x: -2000, y: 4), to: game) == CGPoint(x: -2000, y: 28))
    precondition(clamp(CGPoint(x: -700, y: 1000), to: game) == CGPoint(x: -714, y: 1000),
                 "a pointer at the crop's right edge must stay inside the game")
    let span = CGRect(x: -2528, y: 0, width: 2528, height: 1080)
    precondition(gameContent(in: span, on: span) == CGRect(x: 0, y: 28, width: 2528, height: 1052))
    let displaced = CGRect(x: -2548, y: 31, width: 1815, height: 1049)
    precondition(gameContent(in: span.offsetBy(dx: -20, dy: 0), on: span) == CGRect(x: 0, y: 28, width: 2508, height: 1052))
    precondition(gameContent(in: displaced, on: span) == CGRect(x: 0, y: 59, width: 1795, height: 1021),
                 "a narrow window still needs its entire client area mirrored")
    precondition(windowNeedsPlacement(displaced, on: span) && !windowNeedsPlacement(span, on: span))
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
    print("ok"); exit(0)
}

// Single instance. Two helpers would fight over the same virtual display: the second one's
// CGVirtualDisplay uses the same vendor/product/serial, and when it is torn down it takes the
// FIRST one's canvas with it. That is what tore the canvas out from under a running game.
// Hold an exclusive lock for our lifetime; the kernel releases it when we exit, however we exit.
// The self-test runs before the lock, so a build can be verified while a helper is live.
let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("com.scottlandes.wow-span.lock")
let lockFD = open(lockPath, O_CREAT | O_RDWR, 0o644)
if lockFD >= 0 {
    if flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
        print("wow-span: another instance is already running; exiting")
        exit(0)
    }
}

setvbuf(stdout, nil, _IONBF, 0)

func fail(_ message: String) -> Never {
    print("wow-span: \(message)")
    exit(1)
}

// Check both before creating the display. An unusable canvas must not attract WoW's window.
let missing = [
    AXIsProcessTrusted() ? nil : "Accessibility",
    CGPreflightScreenCaptureAccess() ? nil : "Screen & System Audio Recording"
].compactMap { $0 }
if !missing.isEmpty {
    fail("macOS did not authorize this build for \(missing.joined(separator: " and ")). Check WowSpan in System Settings > Privacy & Security.")
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let physical = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
guard !physical.isEmpty else { fail("no physical displays available") }
let (vsize, rects) = slices(physical.map(\.frame.size))

// Snapshot each real screen's mode and origin; creating the virtual display can disturb both.
func displayID(_ s: NSScreen) -> CGDirectDisplayID { s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID }
let saved = physical.map { s -> (CGDirectDisplayID, CGDisplayMode, CGRect) in
    let id = displayID(s); return (id, CGDisplayCopyDisplayMode(id)!, CGDisplayBounds(id))
}

let desc = CGVirtualDisplayDescriptor()
desc.queue = .main
desc.name = "WoW Span"
desc.maxPixelsWide = UInt32(vsize.width) * UInt32(scale)
desc.maxPixelsHigh = UInt32(vsize.height) * UInt32(scale)
desc.sizeInMillimeters = CGSize(width: vsize.width * 0.265, height: vsize.height * 0.265)
desc.vendorID = 0xF0F0; desc.productID = 1; desc.serialNum = 1
guard let vd = CGVirtualDisplay(descriptor: desc) else { fail("could not create virtual display") }
let settings = CGVirtualDisplaySettings()
settings.hiDPI = scale == 2 ? 1 : 0
settings.modes = [CGVirtualDisplayMode(width: UInt32(vsize.width) * UInt32(scale), height: UInt32(vsize.height) * UInt32(scale), refreshRate: refreshRate)!,
                  CGVirtualDisplayMode(width: UInt32(vsize.width), height: UInt32(vsize.height), refreshRate: refreshRate)!]
guard vd.apply(settings) else { fail("could not configure virtual display") }

// macOS auto-mirrors a new display onto the main one, and leaves the real screens mirrored
// when it goes away. Force it standalone, to the right of every physical screen.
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
    // Pick the mode that is vsize in points at the requested pixel scale.
    let opts = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
    if let modes = CGDisplayCopyAllDisplayModes(vd.displayID, opts) as? [CGDisplayMode],
       let m = modes.first(where: { $0.width == Int(vsize.width) && $0.pixelWidth == Int(vsize.width) * scale }) {
        CGConfigureDisplayWithDisplayMode(cfg, vd.displayID, m, nil)
    } else { print("wow-span: no \(scale)x mode offered; continuing at default") }
    return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
}

final class Mirror: NSObject, SCStreamOutput, SCStreamDelegate {
    var layers: [CALayer] = []
    // Screen output is delivered on the main queue, alongside the mirror and cursor timers.
    private(set) var hasFrame = false
    private(set) var lastDelivery: TimeInterval?
    private(set) var deliveredFirstFrame = false

    func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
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
                print("wow-span: virtual display \"WoW Span\" \(Int(vsize.width))x\(Int(vsize.height)) is live.")
            }
        case .idle:
            lastDelivery = ProcessInfo.processInfo.systemUptime
        case .blank, .suspended, .stopped:
            hasFrame = false
        @unknown default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { fail("capture stopped: \(error)") }
    }
}
let mirror = Mirror()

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
let arrowSize = arrow.image.size
let arrowImage = arrow.image.cgImage(forProposedRect: nil, context: nil, hints: nil)
var cursorLayers: [CALayer] = []
for (screen, r) in zip(physical, rects) {
    let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
    w.ignoresMouseEvents = true
    w.collectionBehavior = [.canJoinAllSpaces, .stationary]
    w.backgroundColor = .black
    let v = NSView(); v.wantsLayer = true
    v.layer!.contentsGravity = .resize
    v.layer!.contentsRect = CGRect(x: r.minX / vsize.width, y: r.minY / vsize.height,
                                   width: r.width / vsize.width, height: r.height / vsize.height)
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
    windows.append(w); mirror.layers.append(v.layer!)
    windowDisplays.append(displayID(screen))
}

// Mirror only while the frontmost window (first normal-layer window, front-to-back) sits on the
// virtual display, so Cmd-Tab away gives you your normal desktop back.
// (NSWorkspace.frontmostApplication is nil for a command-line process, so don't use it.)
// Windowed WoW (which Offhand requires) keeps the display's shape for its game area and puts a
// title bar on top, so it never quite fills the display. Mirror only the game area: the bottom
// `width / aspect` rows of the window. Returns that rect in virtual-display points, top-left origin.
var active = false
let wowOwner = "Wow"  // WoW's process name in the window list

// Anything else that opens on the invisible display (e.g. a browser link clicked in WoW) can't be
// seen or reached, so move it onto the main display.
func rescueStrayWindows() {
    let vb = CGDisplayBounds(vd.displayID)
    guard let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 && (w[kCGWindowOwnerName as String] as? String) != wowOwner {
        guard let b = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: b as! CFDictionary),
              r.width > 100, r.height > 100, vb.contains(CGPoint(x: r.midX, y: r.midY)),
              let pid = w[kCGWindowOwnerPID as String] as? pid_t else { continue }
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
func missionControlOpen() -> Bool {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.contains {
        ($0[kCGWindowOwnerName as String] as? String) == "Dock" && ($0[kCGWindowLayer as String] as? Int ?? 0) >= 18
            && (($0[kCGWindowBounds as String]).flatMap { CGRect(dictionaryRepresentation: $0 as! CFDictionary) }?.width ?? 0) > 300
    }
}

// Try once per WoW window: the client may impose a size limit, and repeatedly fighting that
// limit would move the game under the player's cursor.
var placedWoWWindow: CGWindowID?
func windowNeedsPlacement(_ frame: CGRect, on canvas: CGRect) -> Bool {
    abs(frame.minX - canvas.minX) > 1 || frame.width < canvas.width - 1
        || !canvas.contains(CGPoint(x: frame.midX, y: frame.midY))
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

func gameContent(in frame: CGRect, on canvas: CGRect) -> CGRect? {
    // Match the windowed title-bar allowance in wow-span-watch.sh. Never mirror the title bar
    // or map cursor positions into it, even when WoW is too narrow or partly off the canvas.
    let titleBar: CGFloat = 28
    guard frame.height > titleBar else { return nil }
    let content = CGRect(x: frame.minX, y: frame.minY + titleBar, width: frame.width, height: frame.height - titleBar)
        .intersection(canvas)
    guard !content.isEmpty else { return nil }
    return content.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
}

func gameRectOnVirtual() -> CGRect? {
    let canvas = CGDisplayBounds(vd.displayID)
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
          let front = list.first(where: { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0 }),
          (front[kCGWindowOwnerName as String] as? String) == wowOwner,
          let b = front[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: b as! CFDictionary),
          frame.width > 400
    else { return nil }
    if windowNeedsPlacement(frame, on: canvas) {
        placeWoWWindow(front, on: canvas)
    }
    guard canvas.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
    return gameContent(in: frame, on: canvas)
}
// Each physical screen shows one slice of `source` (WoW's game area); map a global point between a
// screen and the matching spot on the virtual display. nil if the point isn't on a mirrored area.
func mapCursor(_ p: CGPoint, toVirtual: Bool) -> CGPoint? {
    guard let src = source else { return nil }
    let vb = CGDisplayBounds(vd.displayID), k = src.width / vsize.width
    for (r, id) in zip(rects, windowDisplays) {
        let phys = CGDisplayBounds(id)
        let virt = CGRect(x: vb.minX + src.minX + r.minX * k, y: vb.minY + src.minY, width: r.width * k, height: src.height)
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
    for (layer, r) in zip(mirror.layers, rects) {
        let top = src.minY / vsize.height, h = src.height / vsize.height
        layer.contentsRect = CGRect(x: (src.minX + r.minX * k) / vsize.width, y: contentsYFromTop ? top : 1 - top - h,
                                    width: r.width * k / vsize.width, height: h)
    }
}
// Display reconfiguration (ours, or macOS reshuffling) can leave a mirror window off its screen.
// Recompute from CGDisplayBounds (always fresh; NSScreen frames can be stale) in Cocoa coordinates.
func realign() {
    let mainH = CGDisplayBounds(CGMainDisplayID()).height
    for (w, id) in zip(windows, windowDisplays) {
        let b = CGDisplayBounds(id)
        let f = CGRect(x: b.minX, y: mainH - b.maxY, width: b.width, height: b.height)
        if w.frame != f { w.setFrame(f, display: true) }
    }
}
var captureStartedAt: TimeInterval?
Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in  // fast enough to step aside for Mission Control
    if let started = captureStartedAt {
        let now = ProcessInfo.processInfo.systemUptime
        if !mirror.deliveredFirstFrame && now - started > 3 {
            fail("capture started but never delivered a game-display frame")
        }
        if active, mirror.hasFrame, let last = mirror.lastDelivery, now - last > 3 {
            fail("capture stalled; releasing the virtual display")
        }
    }
    let src: CGRect?
    if mirror.hasFrame {
        realign()
        rescueStrayWindows()
        src = missionControlOpen() ? nil : gameRectOnVirtual()
    } else {
        src = nil
    }
    let now = src != nil
    // Mission Control shrinks WoW to a thumbnail; only take the game area from the real window, so leaving
    // maps the cursor through the last true one.
    if now, let src, src != source { source = src; applyCrop(src) }
    guard now != active else { return }
    // Keep the cursor where it appears: map it through the mirror in whichever direction we switch.
    if let p = CGEvent(source: nil)?.location, let q = mapCursor(p, toVirtual: now) { CGWarpMouseCursorPosition(q) }
    active = now
    windows.forEach { now ? $0.orderFrontRegardless() : $0.orderOut(nil) }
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
        let size = windows[i].frame.size
        let point = CGPoint(x: sliceX * size.width / shownWidth,
                            y: layerY(forCanvasY: virtualPoint.y, source: source, canvas: canvas, windowHeight: size.height))
        let height = cursorHeightInCanvasPoints * size.height / source.height
        let bounds = CGRect(x: 0, y: 0, width: arrowSize.width * height / arrowSize.height, height: height)
        if layer.bounds != bounds { layer.bounds = bounds }
        if layer.position != point { layer.position = point }
        if layer.isHidden { layer.isHidden = false }
    }
}
func guardCursor() {
    // Event locations, display bounds, and warps all use Quartz global coordinates.
    guard let p = CGEvent(source: nil)?.location else { return }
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
        let edge = saved.map(\.2).min { $0.minX < $1.minX }!
        c = clamp(p, to: edge, allowRightEdge: true)  // preserve the Lan Mouse hand-off edge
    }
    if c != p { CGWarpMouseCursorPosition(c) }
    updateLocalCursor(at: c, on: vb)
}
NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { _ in guardCursor() }
Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in guardCursor() }  // backstop if events are missed

var stream: SCStream?
Task { do {
    try await Task.sleep(for: .seconds(1))
    guard placeVirtual() else { fail("could not place virtual display") }
    var display: SCDisplay?
    for _ in 0..<20 {
        display = try await SCShareableContent.current.displays.first { $0.displayID == vd.displayID }
        if display != nil { break }
        try await Task.sleep(for: .milliseconds(250))
    }
    guard let display else { fail("virtual display never appeared") }
    let cfg = SCStreamConfiguration()
    cfg.width = Int(vsize.width) * scale; cfg.height = Int(vsize.height) * scale
    cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(refreshRate))
    // Leave buffers available while the compositor is still displaying a previous IOSurface.
    cfg.queueDepth = 3
    // WoW draws its own cursor into the picture (HardwareCursor 0, set by wow-span-watch.sh): macOS's cursor
    // on the virtual display is a plain arrow, and after mouselook it would show on top of WoW's.
    cfg.showsCursor = false
    let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg, delegate: mirror)
    try s.addStreamOutput(mirror, type: .screen, sampleHandlerQueue: .main)
    try await s.startCapture()
    stream = s
    captureStartedAt = ProcessInfo.processInfo.systemUptime
} catch { fail("capture failed: \(error)") } }

app.run()
