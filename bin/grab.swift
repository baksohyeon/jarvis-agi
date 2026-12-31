// Grab a real window with a pinch in mid-air, carry it, fling it to another monitor.
// It only ever moves, raises and (to fit a smaller screen) resizes windows. It has no way to close one.
// All points are global CG points: origin at the top left of the built-in screen, y down.
import AppKit
import AVFoundation
import Vision

let testing = CommandLine.arguments.contains("--test")
/// A test with a made-up window in memory: nothing appears on any screen.
let headless = CommandLine.arguments.contains("--headless")
let HOME = NSHomeDirectory() + "/.local/share/jarvis-tts/grab"
func say(_ s: String) {
    let line = "\(Int(Date().timeIntervalSince1970)) \(s)\n"
    if testing { print(s); fflush(stdout); return }
    let path = HOME + "/grab.log"
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    if let f = FileHandle(forWritingAtPath: path) { _ = f.seekToEndOfFile(); f.write(line.data(using: .utf8)!); try? f.close() }
}

// MARK: sound (same recipe as the lab's)
func tone(_ seconds: Double, _ f: @escaping (Double) -> Double) -> NSSound? {
    let rate = 44100.0, n = Int(seconds * rate)
    var data = Data("RIFF".utf8)
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    put(UInt32(36 + n * 2)); data.append(Data("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16)); data.append(Data("data".utf8)); put(UInt32(n * 2))
    for i in 0..<n { let t = Double(i) / rate; put(Int16(max(-1, min(1, f(t) * min(1, t * 200) * pow(1 - t / seconds, 1.6))) * 9000)) }
    return NSSound(data: data)
}
var hiss = 0.0
let sounds: [String: NSSound?] = [
    "pick": tone(0.22) { t in sin(2 * .pi * (t < 0.07 ? 1250 : 1880) * t) * 0.35 },
    "drop": tone(0.09) { t in sin(2 * .pi * 900 * t) * 0.35 },
    "whoosh": tone(0.5) { t in hiss += (Double.random(in: -1...1) - hiss) * (0.05 + 0.3 * sin(.pi * t / 0.5)); return hiss * 1.1 },
]
func play(_ name: String) { if !testing, let s = sounds[name] ?? nil { s.stop(); s.volume = 0.35; s.play() } }

// MARK: screens
struct Screen { var frame: CGRect, visible: CGRect, name: String }
func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: NSScreen.screens[0].frame.maxY - r.maxY, width: r.width, height: r.height) }
func screens() -> [Screen] { NSScreen.screens.map { Screen(frame: flip($0.frame), visible: flip($0.visibleFrame), name: $0.localizedName) } }
func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { min(max(v, lo), max(lo, hi)) }
extension CGRect {
    var mid: CGPoint { CGPoint(x: midX, y: midY) }
    func nearest(_ p: CGPoint) -> CGPoint { CGPoint(x: clamp(p.x, minX, maxX - 1), y: clamp(p.y, minY, maxY - 1)) }
}
func gap(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
func screen(at p: CGPoint, _ all: [Screen]) -> Int { all.indices.min { gap(all[$0].frame.nearest(p), p) < gap(all[$1].frame.nearest(p), p) } ?? 0 }

/// Where a window thrown from screen `from` in direction `d` (y down) goes, or nil when nothing lies that way.
func target(from: Int, _ d: CGVector, _ all: [Screen]) -> Int? {
    let length = hypot(d.dx, d.dy)
    guard length > 0 else { return nil }
    var best: Int?, score: CGFloat = 0.2
    for i in all.indices where i != from {
        let v = CGVector(dx: all[i].frame.midX - all[from].frame.midX, dy: all[i].frame.midY - all[from].frame.midY)
        let c = (v.dx * d.dx + v.dy * d.dy) / (hypot(v.dx, v.dy) * length)
        if c > score { score = c; best = i }
    }
    return best
}
/// The same relative spot on the other screen, shrunk only if it would not fit.
func landing(_ r: CGRect, _ a: CGRect, _ b: CGRect) -> CGRect {
    let w = min(r.width, b.width), h = min(r.height, b.height)
    let fx = clamp((r.minX - a.minX) / max(1, a.width - r.width), 0, 1), fy = clamp((r.minY - a.minY) / max(1, a.height - r.height), 0, 1)
    return CGRect(x: b.minX + fx * (b.width - w), y: b.minY + fy * (b.height - h), width: w, height: h)
}
/// A window left partly off screen keeps enough of its title bar in reach.
func reachable(_ r: CGRect, _ all: [Screen]) -> CGRect {
    let bar = CGPoint(x: r.midX, y: r.minY), v = all[screen(at: bar, all)].visible
    var out = r
    out.origin.x = clamp(r.minX, v.minX - r.width + 120, v.maxX - 120)
    out.origin.y = clamp(r.minY, v.minY, v.maxY - 60)
    return out
}

/// Magnet-like zones at the edges of the screen under the cursor: corners are quarters, the sides halves,
/// the top fills, and on an ultrawide the bottom edge gives thirds.
func snapZone(_ p: CGPoint, _ all: [Screen]) -> CGRect? {
    let s = all[screen(at: p, all)], f = s.frame, v = s.visible, edge: CGFloat = 36, corner: CGFloat = 220
    let left = p.x < f.minX + edge, right = p.x > f.maxX - edge, top = p.y < f.minY + edge + (v.minY - f.minY), bottom = p.y > f.maxY - edge
    let nearLeft = p.x < f.minX + corner, nearRight = p.x > f.maxX - corner, nearTop = p.y < f.minY + corner, nearBottom = p.y > f.maxY - corner
    func part(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: v.minX + x * v.width, y: v.minY + y * v.height, width: w * v.width, height: h * v.height).integral
    }
    if (left && nearTop) || (top && nearLeft) { return part(0, 0, 0.5, 0.5) }
    if (right && nearTop) || (top && nearRight) { return part(0.5, 0, 0.5, 0.5) }
    if (left && nearBottom) || (bottom && nearLeft) { return part(0, 0.5, 0.5, 0.5) }
    if (right && nearBottom) || (bottom && nearRight) { return part(0.5, 0.5, 0.5, 0.5) }
    if left { return part(0, 0, 0.5, 1) }
    if right { return part(0.5, 0, 0.5, 1) }
    if top { return part(0, 0, 1, 1) }
    if bottom && f.width / f.height > 2 { let third = min(2, max(0, Int((p.x - f.minX) / f.width * 3))); return part(CGFloat(third) / 3, 0, 1.0 / 3, 1) }
    return nil
}

// MARK: windows
/// One window that can be moved. There is deliberately no close, minimise or quit here.
protocol Win: AnyObject { var frame: CGRect { get }; var title: String { get }; func move(_ p: CGPoint); func resize(_ s: CGSize); func raise(); func hold(_ on: Bool) }

let axQueue = DispatchQueue(label: "ax", qos: .userInteractive)
var moveCost: [Double] = []

final class AXWin: Win {
    let element: AXUIElement, title: String
    private(set) var frame: CGRect
    private var wanted: CGPoint?
    private let lock = NSLock()
    init(_ element: AXUIElement, _ frame: CGRect, _ title: String) { self.element = element; self.frame = frame; self.title = title }
    private func set(_ attribute: String, _ type: AXValueType, _ value: UnsafeRawPointer) {
        if let v = AXValueCreate(type, value) { AXUIElementSetAttributeValue(element, attribute as CFString, v) }
    }
    /// Only the newest position is sent, so a slow app never builds up a queue of old ones.
    func move(_ p: CGPoint) {
        frame.origin = p
        lock.lock(); let busy = wanted != nil; wanted = p; lock.unlock()
        if busy { return }
        axQueue.async {
            self.lock.lock(); var q = self.wanted!; self.wanted = nil; self.lock.unlock()
            let start = CACurrentMediaTime()
            self.set(kAXPositionAttribute, .cgPoint, &q)
            moveCost.append(CACurrentMediaTime() - start)
        }
    }
    private var sized: CGSize?
    func resize(_ s: CGSize) {
        frame.size = s
        lock.lock(); let busy = sized != nil; sized = s; lock.unlock()
        if busy { return }
        axQueue.async {
            self.lock.lock(); var v = self.sized!; self.sized = nil; self.lock.unlock()
            self.set(kAXSizeAttribute, .cgSize, &v)
        }
    }
    private var animated = false
    /// Electron and browser apps with "enhanced user interface" on animate every move and lag behind the hand,
    /// so it is off while the window is held and put back afterwards.
    func hold(_ on: Bool) {
        axQueue.async {
            var pid: pid_t = 0
            guard AXUIElementGetPid(self.element, &pid) == .success else { return }
            let app = AXUIElementCreateApplication(pid), name = "AXEnhancedUserInterface" as CFString
            AXUIElementSetMessagingTimeout(app, 0.25)
            if on {
                var v: CFTypeRef?
                self.animated = AXUIElementCopyAttributeValue(app, name, &v) == .success && v as? Bool == true
                if self.animated { AXUIElementSetAttributeValue(app, name, kCFBooleanFalse) }
            } else if self.animated { AXUIElementSetAttributeValue(app, name, kCFBooleanTrue) }
        }
    }
    func raise() {
        axQueue.async {
            AXUIElementPerformAction(self.element, kAXRaiseAction as CFString)
            var pid: pid_t = 0
            if AXUIElementGetPid(self.element, &pid) == .success { NSRunningApplication(processIdentifier: pid)?.activate() }
        }
    }
    /// What the app reports now, not what was asked for.
    static func read(_ e: AXUIElement) -> CGRect? {
        var a: CFTypeRef?, b: CFTypeRef?, p = CGPoint.zero, s = CGSize.zero
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &a) == .success,
              AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &b) == .success,
              let pv = a, let sv = b, CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID(),
              AXValueGetValue(pv as! AXValue, .cgPoint, &p), AXValueGetValue(sv as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
}

