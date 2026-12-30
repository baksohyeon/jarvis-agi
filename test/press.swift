func pump(_ seconds: Double) {
    let end = Date() + seconds
    while Date() < end {
        if let event = app.nextEvent(matching: .any, until: min(end, Date() + 0.02), inMode: .default, dequeue: true) { app.sendEvent(event) }
    }
}
var number = 100
func press(_ x: Double, _ y: Double, on panel: NSWindow = window) {
    number += 1
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        app.postEvent(NSEvent.mouseEvent(with: kind, location: .init(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: panel.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0)!, atStart: false)
        pump(0.12)
    }
    pump(0.35)
}
var failed = 0
func check(_ fine: Bool, _ what: String) { print(fine ? "ok   " : "FAIL ", what); failed += fine ? 0 : 1 }
func key(_ name: Int) -> (Double, Double) { (Double(state.barRect.minX) + 34 + Double(name) * 76, HEIGHT - Double(state.barRect.midY)) }

headless = true
app.setActivationPolicy(.prohibited)
app.finishLaunching()
let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
window.setFrameOrigin(.init(x: -30000, y: -30000))
window.ignoresMouseEvents = false
state.mode = "standby"
window.orderFrontRegardless()
pump(0.6)
let (x, y) = key(0)
press(x, y)
check(writing.isVisible, "the input button opens the box")
writing.field.stringValue = "내일 회의"
press(x, y)
check(!writing.isVisible && !state.typing, "the same button closes it")
press(x, y)
check(writing.isVisible, "and opens it again")
check(writing.field.stringValue == "내일 회의", "with the words still there")
check((writing.field.currentEditor() as? NSTextView)?.selectedRange() == NSRange(location: 5, length: 0), "and the cursor after them, nothing selected")
writing.resignKey()
check(!writing.isVisible && writing.field.stringValue == "내일 회의", "a click elsewhere closes it and keeps the words")
press(x, y)
check(writing.isVisible, "one press opens it after that")
(writing.field.currentEditor() as? NSTextView)?.setMarkedText("를", selectedRange: .init(location: 1, length: 0), replacementRange: .init(location: 5, length: 0))
press(x, y)
press(x, y)
check(writing.field.stringValue == "내일 회의를", "a syllable still being typed is kept: " + writing.field.stringValue)
writing.field.stringValue = ""
let board = NSPasteboard(name: .init("jarvis-test-\(getpid())"))
writing.pasteboard = board
writing.folder = NSTemporaryDirectory() + "jarvis-pasted-\(getpid())"
let dot = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
board.clearContents(); board.setString("글", forType: .string); board.setData(dot.tiffRepresentation!, forType: .tiff)
check(!writing.attach() && writing.picture == nil, "a clipboard with words pastes as words")
board.clearContents(); board.setData(dot.tiffRepresentation!, forType: .tiff)
check(writing.attach() && writing.thumb.image != nil && !writing.thumb.isHidden, "a picture on the clipboard is attached and shown")
check(writing.field.frame.maxX <= writing.thumb.frame.minX, "and does not lie over the words")
let kept = writing.keep(writing.picture!)
let mode = kept.flatMap { try? FileManager.default.attributesOfItem(atPath: $0)[.posixPermissions] as? Int }
check(mode == 0o600, "it is kept in a file only the owner can read")
check(kept.flatMap { NSImage(contentsOfFile: $0) } != nil, "which opens as a picture")
_ = writing.control(writing.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.deleteBackward(_:)))
check(writing.picture == nil && writing.thumb.isHidden, "deleting in an empty box takes it off")
try? FileManager.default.removeItem(atPath: writing.folder)
board.releaseGlobally()
writing.away()
let now = NSWorkspace.shared.frontmostApplication
check(now?.processIdentifier != getpid() && !app.isActive, "this program never comes to the front (\(now?.processIdentifier == front ? "same app in front" : "you moved to \(now?.localizedName ?? "?")"))")
check(!writing.isKeyWindow && !window.isKeyWindow, "and never takes the keyboard")
exit(failed == 0 ? 0 : 1)
