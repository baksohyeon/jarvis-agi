
let scene = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))) as? [String: Any] ?? [:]
let target = URL(fileURLWithPath: CommandLine.arguments[2])
let front = NSWorkspace.shared.frontmostApplication?.processIdentifier

func stop(_ why: String) -> Never {
    FileHandle.standardError.write("offscreen: \(why)\n".data(using: .utf8)!)
    exit(1)
}

state.mode = Mode(rawValue: scene["mode"] as? String ?? "standby")!
state.level = Float(scene["level"] as? Double ?? 0)
state.text = scene["text"] as? String ?? ""
state.ko = scene["ko"] as? String ?? ""
state.card = scene["card"] as? String ?? ""
state.approve = scene["approve"] as? String ?? ""
state.over = scene["hover"] as? String ?? ""
state.bright = scene["bright"] as? Bool ?? false
state.barUp = scene["barUp"] as? Bool ?? false
state.barHidden = scene["barHidden"] as? Bool ?? false
state.tight = scene["tight"] as? Bool ?? false
state.muted = scene["muted"] as? Bool ?? false
state.micMuted = scene["micMuted"] as? Bool ?? false
state.ptt = scene["ptt"] as? Bool ?? false
state.hover = scene["orbHover"] as? Bool ?? false

var clock = Date()
for _ in 0..<60 { clock += 0.1; renderer.step(clock) }

let side = Int(ORB) * 2
let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
kind.usage = .renderTarget
kind.storageMode = .shared
guard let texture = metal.device!.makeTexture(descriptor: kind), let commands = renderer.queue.makeCommandBuffer() else { stop("no texture") }
let pass = MTLRenderPassDescriptor()
pass.colorAttachments[0].texture = texture
pass.colorAttachments[0].loadAction = .clear
pass.colorAttachments[0].storeAction = .store
pass.colorAttachments[0].clearColor = metal.clearColor
renderer.paint(pass, commands, .init(width: ORB, height: ORB), 2, clock)
commands.commit()
commands.waitUntilCompleted()
var pixels = [UInt8](repeating: 0, count: side * side * 4)
texture.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let order = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
guard let provider = CGDataProvider(data: Data(pixels) as CFData),
      let orb = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space, bitmapInfo: order, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { stop("no orb image") }

let shown = NSHostingView(rootView: Words())
shown.frame = root.bounds
shown.appearance = NSAppearance(named: state.bright ? .aqua : .darkAqua)
window.contentView = shown
for _ in 0..<10 {
    shown.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
}
guard let panels = shown.bitmapImageRepForCachingDisplay(in: shown.bounds) else { stop("no bitmap") }
shown.cacheDisplay(in: shown.bounds, to: panels)

guard let canvas = CGContext(data: nil, width: Int(WIDTH) * 2, height: Int(HEIGHT) * 2, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { stop("no canvas") }
let grey = scene["background"] as? Double ?? (state.bright ? 0.85 : 0.12)
canvas.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
canvas.draw(orb, in: CGRect(x: (WIDTH - ORB), y: (HEIGHT - ORB), width: ORB * 2, height: ORB * 2))
canvas.draw(panels.cgImage!, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
guard let png = NSBitmapImageRep(cgImage: canvas.makeImage()!).representation(using: .png, properties: [:]) else { stop("no png") }
do { try png.write(to: target) } catch { stop("\(error)") }

let onScreen = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }.count
let written = SHA256.hash(data: panels.representation(using: .png, properties: [:])!).map { String(format: "%02x", $0) }.joined()
let report: [String: Any] = ["panels": written, "windowsOnScreen": onScreen, "visible": window.isVisible || writing.isVisible, "active": NSApp.isActive,
                             "frontUnchanged": front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                             "bar": [state.barRect.minX, state.barRect.minY, state.barRect.width, state.barRect.height]]
print(String(data: try! JSONSerialization.data(withJSONObject: report), encoding: .utf8)!)
exit(0)