/// The frontmost ordinary window under a point. In a test only this process's own windows count.
func windowList(at p: CGPoint) -> (pid: pid_t, number: Int, frame: CGRect)? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let own = getpid()
    for w in list {
        guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, testing == (pid == own),
              (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
              let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
              r.width > 80, r.height > 60, r.contains(p) else { continue }
        return (pid, w[kCGWindowNumber as String] as? Int ?? 0, r)
    }
    return nil
}
func axWindow(pid: pid_t, frame: CGRect) -> AXWin? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success, let list = value as? [AXUIElement] else { return nil }
    for e in list {
        AXUIElementSetMessagingTimeout(e, 0.25)
        guard let r = AXWin.read(e), gap(r.origin, frame.origin) < 3, abs(r.width - frame.width) < 3, abs(r.height - frame.height) < 3 else { continue }
        var full: CFTypeRef?
        if AXUIElementCopyAttributeValue(e, "AXFullScreen" as CFString, &full) == .success, full as? Bool == true { return nil }
        var t: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXTitleAttribute as CFString, &t)
        return AXWin(e, r, t as? String ?? "")
    }
    return nil
}

// MARK: overlay (click-through, one panel per screen)
struct Look { var cursor: CGPoint?; var pinched = false; var hover: CGRect?; var held: CGRect?; var snap: CGRect?; var ring: Double?; var label = ""; var aux: CGPoint?; var auxLabel = ""; var auxRing: Double?; var note = ""; var screens: [CGRect] = []; var active = 0; var activeName = ""; var flash: CGRect? }
var look = Look()
final class Paint: NSView {
    var area = CGRect.zero
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        let ice = NSColor(red: 0.42, green: 0.86, blue: 1, alpha: 1), warm = NSColor(red: 1, green: 0.86, blue: 0.6, alpha: 1)
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -area.minX, dy: -area.minY) }
        if let r = look.held ?? look.hover {
            let held = look.held != nil, tint = held ? warm : ice
            let box = NSBezierPath(roundedRect: local(r).insetBy(dx: -4, dy: -4), xRadius: 14, yRadius: 14)
            if held { tint.withAlphaComponent(0.10).setFill(); box.fill(); tint.withAlphaComponent(0.25).setStroke(); box.lineWidth = 14; box.stroke() }
            tint.withAlphaComponent(held ? 1 : 0.6).setStroke(); box.lineWidth = held ? 4 : 2; box.stroke()
        }
        if let r = look.snap {
            let box = NSBezierPath(roundedRect: local(r).insetBy(dx: 6, dy: 6), xRadius: 16, yRadius: 16)
            warm.withAlphaComponent(0.14).setFill(); box.fill(); warm.setStroke(); box.lineWidth = 3; box.stroke()
        }
        if let c = look.cursor, area.contains(c) {
            let p = CGPoint(x: c.x - area.minX, y: c.y - area.minY), size: CGFloat = look.pinched ? 22 : 36
            let tint = look.pinched ? warm : ice
            for (radius, alpha) in [(78.0, 0.07), (62.0, 0.11), (48.0, 0.16)] {
                tint.withAlphaComponent(alpha).setFill(); NSBezierPath(ovalIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)).fill()
            }
            let ring = NSBezierPath(ovalIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2))
            NSColor.black.withAlphaComponent(0.6).setStroke(); ring.lineWidth = 11; ring.stroke()
            tint.setStroke(); ring.lineWidth = 6; ring.stroke()
            tint.setFill(); NSBezierPath(ovalIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)).fill()
            if let done = look.ring {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: p, radius: 56, startAngle: -90, endAngle: -90 + 360 * CGFloat(done))
                warm.setStroke(); arc.lineWidth = 7; arc.lineCapStyle = .round; arc.stroke()
            }
            NSAttributedString(string: look.label, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.6)]).draw(at: CGPoint(x: p.x + 44, y: p.y + 30))
        }
        if look.flash == area {
            let edge = NSBezierPath(rect: CGRect(origin: .zero, size: area.size).insetBy(dx: 7, dy: 7))
            ice.setStroke(); edge.lineWidth = 14; edge.stroke()
        }
        // where the pointer is among all the screens, on the screen it is on
        if look.cursor != nil, look.screens.indices.contains(look.active), look.screens[look.active] == area {
            let union = look.screens.dropFirst().reduce(look.screens[0]) { $0.union($1) }, k = 190 / union.width
            let corner = CGPoint(x: (area.width - 190) / 2, y: area.height - union.height * k - 44)
            func mini(_ r: CGRect) -> CGRect { CGRect(x: corner.x + (r.minX - union.minX) * k, y: corner.y + (r.minY - union.minY) * k, width: r.width * k, height: r.height * k) }
            NSColor.black.withAlphaComponent(0.65).setFill()
            NSBezierPath(roundedRect: CGRect(x: corner.x - 10, y: corner.y - 24, width: 210, height: union.height * k + 34), xRadius: 10, yRadius: 10).fill()
            for (i, s) in look.screens.enumerated() {
                let box = NSBezierPath(rect: mini(s).insetBy(dx: 1, dy: 1))
                (i == look.active ? ice.withAlphaComponent(0.55) : NSColor.white.withAlphaComponent(0.18)).setFill(); box.fill()
            }
            if let c = look.cursor { let dot = mini(CGRect(x: c.x, y: c.y, width: 0, height: 0)).origin; warm.setFill(); NSBezierPath(ovalIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)).fill() }
            NSAttributedString(string: look.activeName, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]).draw(at: CGPoint(x: corner.x, y: corner.y - 20))
        }
        // the helper hand: a violet diamond, so it is never taken for the pointer
        if let c = look.aux, area.contains(c) {
            let p = CGPoint(x: c.x - area.minX, y: c.y - area.minY), violet = NSColor(red: 0.78, green: 0.62, blue: 1, alpha: 1)
            let gem = NSBezierPath()
            gem.move(to: CGPoint(x: p.x, y: p.y - 22)); gem.line(to: CGPoint(x: p.x + 22, y: p.y)); gem.line(to: CGPoint(x: p.x, y: p.y + 22)); gem.line(to: CGPoint(x: p.x - 22, y: p.y)); gem.close()
            NSColor.black.withAlphaComponent(0.5).setStroke(); gem.lineWidth = 7; gem.stroke()
            violet.setStroke(); gem.lineWidth = 3.5; gem.stroke()
            if let done = look.auxRing {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: p, radius: 36, startAngle: -90, endAngle: -90 + 360 * CGFloat(done))
                violet.setStroke(); arc.lineWidth = 6; arc.stroke()
            }
            NSAttributedString(string: look.auxLabel, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.6)]).draw(at: CGPoint(x: p.x + 26, y: p.y + 16))
        }
        if !look.note.isEmpty && area.minX == 0 && area.minY == 0 {
            let text = NSAttributedString(string: "  \(look.note)  ", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black.withAlphaComponent(0.7)])
            text.draw(at: CGPoint(x: (area.width - text.size().width) / 2, y: area.height - 120))
        }
    }
}
var panels: [(NSPanel, Paint)] = []
func overlay() {
    panels.forEach { $0.0.orderOut(nil) }
    panels = NSScreen.screens.map { s in
        let p = NSPanel(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.hidesOnDeactivate = false; p.ignoresMouseEvents = true
        p.level = .screenSaver; p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.setFrame(s.frame, display: false)
        let v = Paint(frame: CGRect(origin: .zero, size: s.frame.size)); v.area = flip(s.frame)
        p.contentView = v
        p.orderFrontRegardless()
        return (p, v)
    }
}
/// Only screens with something on them now, or a moment ago, are redrawn: at display rate three full redraws are waste.
var drawn = Set<Int>()
func repaint() {
    let marks = [look.hover, look.held, look.snap].compactMap { $0?.insetBy(dx: -20, dy: -20) } + (look.cursor.map { [CGRect(x: $0.x - 90, y: $0.y - 90, width: 240, height: 180)] } ?? []) + (look.flash.map { [$0.insetBy(dx: 30, dy: 30)] } ?? []) + (look.aux.map { [CGRect(x: $0.x - 45, y: $0.y - 45, width: 230, height: 90)] } ?? [])
    for (i, p) in panels.enumerated() {
        let busy = marks.contains { $0.intersects(p.1.area) } || (!look.note.isEmpty && p.1.area.origin == .zero)
        if busy || drawn.contains(i) { p.1.needsDisplay = true }
        if busy { drawn.insert(i) } else { drawn.remove(i) }
    }
}

// MARK: hand to window
/// One frame of one hand. `at` is the middle knuckle in the mirrored image (x 0..aspect, y 0..1 up):
/// it stays put while the fingers close, so pinching does not nudge the aim.
/// `ratio` is nil when the fingertips are blurred or hidden: the pinch then stays as it was.
struct Hand { var at: SIMD2<Float>; var ratio: Float?; var splayed = false }

/// Where the hand's reach is in the camera picture. `center` puts the pointer in the middle of the screens.
/// Without `halfY` the two axes have the same gain, so the pointer goes the way and as far as the hand does.
struct Calibration: Codable {
    var center = [Float(0.89), 0.5], halfX: Float = 0.53, halfY: Float? = nil, relative: Bool? = nil
    /// The one hand that controls, "right" or "left".
    var hand: String? = nil
}

/// One hand as the camera sees it. `side` is the person's own "right" or "left", nil when unclear.
struct Seen { var at: SIMD2<Float>; var ratio: Float?; var splayed = false; var open = false; var side: String?; var size: Float = 0.1; var fist = false; var aspect: Float = 16 / 9 }

/// Picks the one hand that controls. It has to be the chosen hand, shown open and held briefly away from
/// the picture's edge; after that only it is followed until it has been gone for a second.
struct Selector {
    var lock: (at: SIMD2<Float>, side: String?, seen: Double)?
    var pending: (at: SIMD2<Float>, side: String?, since: Double)?
    let hold = 0.5
    mutating func pick(_ all: [Seen], want: String?, _ now: Double) -> (hand: Seen?, engaging: (at: SIMD2<Float>, done: Double)?) {
        if let l = lock {
            if now - l.seen > 1 { lock = nil } else {
                // The side is often misread for a frame, so right where the hand just was, it still counts.
                let near = all.filter { let d = simd_distance($0.at, l.at); return d < 0.3 && ($0.side == nil || $0.side == l.side || d < 0.08) }
                guard let h = near.min(by: { simd_distance($0.at, l.at) < simd_distance($1.at, l.at) }) else { return (nil, nil) }
                lock = (h.at, l.side ?? h.side, now)
                return (h, nil)
            }
        }
        let ready = all.filter { h in
            h.open && (want == nil || h.side == want) &&
            h.at.x > 0.06 * h.aspect && h.at.x < 0.94 * h.aspect && h.at.y > 0.06 && h.at.y < 0.94
        }
        guard let h = ready.max(by: { $0.size < $1.size }) else { pending = nil; return (nil, nil) }
        guard let p = pending, p.side == h.side, simd_distance(p.at, h.at) < 0.06 else { pending = (h.at, h.side, now); return (nil, (h.at, 0)) }
        let done = (now - p.since) / hold
        if done < 1 { return (nil, (h.at, done)) }
        pending = nil; lock = (h.at, h.side, now)
        return (h, nil)
    }
}

struct Euro {
    var x: SIMD2<Float>?, dx = SIMD2<Float>(), t = 0.0
    var lo: Float = 0.7, beta: Float = 20, hi: Float = 2
    mutating func apply(_ v: SIMD2<Float>, _ now: Double) -> SIMD2<Float> {
        guard let p = x else { x = v; t = now; return v }
        let dt = Float(max(1e-3, min(0.25, now - t)))
        dx += ((v - p) / dt - dx) * (1 / (1 + 1 / (2 * .pi * hi * dt)))
        let a = 1 / (1 + 1 / (2 * .pi * (lo + beta * simd_length(dx)) * dt))
        x = p + (v - p) * a; t = now
        return x!
    }
}

final class Engine {
    let enter: Float = 0.45, leave: Float = 0.65, grace = 0.35, fling: Float = 1.8
    /// Points of cursor travel per picture height of hand travel: slow hands are precise, fast hands go far.
    let fine: CGFloat = 1100, far: CGFloat = 6500, slow: Float = 0.12, fast: Float = 1.4
    /// Looking a window up can wait on a busy app, so it answers later.
    let find: (CGPoint, @escaping (Win?) -> Void) -> Void, hover: (CGPoint) -> CGRect?
    var lookups = 0, frameAt = 0.0, flying: (win: Win, end: CGRect)?
    var euro = Euro(), pinched = false, flips = 0, seen = -1e9
    var trail: [(t: Double, at: SIMD2<Float>)] = []
    var last: SIMD2<Float>?, lastAt = 0.0, lastRatio: Float?
    /// `cursor` is where the hand has put the pointer; `shown` eases towards it at display rate.
    /// The screen the pointer is on: the hand's reach maps to this one only.
    var display = 0, pushSince: Double?, crossedAt = -1e9, clutch = false
    /// Where the real mouse pointer is: the hand pointer starts there.
    var mouse: () -> CGPoint = { CGEvent(source: nil)?.location ?? .zero }
    var cursor: CGPoint, shown: CGPoint, ticker: Timer?, ticked = 0.0
    var cal = Calibration(), relative = false
    var saved: (Calibration) -> Void = { _ in }
    enum Request { case zero, firstCorner, secondCorner(SIMD2<Float>) }
    var selector = Selector()
    /// The helper hand. It only joins while the primary hand is engaged, and never moves the pointer.
    enum Pose { case pinch, open, fist, other }
    var helper = Selector(), pose = Pose.other, candidate = Pose.other, candidateFrames = 0
    var precise = false, offset = CGPoint.zero, lastGoal: CGPoint?
    var startFrame = CGRect.zero, sizing: (apart: Float, size: CGSize, hold: CGPoint)?, sizedAt = -1e9, resized = false
    var cancelSince: Double?, cancelArmed = false, cancelAnchor = SIMD2<Float>()
    var helperTrail: [(t: Double, at: SIMD2<Float>)] = [], helperSince = 0.0, undoneAt = -1e9
    var undo: [(win: Win, frame: CGRect)] = []
    var request: Request?, requested = 0.0, anchor = SIMD2<Float>(), anchored = -1.0, armed = true, noteUntil = 0.0
    var held: Win?, grabbed = CGPoint.zero, origin = CGPoint.zero
    var path: [(t: Double, frame: CGRect)] = []
    var zone: CGRect?, zoneSince = 0.0
    var flight: Timer?, hovered = -1.0
    var event = ""
    init(find: @escaping (CGPoint, @escaping (Win?) -> Void) -> Void, hover: @escaping (CGPoint) -> CGRect?) {
        self.find = find; self.hover = hover
        cursor = CGEvent(source: nil)?.location ?? CGPoint(x: 700, y: 500); shown = cursor
        display = screen(at: cursor, screens())
    }
    func union(_ all: [Screen]) -> CGRect { all.dropFirst().reduce(all[0].frame) { $0.union($1.frame) } }
    /// Absolute mapping on the current screen, before clamping to it.
    func raw(_ at: SIMD2<Float>, _ all: [Screen]) -> CGPoint {
        let f = all[min(display, all.count - 1)].frame, gx = f.width / CGFloat(2 * cal.halfX), gy = cal.halfY.map { f.height / CGFloat(2 * $0) } ?? gx
        return CGPoint(x: f.midX + CGFloat(at.x - cal.center[0]) * gx, y: f.midY - CGFloat(at.y - cal.center[1]) * gy)
    }
    func place(_ at: SIMD2<Float>, _ all: [Screen]) -> CGPoint { all[min(display, all.count - 1)].frame.nearest(raw(at, all)) }
    /// The hand position that would put the pointer on `p`, on the current screen.
    func unplace(_ p: CGPoint, _ all: [Screen]) -> SIMD2<Float> {
        let f = all[min(display, all.count - 1)].frame, gx = f.width / CGFloat(2 * cal.halfX), gy = cal.halfY.map { f.height / CGFloat(2 * $0) } ?? gx
        return [cal.center[0] + Float((p.x - f.midX) / gx), cal.center[1] - Float((p.y - f.midY) / gy)]
    }
    /// Makes `to` the current screen with the pointer in its middle. The pointer then waits there while the
    /// hand comes back to the middle of its reach, where the mapping is exact again.
    func enter(_ to: Int, _ hand: SIMD2<Float>?, _ now: Double) {
        let all = screens()
        display = to; crossedAt = now; pushSince = nil; clutch = true
        cursor = all[to].frame.mid; shown = cursor
        if let h = hand, !relative { let g = raw(h, all); offset = CGPoint(x: cursor.x - g.x, y: cursor.y - g.y) } else { offset = .zero }
        flash(to)
    }
    func flash(_ to: Int) {
        let f = screens()[to].frame
        look.flash = f; repaint()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if look.flash == f { look.flash = nil; repaint() } }
    }
    func show(_ note: String, _ now: Double, for seconds: Double = 3) { look.note = note; noteUntil = now + seconds; tell(note); repaint() }
    var tell: (String) -> Void = { _ in }
    func ask(_ r: Request, _ now: Double) {
        request = r; requested = now; anchored = -1; selector = Selector(); dropHelper()
        if case .zero = r { show("손을 편 채 편한 가운데 위치에서 멈추세요", now, for: 30) }
        else { show("팔을 편하게 뻗어 왼쪽 위에서 손을 펴고 멈추세요", now, for: 30) }
    }
    /// An open hand held still for 1.5 s. Unasked, it must be a spread palm, so aiming never recalibrates.
    func calibrate(_ h: Hand, _ now: Double) {
        var ready = held == nil && !pinched && (request == nil ? h.splayed && armed : (h.ratio ?? 0) > leave)
        if case .secondCorner(let first) = request, simd_distance(first, h.at) < 0.25 { ready = false }
        if request == nil && !h.splayed { armed = true }
        if !ready || anchored < 0 || simd_distance(anchor, h.at) > 0.035 { anchor = h.at; anchored = ready ? now : -1; look.ring = nil; return }
        let done = (now - anchored) / 1.5
        look.ring = done > 0.2 ? min(1, done) : nil
        guard done >= 1 else { return }
        look.ring = nil; anchored = -1; armed = false
        // the hand that sets the calibration is the one that controls from now on
        if let side = selector.lock?.side { cal.hand = side }
        switch request {
        case .firstCorner:
            request = .secondCorner(anchor); requested = now
            show("이번엔 오른쪽 아래에서 멈추세요", now, for: 30)
            return
        case .secondCorner(let first):
            request = nil
            let half = SIMD2<Float>(anchor.x - first.x, first.y - anchor.y) / 2
            guard half.x > 0.12, half.y > 0.06 else { show("범위가 너무 좁습니다. bin/grab calibrate 를 다시 해주세요", now, for: 5); return }
            cal.center = [(first.x + anchor.x) / 2, (first.y + anchor.y) / 2]; cal.halfX = half.x; cal.halfY = half.y
            show("범위를 맞췄습니다", now)
        default:
            request = nil
            cal.center = [anchor.x, anchor.y]
            show("영점을 맞췄습니다", now)
        }
        saved(cal)
        let all = screens()
        offset = .zero; cursor = all[display].frame.mid; shown = cursor
    }
    /// Relative mode moves the pointer by how far the hand moved, like a mouse; absolute mode places it.
    func steer(_ at: SIMD2<Float>, _ ratio: Float?, _ now: Double, _ all: [Screen]) {
        let p = euro.apply([at.x, -at.y], now)
        defer { last = p; lastAt = now; if ratio != nil { lastRatio = ratio } }
        guard let q = last else {
            // A hand joining, or coming back, takes up the pointer where the mouse is and moves it from there.
            let m = mouse()
            display = screen(at: m, all); cursor = all[display].frame.nearest(m); shown = cursor
            let spot = self.raw([p.x, -p.y], all)
            offset = CGPoint(x: cursor.x - spot.x, y: cursor.y - spot.y); lastGoal = spot; clutch = false
            return
        }
        let dt = Float(max(1e-3, min(0.25, now - lastAt))), d = p - q, speed = simd_length(d) / dt
        let k = min(max((speed - slow) / (fast - slow), 0), 1)
        var gain = fine + (far - fine) * CGFloat(k * k * (3 - 2 * k))
        // Fingers closing or opening shake the hand: hold the pointer nearly still unless it is really travelling.
        var steady: CGFloat = 1
        if let r = ratio, let was = lastRatio, speed < 0.8 { steady = CGFloat(min(max(1 - (abs(r - was) / dt - 1) / 3, 0.15), 1)) }
        if !relative {
            let spot = raw([p.x, -p.y], all)
            let moved = CGVector(dx: spot.x - (lastGoal ?? spot).x, dy: spot.y - (lastGoal ?? spot).y)
            lastGoal = spot
            // While the pointer sits away from the 1:1 spot (after fine mode or a screen change), travel
            // that brings the two together moves nothing; travel the other way moves the pointer.
            func absorb(_ o: CGFloat, _ m: CGFloat) -> CGFloat { o * m > 0 ? (abs(m) >= abs(o) ? 0 : o - m) : o }
            if precise { offset = CGPoint(x: offset.x - moved.dx * 0.7, y: offset.y - moved.dy * 0.7) }
            else if clutch { offset = CGPoint(x: absorb(offset.x, moved.dx), y: absorb(offset.y, moved.dy)); clutch = hypot(offset.x, offset.y) > 1 }
            let goal = CGPoint(x: spot.x + offset.x, y: spot.y + offset.y), f = all[display].frame, inside = f.nearest(goal)
            // pushing on past an edge, slowly and for a moment, goes to the screen on that side
            let over = CGVector(dx: goal.x - inside.x, dy: goal.y - inside.y), resist = 0.09 * f.width / CGFloat(2 * cal.halfX)
            // Travel far beyond an edge drags the starting point along, so coming back answers at once.
            offset.x -= over.dx - clamp(over.dx, -1.6 * resist, 1.6 * resist); offset.y -= over.dy - clamp(over.dy, -1.6 * resist, 1.6 * resist)
            if hypot(over.dx, over.dy) > resist && speed < 1.2 && now - crossedAt > 0.8, let to = target(from: display, over, all) {
                if pushSince == nil { pushSince = now }
                if now - pushSince! >= 0.25 { enter(to, [p.x, -p.y], now); return }
            } else { pushSince = nil }
            cursor = f.nearest(CGPoint(x: cursor.x + (inside.x - cursor.x) * steady, y: cursor.y + (inside.y - cursor.y) * steady))
            return
        }
        gain *= steady * (precise ? 0.3 : 1)
        let next = CGPoint(x: cursor.x + CGFloat(d.x) * gain, y: cursor.y + CGFloat(d.y) * gain)
        display = screen(at: next, all); cursor = all[display].frame.nearest(next)
    }
    func draw() {
        look.cursor = shown; look.pinched = pinched
        let all = screens()
        display = min(display, all.count - 1)
        look.screens = all.map(\.frame); look.active = screen(at: shown, all); look.activeName = all[look.active].name
        if let w = held {
            w.move(CGPoint(x: origin.x + shown.x - grabbed.x, y: origin.y + shown.y - grabbed.y))
            look.held = w.frame; look.hover = nil
        }
        repaint()
    }
    /// Fills the gaps between 30 fps camera frames.
    func animate() {
        guard ticker == nil else { return }
        ticked = CACurrentMediaTime()
        let rate = Double(max(60, NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60))
        ticker = Timer.scheduledTimer(withTimeInterval: 1 / rate, repeats: true) { [weak self] t in
            guard let self else { return t.invalidate() }
            let now = CACurrentMediaTime(), k = CGFloat(1 - exp(-(now - self.ticked) / 0.022))
            self.ticked = now
            if gap(self.shown, self.cursor) < 0.5 { return }
            self.shown = CGPoint(x: self.shown.x + (self.cursor.x - self.shown.x) * k, y: self.shown.y + (self.cursor.y - self.shown.y) * k)
            self.draw()
        }
    }
    func rest() { pushSince = nil; offset = .zero; lastGoal = nil; precise = false; anchored = -1; look.ring = nil; armed = true; ticker?.invalidate(); ticker = nil; euro.x = nil; last = nil; lastRatio = nil; trail = []; zone = nil; look.snap = nil }
    /// Fastest stretch of about 90 ms in the last quarter second, in picture heights per second, y down.
    func velocity(_ now: Double) -> CGVector {
        var best = SIMD2<Float>(), recent = trail.filter { now - $0.t < 0.25 }
        while recent.count > 1 {
            let last = recent.removeLast()
            guard let first = recent.last(where: { last.t - $0.t >= 0.06 }) else { continue }
            let v = (last.at - first.at) / Float(last.t - first.t)
            if simd_length(v) > simd_length(best) { best = v }
        }
        return CGVector(dx: CGFloat(best.x), dy: CGFloat(-best.y))
    }
    /// All hands in one camera frame: only the chosen, engaged one reaches `feed`.
    func see(_ hands: [Seen], _ now: Double) {
        // while calibration is asked for, either hand may answer
        let (h, engaging) = selector.pick(hands.filter { h in helper.lock.map { simd_distance($0.at, h.at) >= 0.04 } ?? true }, want: request == nil ? cal.hand ?? "right" : nil, now)
        feed(h.map { Hand(at: $0.at, ratio: $0.ratio, splayed: $0.splayed) }, now)
        let side = selector.lock?.side ?? selector.pending?.side
        let name = side == "left" ? "왼손" : side == "right" ? "오른손" : "손"
        if h != nil { look.label = name; repaint() }
        else if let e = engaging, held == nil {
            let all = screens()
            look.cursor = all[screen(at: mouse(), all)].frame.nearest(mouse()); look.ring = e.done; look.label = "\(name) 확인 중"; repaint()
        } else if selector.lock == nil && held == nil && look.cursor != nil { look.cursor = nil; look.ring = nil; look.label = ""; repaint() }
        // the helper: the other hand, engaged the same way, and only alongside the primary
        guard request == nil, let main = selector.lock else { dropHelper(); return }
        let other = (main.side ?? cal.hand ?? "right") == "left" ? "right" : "left"
        let (aid, joining) = helper.pick(hands.filter { simd_distance($0.at, main.at) >= 0.08 }, want: other, now)
        let word = other == "left" ? "왼손" : "오른손"
        if let a = aid { assist(a, word, now) }
        else if helper.lock == nil {
            dropHelper()
            if let j = joining { look.aux = beside(j.at); look.auxRing = j.done; look.auxLabel = "보조 \(word) 확인 중"; repaint() }
        } else { precise = false; sizing = nil; cancelSince = nil; candidateFrames = 0 }
    }
    /// Where to draw the helper: shifted the same way as the pointer.
    func beside(_ at: SIMD2<Float>) -> CGPoint {
        let all = screens(), g = raw(at, all)
        return all[display].frame.nearest(CGPoint(x: g.x + offset.x, y: g.y + offset.y))
    }
    func dropHelper() {
        guard helper.lock != nil || helper.pending != nil || look.aux != nil else { return }
        if helper.lock != nil { helper = Selector() }
        pose = .other; candidate = .other; candidateFrames = 0; precise = false; sizing = nil; cancelSince = nil; cancelArmed = false; helperTrail = []
        look.aux = nil; look.auxRing = nil; repaint()
    }
    func assist(_ a: Seen, _ word: String, _ now: Double) {
        let joined = helperTrail.isEmpty
        if joined { helperSince = now; cancelArmed = true }
        helperTrail.append((now, a.at)); helperTrail.removeAll { now - $0.t > 0.2 }
        let pinching = !a.fist && (a.ratio.map { $0 < (pose == .pinch ? leave : enter) } ?? (pose == .pinch))
        let raw: Pose = a.fist ? .fist : pinching ? .pinch : a.open ? .open : .other
        candidateFrames = raw == candidate ? candidateFrames + 1 : 1; candidate = raw
        if joined || candidateFrames >= (raw == .fist ? 3 : 2) { pose = raw }
        var doing = ""
        precise = pose == .fist
        if precise { doing = "정밀" }
        if pose != .open { cancelArmed = true; cancelSince = nil }
        look.auxRing = nil
        if let w = held, let main = selector.lock {
            // two pinches: the distance between the hands is the window's size
            if pose == .pinch {
                let apart = simd_distance(a.at, main.at)
                if sizing == nil {
                    sizing = (max(0.05, apart), w.frame.size, CGPoint(x: (grabbed.x - origin.x) / max(1, w.frame.width), y: (grabbed.y - origin.y) / max(1, w.frame.height)))
                }
                let z = sizing!, k = CGFloat(apart / z.apart), all = screens(), room = all[screen(at: cursor, all)].visible
                let size = CGSize(width: clamp(z.size.width * k, 320, room.width).rounded(), height: clamp(z.size.height * k, 200, room.height).rounded())
                if abs(size.width - w.frame.width) > 3 || abs(size.height - w.frame.height) > 3 {
                    // the pointer keeps the same relative spot on the window
                    origin = CGPoint(x: grabbed.x - z.hold.x * size.width, y: grabbed.y - z.hold.y * size.height)
                    w.resize(size); resized = true; draw()
                }
                sizedAt = now; zone = nil; look.snap = nil; doing = "크기 조절"
            } else { sizing = nil }
            // an open palm that appears during the hold and stays still for a second puts the window back
            if pose == .open && cancelArmed && !resized {
                if cancelSince == nil || simd_distance(a.at, cancelAnchor) > 0.06 { cancelSince = now; cancelAnchor = a.at }
                let done = now - cancelSince!
                look.auxRing = done > 0.15 ? min(1, done) : nil
                doing = "취소"
                if done >= 1 { cancel(); doing = "" }
            }
        } else {
            sizing = nil; cancelSince = nil
            // a quick sideways swipe of the open helper hand takes back the last move
            if a.open, now - helperSince > 0.6, now - undoneAt > 1, let first = helperTrail.first, now - first.t > 0.08 {
                let v = (a.at - first.at) / Float(now - first.t)
                if abs(v.x) > fling && abs(v.x) > 2 * abs(v.y) { undoneAt = now; takeBack(now) }
            }
        }
        if helper.lock != nil {
            look.aux = beside(a.at); look.auxLabel = "보조 \(word)" + (doing.isEmpty ? "" : " · " + doing); repaint()
        }
    }
    func put(_ w: Win, _ r: CGRect) { w.resize(r.size); w.move(r.origin); w.resize(r.size) }
    /// Puts the held window back. The primary pinch must open before it can grab again.
    func cancel() {
        guard let w = held else { return }
        held = nil; sizing = nil; cancelSince = nil; cancelArmed = false; zone = nil; look.held = nil; look.snap = nil; look.auxRing = nil
        put(w, onScreen(startFrame)); w.hold(false); event = "cancelled"
        play("drop"); say("cancelled \(w.title)")
    }
    func takeBack(_ now: Double) {
        guard held == nil, let last = undo.popLast() else { return }
        flight?.invalidate(); flight = nil; look.held = nil
        put(last.win, onScreen(last.frame)); event = "undone"
        play("whoosh"); show("되돌렸습니다", now, for: 1.5); say("undid \(last.win.title)")
    }
    func remember(_ w: Win) { undo.append((w, startFrame)); if undo.count > 10 { undo.removeFirst() } }
    func feed(_ hand: Hand?, _ now: Double) {
        let all = screens()
        guard !all.isEmpty else { return }
        frameAt = CACurrentMediaTime()
        expire(now)
        guard let h = hand else {
            if now - seen > grace {
                if held != nil { release(seen, all) }
                pinched = false; flips = 0; dropHelper(); rest(); look = Look(note: look.note); repaint()
            }
            return
        }
        // After a gap the old filter state would drag the cursor from where the hand was.
        if now - seen > grace { rest() }
        seen = now
        trail.append((now, h.at)); trail.removeAll { now - $0.t > 0.5 }
        steer(h.at, h.ratio, now, all)
        calibrate(h, now)
        animate()
        // two frames in a row before the pinch changes, on top of the two thresholds
        let closed = h.ratio.map { $0 < (pinched ? leave : enter) } ?? pinched
        flips = closed != pinched ? flips + 1 : 0
        if flips >= 2 {
            pinched = closed; flips = 0
            if pinched { grab() } else if held != nil { release(now, all) }
        }
        if let w = held {
            path.append((now, w.frame)); path.removeAll { now - $0.t > 0.6 }
            // a zone arms only when the hand lingers there, so a flick passing an edge does not snap
            let v = velocity(now), z = hypot(v.dx, v.dy) < 0.8 && now - sizedAt > 0.35 ? snapZone(cursor, all) : nil
            if z != zone { zone = z; zoneSince = now }
            look.snap = zone != nil && now - zoneSince > 0.18 ? zone : nil
        } else if now - hovered > 0.1 { hovered = now; look.hover = pinched ? nil : hover(cursor) }
        draw()
    }
    func grab() {
        flight?.invalidate(); flight = nil; flying = nil
        lookups += 1
        let asked = lookups
        find(cursor) { [weak self] found in
            // the fingers may have opened, or closed again, while the app was answering
            guard let self, asked == self.lookups, self.pinched, self.held == nil else { return }
            guard let w = found else { self.event = "nothing"; return }
            self.take(w)
        }
    }
    func take(_ w: Win) {
        held = w; grabbed = cursor; shown = cursor; origin = w.frame.origin; path = []; zone = nil; event = "picked"
        startFrame = w.frame; resized = false; sizing = nil; cancelSince = nil; cancelArmed = pose != .open
        w.hold(true); w.raise(); play("pick")
        say("picked \(w.title)")
    }
    /// Notes and calibration requests run out whether or not a hand is in view.
    func expire(_ now: Double) {
        if noteUntil > 0 && now > noteUntil { look.note = ""; noteUntil = 0; repaint() }
        if request != nil && now - requested > 30 { request = nil; show("영점 조절을 취소했습니다", now) }
    }
    /// Camera frames that stop coming must not leave a window stuck in the hand.
    func watchdog(_ wall: Double) {
        guard held != nil, wall - frameAt > 1 else { return }
        look.snap = nil; sizing = nil
        release(seen + 10, screens())
        pinched = false; flips = 0; rest(); repaint()
    }
    /// Before quitting: end a throw where it was going, set down what is held, give the app its animation back.
    func letGo() {
        lookups += 1
        if let f = flying { flight?.invalidate(); flight = nil; flying = nil; put(f.win, f.end) }
        if let w = held { held = nil; look.held = nil; w.move(reachable(w.frame, screens()).origin); w.hold(false) }
    }
    /// A remembered place may be off every screen by now.
    func onScreen(_ r: CGRect) -> CGRect {
        let all = screens(), v = all[screen(at: r.mid, all)].visible
        return reachable(CGRect(x: r.minX, y: r.minY, width: min(r.width, v.width), height: min(r.height, v.height)), all)
    }
    func release(_ now: Double, _ all: [Screen]) {
        guard let w = held else { return }
        shown = cursor; draw()
        let snap = look.snap
        held = nil; look.held = nil; look.snap = nil; zone = nil
        defer { w.hold(false) }
        let v = velocity(now)
        // A flick carries the window along (often onto another screen) before the fingers open,
        // so it is judged from where the window was when the flick began.
        let start = path.first { now - $0.t < 0.35 }?.frame ?? w.frame, from = screen(at: start.mid, all)
        if w.frame != startFrame || hypot(v.dx, v.dy) > CGFloat(fling) || snap != nil { remember(w) }
        // hands pulling apart to resize are not a flick
        if now - sizedAt > 0.35, hypot(v.dx, v.dy) > CGFloat(fling), let to = target(from: from, v, all) {
            event = "threw \(to)"
            say("threw to \(all[to].name)")
            play("whoosh")
            fly(w, landing(start, all[from].visible, all[to].visible), all[to].visible)
            enter(to, last.map { [$0.x, -$0.y] }, now)
        } else if let r = snap {
            event = "snapped"
            say("snapped to \(Int(r.width))x\(Int(r.height))")
            // size, place, size: an app may refuse a size that does not fit where it still is
            w.resize(r.size); w.move(r.origin); w.resize(r.size); play("drop")
        } else {
            event = "placed"
            w.move(reachable(w.frame, all).origin); play("drop")
        }
    }
    func fly(_ w: Win, _ end: CGRect, _ area: CGRect) {
        let start = w.frame.origin, began = CACurrentMediaTime()
        if end.size != w.frame.size { w.resize(end.size) }
        flying = (w, end)
        flight = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] timer in
            let k = min(1, (CACurrentMediaTime() - began) / 0.32), e = CGFloat(1 - pow(1 - k, 3))
            w.move(CGPoint(x: start.x + (end.minX - start.x) * e, y: start.y + (end.minY - start.y) * e))
            look.held = k < 1 ? w.frame : nil; repaint()
            if k >= 1 {
                timer.invalidate(); self?.flight = nil; self?.flying = nil
                // an app may refuse part of a move across screens while it is still its old size
                if end.size != w.frame.size { w.resize(end.size) }
                w.move(end.origin)
            }
        }
    }
}

// MARK: camera
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession(), queue = DispatchQueue(label: "hands", qos: .userInteractive), ask = VNDetectHumanHandPoseRequest()
    var followed: [SIMD2<Float>] = [], lastSize: Float = 0.1, frames = 0, sighted = 0, unsure = 0, rejected = 0, took = 0.0, lag = 0.0, since = CACurrentMediaTime()
    var onHands: ([Seen], Double) -> Void = { _, _ in }

    func start() -> String? {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices
        guard let camera = found.first, let input = try? AVCaptureDeviceInput(device: camera) else { return "맥북 내장 카메라를 찾지 못했습니다" }
        let out = AVCaptureVideoDataOutput()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .vga640x480
        guard session.canAddInput(input), session.canAddOutput(out) else { return "카메라를 열 수 없습니다" }
        session.addInput(input); session.addOutput(out)
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        ask.maximumHandCount = 4
        // Left and right are read from the picture, so it must not arrive mirrored.
        if let c = out.connection(with: .video), c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = false }
        queue.async { self.session.startRunning() }
        return nil
    }
    func stop() { queue.sync { session.stopRunning() } }
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let asked = CACurrentMediaTime()
        try? VNImageRequestHandler(cmSampleBuffer: buffer, orientation: .up).perform([ask])
        let answered = CACurrentMediaTime()
        let aspect = CMSampleBufferGetImageBuffer(buffer).map { Float(CVPixelBufferGetWidth($0)) / Float(CVPixelBufferGetHeight($0)) } ?? 16 / 9
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
        var found: [Seen] = []
        for hand in ask.results ?? [] {
            guard let p = try? hand.recognizedPoints(.all), let knuckle = p[.middleMCP] else { continue }
            func at(_ q: VNRecognizedPoint) -> SIMD2<Float> { [Float(1 - q.location.x) * aspect, Float(q.location.y)] }
            // The hand already followed is kept on weaker evidence than a new one needs to start.
            let near = followed.contains { simd_distance(at(knuckle), $0) < 0.3 }
            guard knuckle.confidence > (near ? 0.1 : 0.3) else { continue }
            var size = near ? lastSize : 0
            if let w = p[.wrist], w.confidence > 0.2 { size = max(0.03, simd_distance(at(w), at(knuckle))) }
            if let i = p[.indexMCP], let l = p[.littleMCP], min(i.confidence, l.confidence) > 0.2 { size = max(size, 1.4 * simd_distance(at(i), at(l))) }
            guard size > 0 else { continue }
            var ratio: Float?
            if let t = p[.thumbTip], let i = p[.indexTip], min(t.confidence, i.confidence) > 0.25 { ratio = simd_distance(at(t), at(i)) / size }
            if ratio == nil && !near { continue }
            var open = false, splayed = false
            if let w = p[.wrist], let i = p[.indexTip], let l = p[.littleTip], let r = ratio,
               [i, l, p[.middleTip], p[.ringTip]].allSatisfy({ q in q.map { $0.confidence > 0.3 && simd_distance(at($0), at(w)) / size > 1.6 } ?? false }) {
                open = r > 0.65
                splayed = r > 1 && simd_distance(at(i), at(l)) / size > 1.2
            }
            // all four fingers curled into the palm
            var fist = false
            if let w = p[.wrist] {
                fist = [p[.indexTip], p[.middleTip], p[.ringTip], p[.littleTip]].allSatisfy { q in q.map { $0.confidence > 0.15 && simd_distance(at($0), at(w)) / size < 1.3 } ?? false }
            }
            let side: String? = hand.chirality == .left ? "left" : hand.chirality == .right ? "right" : nil
            found.append(Seen(at: at(knuckle), ratio: ratio, splayed: splayed, open: open, side: side, size: size, fist: fist, aspect: aspect))
        }
        DispatchQueue.main.async { self.onHands(found, pts) }
        let hand = followed.first.flatMap { f in found.first { simd_distance($0.at, f) < 0.3 } }
        if let h = hand { lastSize = h.size; unsure += h.ratio == nil ? 1 : 0 }
        else if !(ask.results ?? []).isEmpty { rejected += 1 }
        frames += 1; sighted += hand == nil ? 0 : 1; took += answered - asked; lag += CACurrentMediaTime() - pts
        let span = CACurrentMediaTime() - since
        if span >= 5 {
            var line = String(format: "%.0f fps, hand seen %d%% (fingers unclear %d, rejected %d of %d), vision %.0f ms, frame age %.0f ms", Double(frames) / span, sighted * 100 / frames, unsure, rejected, frames, took / Double(frames) * 1000, lag / Double(frames) * 1000)
            axQueue.async {
                if !moveCost.isEmpty { let m = moveCost.sorted(); line += String(format: ", window move %.1f ms (p95 %.1f)", m[m.count / 2] * 1000, m[m.count * 95 / 100] * 1000); moveCost = [] }
                say(line)
            }
            unsure = 0; rejected = 0; frames = 0; sighted = 0; took = 0; lag = 0; since = CACurrentMediaTime()
        }
    }
}

// MARK: test (synthetic hand, only windows this process made)
final class OwnWin: Win {
    let window: NSWindow
    init(_ w: NSWindow) { window = w }
    var title: String { window.title }
    var frame: CGRect { flip(window.frame) }
    func move(_ p: CGPoint) { window.setFrameOrigin(CGPoint(x: p.x, y: NSScreen.screens[0].frame.maxY - p.y - window.frame.height)) }
    func resize(_ s: CGSize) { let top = window.frame.maxY; window.setFrame(CGRect(x: window.frame.minX, y: top - s.height, width: s.width, height: s.height), display: true) }
    func raise() { window.orderFrontRegardless() }
    func hold(_ on: Bool) {}
}
final class FakeWin: Win {
    var frame: CGRect
    let title = "grab test"
    init(_ f: CGRect) { frame = f }
    func move(_ p: CGPoint) { frame.origin = p }
    func resize(_ s: CGSize) { frame.size = s }
    func raise() {}
    func hold(_ on: Bool) {}
}
func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

func runTest() -> Never {
    var failures = 0
    func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { failures += 1 } }
    let all = screens()
    print("screens: " + all.map { "\($0.name) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | "))
    let home = all[0].visible
    let start = CGRect(x: home.minX + 300, y: home.minY + 200, width: 500, height: 320)
    var win: Win, engine: Engine, window: NSWindow?, ax: AXWin?
    if headless {
        let fake = FakeWin(start)
        win = fake
        engine = Engine(find: { $1(fake.frame.contains($0) ? fake : nil) }, hover: { fake.frame.contains($0) ? fake.frame : nil })
        print("headless: a window in memory; the window list, AppKit and Accessibility are NOT exercised")
    } else {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "grab test"; w.isReleasedWhenClosed = false
        w.setFrame(flip(start), display: true)
        w.orderFrontRegardless()
        window = w
        overlay()
        wait(0.5)
        if let found = windowList(at: flip(w.frame).mid) {
            var done = false
            axQueue.async { ax = axWindow(pid: found.pid, frame: found.frame); done = true }
            while !done { wait(0.02) }
            check(true, "window list finds the test window under the point")
        } else { check(false, "window list finds the test window under the point") }
        print("accessibility trusted: \(AXIsProcessTrusted()); AX handle on own window: \(ax != nil)")
        let target: Win = ax ?? OwnWin(w)
        win = target
        print("moving through: \(ax != nil ? "Accessibility" : "NSWindow (Accessibility NOT exercised)")")
        engine = Engine(find: { $1(windowList(at: $0) != nil ? target : nil) }, hover: { windowList(at: $0)?.frame })
    }
    var now = 100.0, hand = SIMD2<Float>(0.9, 0.5), costs: [Double] = [], splayed = false, saves: [Calibration] = []
    engine.saved = { saves.append($0) }
    func frames(_ n: Int, ratio: Float?, step: SIMD2<Float> = .zero, lost: Bool = false) {
        for _ in 0..<n {
            now += 1.0 / 30; hand += step
            let start = CACurrentMediaTime()
            engine.feed(lost ? nil : Hand(at: hand, ratio: ratio, splayed: splayed), now)
            costs.append(CACurrentMediaTime() - start)
            wait(1.0 / 30)
        }
    }
    func settle() { frames(20, ratio: 1); wait(0.3) }
    func actual() -> CGRect { window.map { flip($0.frame) } ?? win.frame }
    func rest(at p: CGPoint) { engine.mouse = { p }; engine.display = screen(at: p, all); hand = engine.relative ? [0.9, 0.5] : engine.unplace(p, all); now += 1; engine.rest(); engine.cursor = p; engine.shown = p; frames(8, ratio: 1) }

    // absolute (default): equal hand steps are equal pointer steps at any speed
    rest(at: all[2].frame.mid)
    let a0 = engine.cursor; frames(20, ratio: 1, step: [0.005, 0]); frames(10, ratio: 1); let slowly = engine.cursor.x - a0.x
    let a1 = engine.cursor; frames(2, ratio: 1, step: [0.05, 0]); frames(10, ratio: 1); let quickly = engine.cursor.x - a1.x
    check(abs(slowly - quickly) < 40 && slowly > 300, String(format: "same hand travel, same pointer travel (slow %.0f, fast %.0f pt)", slowly, quickly))
    // every new or returning hand starts at the mouse pointer, wherever the hand is
    let pointer = CGPoint(x: all[1].frame.minX + 400, y: all[1].frame.minY + 300)
    engine.mouse = { pointer }
    frames(15, ratio: 1, lost: true); hand = [1.3, 0.3]; frames(1, ratio: 1)
    check(gap(engine.cursor, pointer) < 1 && engine.display == 1, "a returning hand starts at the mouse pointer, on its screen")
    frames(10, ratio: 1, step: [0.005, 0]); frames(10, ratio: 1)
    let went = engine.cursor.x - pointer.x, expected = 0.05 * all[1].frame.width / CGFloat(2 * engine.cal.halfX)
    check(abs(went - expected) < 25 && abs(engine.cursor.y - pointer.y) < 5, String(format: "and moves from there with the hand (%.0f pt, 1:1 gain %.0f)", went, expected))
    let middle = all[2].frame.mid; engine.mouse = { middle }
    // zero: aiming with an ordinary open hand held still never recalibrates, a spread palm does
    hand = [1.1, 0.6]; now += 1; engine.rest(); frames(60, ratio: 1)
    check(saves.isEmpty, "an ordinary open hand held still changes nothing")
    splayed = true; frames(25, ratio: 1.4)
    check(look.ring != nil, "progress ring shows while a spread palm is held")
    frames(30, ratio: 1.4)
    check(saves.count == 1 && gap(engine.place(hand, all), middle) < 5, "spread palm held 1.5 s sets the zero, once")
    splayed = false
    hand = [0.7, 0.4]; now += 1; engine.rest(); engine.ask(.zero, now); frames(55, ratio: 1)
    check(saves.count == 2 && abs(engine.cal.center[0] - 0.7) < 0.02, "bin/grab zero takes an ordinary open hand")
    engine.ask(.firstCorner, now); hand = [0.5, 0.7]; frames(55, ratio: 1); hand = [1.3, 0.35]; frames(55, ratio: 1)
    let u = all[engine.display].frame
    check(saves.count == 3 && gap(engine.place([0.5, 0.7], all), u.origin) < 30 && engine.place([1.3, 0.35], all).x > u.maxX - 30, "two corners set the reach on the current screen")
    let data = try! JSONEncoder().encode(saves[2]), back = try! JSONDecoder().decode(Calibration.self, from: data)
    check(back.halfX == saves[2].halfX && back.halfY == saves[2].halfY, "calibration survives saving")
    engine.cal = Calibration()
    engine.relative = true
    rest(at: actual().mid)
    let parked = engine.cursor
    hand = [1.4, 0.3]; now += 1; frames(4, ratio: 1)
    check(gap(engine.cursor, parked) < 1, "relative mode: a hand that comes back elsewhere does not move the pointer")
    let t0 = engine.cursor; frames(15, ratio: 1, step: [0.004, 0]); let rs = engine.cursor.x - t0.x
    let t1 = engine.cursor; frames(2, ratio: 1, step: [0.06, 0]); let rf = engine.cursor.x - t1.x
    check(rf / 0.12 > 2.5 * rs / 0.06, "relative mode: speed-dependent gain")
    engine.relative = false
    // one screen at a time
    rest(at: all[0].frame.mid)
    hand = [0.9 + 0.55, 0.5]; frames(30, ratio: 1)
    check(engine.display == 0 && engine.cursor.x > all[0].frame.maxX - 3, "reaching the edge stays on this screen")
    hand.x += 0.2; frames(4, ratio: 1)
    check(engine.display == 0, "a brief poke past the edge is resisted")
    frames(30, ratio: 1)
    check(engine.display == 1 && gap(engine.cursor, all[1].frame.mid) < 5 && look.active == 1, "pushing on past the right edge enters the next screen at its middle")
    let landed = engine.cursor
    for _ in 0..<20 { hand.x -= (hand.x - engine.cal.center[0]) * 0.3; frames(1, ratio: 1) }
    frames(10, ratio: 1); hand.x = engine.cal.center[0]; frames(15, ratio: 1)
    check(gap(engine.cursor, landed) < 40 && engine.display == 1, "the pointer waits while the hand comes back to the middle")

    rest(at: actual().mid)
    let aimed = engine.cursor
    for r: Float in [0.8, 0.55, 0.3, 0.3, 0.3] { frames(1, ratio: r, step: [0.001, 0.001]) }
    check(engine.held != nil && gap(engine.cursor, aimed) < 50, String(format: "pointer does not jump while pinching (%.0f pt)", gap(engine.cursor, aimed)))
    frames(3, ratio: 1); settle()
    rest(at: actual().mid)
    check(engine.held == nil && look.hover != nil, "open hand highlights without picking up")
    frames(1, ratio: 0.3); check(engine.held == nil, "one closed frame is ignored")
    frames(3, ratio: 0.3); check(engine.held != nil, "pinch picks the window up")
    var before = actual()
    frames(20, ratio: 0.55, step: [0.006, 0])
    wait(0.3)
    check(engine.held != nil, "half-open fingers keep holding (hysteresis)")
    check(actual().minX - before.minX > 60 && actual().minX - before.minX < 900, String(format: "window follows the hand (moved %.0f pt)", actual().minX - before.minX))
    frames(5, ratio: 0.3, lost: true)
    check(engine.held != nil, "170 ms without a hand keeps holding (grace)")
    frames(3, ratio: nil)
    check(engine.held != nil, "unclear fingertips keep the pinch")
    frames(15, ratio: 0.3)
    before = actual()
    frames(4, ratio: 0.9); wait(0.3)
    check(engine.event == "placed" && engine.held == nil && gap(actual().origin, before.origin) < 30, "slow release places it")

    rest(at: actual().mid); frames(4, ratio: 0.3)
    frames(20, ratio: 0.3, lost: true); wait(0.3)
    check(engine.held == nil && engine.event == "placed", "hand lost for longer than the grace drops it in place")

    let still = actual()
    rest(at: CGPoint(x: home.maxX - 20, y: home.maxY - 20)); frames(4, ratio: 0.3)
    check(engine.held == nil && actual() == still, "pinch over empty space moves nothing")
    settle()

    // snap zones: carry the window, then put the pointer in the zone and linger
    for s in all.indices {
        let f = all[s].frame, v = all[s].visible
        var zones: [(String, CGPoint, CGRect)] = [
            ("left half", CGPoint(x: f.minX + 5, y: f.midY), CGRect(x: v.minX, y: v.minY, width: v.width / 2, height: v.height)),
            ("top-right quarter", CGPoint(x: f.maxX - 5, y: f.minY + 5), CGRect(x: v.midX, y: v.minY, width: v.width / 2, height: v.height / 2)),
            ("fill", CGPoint(x: f.midX, y: v.minY + 5), v)]
        if f.width / f.height > 2 { zones.append(("middle third", CGPoint(x: f.midX, y: f.maxY - 5), CGRect(x: v.minX + v.width / 3, y: v.minY, width: v.width / 3, height: v.height))) }
        for (name, p, want) in zones {
            win.resize(CGSize(width: 500, height: 320)); win.move(CGPoint(x: v.midX - 250, y: v.midY - 160)); wait(0.2)
            rest(at: actual().mid); frames(4, ratio: 0.3)
            hand = engine.unplace(p, all); frames(20, ratio: 0.3)
            let previewed = look.snap.map { abs($0.width - want.width) < 2 && abs($0.minX - want.minX) < 2 } ?? false
            frames(4, ratio: 1); wait(0.3)
            let got = actual()
            check(previewed && engine.event == "snapped" && abs(got.minX - want.minX) < 3 && abs(got.width - want.width) < 3, "\(all[s].name) \(name)\(previewed ? "" : " (no preview)") got \(got)")
        }
    }

    // throws, in camera units: x right, y up
    let throwsToTry: [(String, SIMD2<Float>)] = [("up", [0, 0.09]), ("right", [0.09, 0]), ("left", [-0.09, 0]), ("down", [0, -0.09]), ("up-right", [0.065, 0.065])]
    func put(_ s: Int) {
        let v = all[s].visible
        win.move(CGPoint(x: v.midX - 250, y: v.midY - 160)); wait(0.2); win.resize(CGSize(width: 500, height: 320)); wait(0.2)
    }
    for s in all.indices {
        for (name, step) in throwsToTry {
            put(s)
            let want = target(from: s, CGVector(dx: CGFloat(step.x), dy: CGFloat(-step.y)), all)
            // start on the far side of the window so the throw begins inside it and inside the hand box
            rest(at: actual().mid); frames(4, ratio: 0.3)
            guard engine.held != nil else { check(false, "\(all[s].name) \(name): not picked"); continue }
            frames(4, ratio: 0.3, step: step); frames(3, ratio: 0.9, step: step)
            wait(0.6); settle()
            let landed = screen(at: actual().mid, all)
            if let t = want {
                check(engine.event == "threw \(t)" && landed == t && all[t].frame.contains(actual()), "\(all[s].name) thrown \(name) -> \(all[t].name)")
            } else {
                check(engine.event == "placed", "\(all[s].name) thrown \(name): no screen that way, placed")
            }
        }
    }
    check(window?.isVisible ?? true, "test window still exists")

    // one chosen hand
    var sel = Selector(), t = 0.0
    func hand2(_ x: Float, _ side: String?, open: Bool = true, size: Float = 0.1) -> Seen { Seen(at: [x, 0.5], ratio: 1, open: open, side: side, size: size) }
    func pick(_ n: Int, _ hands: [Seen], want: String? = "right") -> Seen? {
        var out: Seen?
        for _ in 0..<n { t += 1.0 / 30; out = sel.pick(hands, want: want, t).hand }
        return out
    }
    check(pick(40, [hand2(0.5, "left", size: 0.3)]) == nil, "the other hand never engages")
    check(pick(40, [hand2(0.9, "right", open: false)]) == nil, "a hand gripping something never engages")
    check(pick(40, [hand2(0.04, "right")]) == nil, "a hand at the edge of the picture never engages")
    check(pick(8, [hand2(0.9, "right")]) == nil, "a quarter second of open palm is not enough")
    check(pick(12, [hand2(0.9, "right")]) != nil, "open palm held engages")
    let both = [hand2(0.92, "right", open: false), hand2(1.4, "left", size: 0.3)]
    check(pick(5, both)?.side == "right", "stays on its hand, open or not, past a larger other hand")
    check(pick(5, [hand2(1.5, "right")]) == nil, "a same-side hand far away does not take over")
    check(pick(2, [hand2(0.93, "left")])?.at.x == 0.93, "a misread side right where the hand was still counts")
    check(pick(40, [hand2(1.4, "left")]) == nil && sel.lock == nil, "gone for a second releases the hand")
    check(pick(20, [hand2(1.4, "left")], want: "left") != nil, "the left hand can be chosen")
    engine.cal = Calibration(); engine.held = nil; engine.rest(); engine.selector = Selector()
    now += 100; engine.ask(.zero, now)
    for _ in 0..<80 { now += 1.0 / 30; engine.see([hand2(0.8, "left")], now) }
    check(engine.cal.hand == "left" && engine.request == nil, "the hand that sets the zero becomes the control hand")

    // the helper hand, through the same path the camera uses
    engine.cal = Calibration(); engine.relative = false; engine.undo = []
    var at = SIMD2<Float>(0.9, 0.5)
    func primary(_ ratio: Float) -> Seen { Seen(at: at, ratio: ratio, open: ratio > 0.65, side: "right") }
    func aid(_ x: Float, _ ratio: Float, open: Bool = false, fist: Bool = false) -> Seen { Seen(at: [x, 0.5], ratio: ratio, open: open, side: "left", fist: fist) }
    func run(_ n: Int, _ hands: () -> [Seen]) { for _ in 0..<n { now += 1.0 / 30; engine.see(hands(), now); wait(1.0 / 30) } }
    func fresh() {
        engine.held = nil; engine.pinched = false; engine.selector = Selector(); engine.helper = Selector(); engine.pose = .other; engine.rest(); engine.dropHelper(); look = Look()
        now += 5
        let v = all[0].visible
        win.resize(CGSize(width: 500, height: 320)); win.move(CGPoint(x: v.midX - 250, y: v.midY - 160)); wait(0.1)
        let start = actual().mid; engine.mouse = { start }; engine.display = 0; at = engine.unplace(start, all); run(20) { [primary(1)] }
    }
    func grabIt() { run(4) { [primary(0.3)] } }

    fresh(); run(30) { [primary(1), aid(0.3, 0.8)] }
    check(engine.helper.lock == nil, "a gripping other hand (phone) never becomes the helper")
    run(30) { [primary(1), Seen(at: [0.3, 0.5], ratio: 1, open: true, side: "right")] }
    check(engine.helper.lock == nil, "a second hand of the same side never becomes the helper")
    engine.selector = Selector(); run(20) { [aid(0.3, 1, open: true)] }
    check(engine.helper.lock == nil && engine.selector.lock == nil, "the helper needs the primary hand")

    fresh(); grabIt(); run(18) { [primary(0.3), aid(0.4, 1, open: true)] }
    check(engine.helper.lock != nil && look.aux != nil && look.auxLabel.contains("왼손") && look.label == "오른손", "open palm engages the helper, shown apart from the pointer")
    var size = actual().size
    run(4) { [primary(0.3), aid(0.4, 0.3)] }
    var apart: Float = 0.4
    run(8) { apart -= 0.02; return [primary(0.3), aid(apart, 0.3)] }
    wait(0.2)
    check(actual().width > size.width * 1.2 && actual().height > size.height * 1.2, "pinches moving apart enlarge the held window (\(Int(size.width)) -> \(Int(actual().width)))")
    size = actual().size
    run(10) { apart += 0.03; return [primary(0.3), aid(apart, 0.3)] }
    wait(0.2)
    check(actual().width < size.width * 0.8, "moving together shrinks it")
    run(45) { [primary(0.3), aid(apart, 1, open: true)] }
    check(engine.held != nil, "opening the helper after resizing does not cancel")
    run(5) { [primary(1), aid(apart, 1, open: true)] }; wait(0.3)
    check(engine.held == nil && engine.event == "placed", "release after resize places it")

    fresh(); run(20) { [primary(1), aid(0.3, 1, open: true)] }
    var prior = actual(); grabIt(); run(45) { [primary(0.3), aid(0.3, 1, open: true)] }
    check(engine.held != nil, "a palm already resting open does not cancel")
    run(5) { [primary(0.3), aid(0.3, 0.8)] }
    at.x += 0.05; run(10) { [primary(0.3), aid(0.3, 0.8)] }
    run(40) { [primary(0.3), aid(0.3, 1, open: true)] }; wait(0.2)
    check(engine.held == nil && engine.event == "cancelled" && gap(actual().origin, prior.origin) < 3, "open palm held puts the window back")
    run(10) { [primary(0.3), aid(0.3, 1, open: true)] }
    check(engine.held == nil, "the still-pinched primary does not grab again")

    fresh(); grabIt(); run(20) { [primary(0.3), aid(0.3, 1, open: true)] }
    var c = engine.cursor; at.x += 0.05; run(12) { [primary(0.3), aid(0.3, 0.8)] }
    let normal = engine.cursor.x - c.x
    run(5) { [primary(0.3), aid(0.3, 0.3, fist: true)] }
    c = engine.cursor; at.x += 0.05; run(12) { [primary(0.3), aid(0.3, 0.3, fist: true)] }
    let slow = engine.cursor.x - c.x
    check(abs(slow / normal - 0.3) < 0.08 && look.auxLabel.contains("정밀"), String(format: "fist: fine mode at %.2f of normal", slow / normal))
    c = engine.cursor; run(12) { [primary(0.3), aid(0.3, 0.8)] }
    check(gap(engine.cursor, c) < 5, "leaving fine mode does not jump")

    fresh(); prior = actual(); grabIt(); at.x += 0.06; run(20) { [primary(0.3)] }; run(5) { [primary(1)] }; wait(0.3)
    let moved = actual()
    run(30) { [primary(1), aid(0.3, 1, open: true)] }
    check(gap(moved.origin, prior.origin) > 50 && gap(actual().origin, moved.origin) < 3, "a resting helper undoes nothing")
    var x: Float = 0.3
    run(5) { x += 0.09; return [primary(1), aid(x, 1, open: true)] }; wait(0.3)
    check(engine.event == "undone" && gap(actual().origin, prior.origin) < 3, "a quick swipe with empty hands undoes the last move")

    // nothing gets stuck
    fresh(); grabIt()
    engine.watchdog(engine.frameAt + 0.5); check(engine.held != nil, "a short gap in frames keeps holding")
    engine.watchdog(engine.frameAt + 2); check(engine.held == nil && engine.event == "placed", "frames that stop set the window down")
    fresh(); grabIt(); engine.letGo()
    check(engine.held == nil, "quitting while holding sets the window down")
    engine.ask(.zero, now); engine.expire(now + 31)
    check(engine.request == nil, "a calibration request expires with no hand in view")
    engine.undo = [(win, CGRect(x: 90000, y: 90000, width: 500, height: 320))]
    engine.takeBack(now); wait(0.2)
    check(all.contains { $0.frame.intersects(actual()) }, "undo never leaves a window off every screen")

    var late: ((Win?) -> Void)?
    let slowEngine = Engine(find: { late = $1 }, hover: { _ in nil })
    slowEngine.pinched = true; slowEngine.grab(); slowEngine.pinched = false; late?(win)
    check(slowEngine.held == nil, "a window found after the fingers opened is not picked up")

    costs.sort()
    print(String(format: "engine + overlay per hand frame: median %.2f ms, p95 %.2f ms", costs[costs.count / 2] * 1000, costs[costs.count * 95 / 100] * 1000))
    axQueue.sync {}
    if !moveCost.isEmpty { moveCost.sort(); print(String(format: "AX position set: median %.2f ms, p95 %.2f ms (%d moves)", moveCost[moveCost.count / 2] * 1000, moveCost[moveCost.count * 95 / 100] * 1000, moveCost.count)) }
    // Vision on an empty 720p picture: the floor of the recognition cost, not a figure for a real hand
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
    let request = VNDetectHumanHandPoseRequest(); request.maximumHandCount = 2
    var vision: [Double] = []
    for _ in 0..<31 { let start = CACurrentMediaTime(); try? VNImageRequestHandler(cvPixelBuffer: buffer!).perform([request]); vision.append(CACurrentMediaTime() - start) }
    vision = vision.dropFirst().sorted()
    print(String(format: "Vision on an empty 720p frame: median %.1f ms", vision[15] * 1000))
    print(failures == 0 ? "all checks passed" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}

// MARK: run
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if testing { runTest() }

try? FileManager.default.createDirectory(atPath: HOME, withIntermediateDirectories: true)
let lock = open(HOME + "/lock", O_CREAT | O_RDWR, 0o600)
if lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }
try? "\(getpid())".write(toFile: HOME + "/pid", atomically: true, encoding: .utf8)

let camera = Camera()
let lookup = DispatchQueue(label: "lookup", qos: .userInitiated)
let engine = Engine(find: { p, answer in
    guard let hit = windowList(at: p) else { return answer(nil) }
    lookup.async { let w = axWindow(pid: hit.pid, frame: hit.frame); DispatchQueue.main.async { answer(w) } }
}, hover: { windowList(at: $0)?.frame })
let settings = HOME + "/calibration.json"
func loadSettings() {
    engine.cal = FileManager.default.contents(atPath: settings).flatMap { try? JSONDecoder().decode(Calibration.self, from: $0) } ?? Calibration()
    engine.relative = engine.cal.relative ?? false
    engine.selector = Selector()
}
engine.saved = { if let data = try? JSONEncoder().encode($0) { try? data.write(to: URL(fileURLWithPath: settings), options: .atomic) } }
engine.tell = { say($0) }
loadSettings()
func quit() -> Never { camera.stop(); engine.letGo(); axQueue.sync {}; say("stopped"); exit(0) }
func on(_ n: Int32, _ run: @escaping () -> Void) -> DispatchSourceSignal {
    signal(n, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: n, queue: .main); s.setEventHandler(handler: run); s.resume(); return s
}
let clock = { CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock())) }
let signals = [on(SIGTERM) { quit() }, on(SIGINT) { quit() }, on(SIGHUP) { loadSettings() },
               on(SIGUSR1) { engine.ask(.zero, clock()) }, on(SIGUSR2) { engine.ask(.firstCorner, clock()) }]

overlay()
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in overlay() }
func note(_ s: String) { look.note = s; repaint(); say(s) }
var keys: Any?
func begin() {
    keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { if $0.keyCode == 53 { quit() } }
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in engine.expire(clock()); engine.watchdog(CACurrentMediaTime()) }
    AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async {
        guard ok else { note("카메라 권한이 필요합니다: 시스템 설정 > 개인정보 보호 > 카메라 > Jarvis Grab (끄기: bin/grab stop)"); return }
        camera.onHands = { hands, t in
            engine.see(hands, t)
            let at = [engine.selector.lock?.at, engine.helper.lock?.at].compactMap { $0 }
            camera.queue.async { camera.followed = at }
        }
        if let trouble = camera.start() { note(trouble); return }
        note("조작할 손을 펴서 잠깐 보여준 뒤, 창 위에서 엄지와 검지를 집으세요 · Esc 종료")
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { look.note = ""; repaint() }
    } }
}
if AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) { begin() }
else {
    // the camera stays off until windows can actually be moved
    note("손쉬운 사용 권한이 필요합니다: 시스템 설정 > 개인정보 보호 > 손쉬운 사용 > Jarvis Grab (끄기: bin/grab stop)")
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in if AXIsProcessTrusted() { t.invalidate(); begin() } }
}
app.run()
