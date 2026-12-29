import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func shade(_ stops: [(Double, CGColor)]) -> CGGradient { CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })! }
let sphere = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))!.cgImage!.cropping(to: .init(x: 42, y: 42, width: 940, height: 940))!

func draw(_ size: Int) -> Data {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    let scale = Double(size) / 1024, small = size <= 40, middle = size <= 72
    c.scaleBy(x: scale, y: scale)
    let edge = small ? 0.0 : 100.0, side = 1024 - 2 * edge, r = small ? 416.0 : middle ? 346.0 : 326.0
    let tile = CGPath(roundedRect: .init(x: edge, y: edge, width: side, height: side), cornerWidth: side * 0.226, cornerHeight: side * 0.226, transform: nil)
    let ball = CGRect(x: 512 - r, y: 512 - r, width: 2 * r, height: 2 * r)
    if !small {
        c.saveGState()
        c.setShadow(offset: .init(width: 0, height: -10 * scale), blur: 26 * scale, color: color(0, 0, 0, 0.4))
        c.addPath(tile); c.setFillColor(color(0.05, 0.2, 0.3, 1)); c.fillPath()
        c.restoreGState()
    }
    c.addPath(tile); c.clip()
    c.drawLinearGradient(shade([(0, color(0.16, 0.45, 0.6, 1)), (0.5, color(0.05, 0.2, 0.31, 1)), (1, color(0.015, 0.07, 0.125, 1))]), start: .init(x: 512, y: 1024 - edge), end: .init(x: 512, y: edge), options: [])
    c.drawRadialGradient(shade([(0, color(0.25, 0.85, 1, small ? 0.4 : 0.6)), (1, color(0.1, 0.6, 0.85, 0))]), startCenter: .init(x: 512, y: 512), startRadius: r * 0.94, endCenter: .init(x: 512, y: 512), endRadius: r * 1.34, options: [])
    c.saveGState()
    c.addEllipse(in: ball); c.clip()
    c.draw(sphere, in: ball)
    c.setBlendMode(.plusLighter)
    for _ in 0..<(middle ? 1 : 0) { c.draw(sphere, in: ball) }
    c.drawRadialGradient(shade([(0, color(0, 0, 0, 0)), (0.72, color(0.02, 0.2, 0.3, 0.15)), (1, color(0.35, 0.88, 1, small ? 0.45 : 0.55))]), startCenter: .init(x: 512, y: 512), startRadius: r * 0.5, endCenter: .init(x: 512, y: 512), endRadius: r, options: [])
    c.drawRadialGradient(shade([(0, color(1, 1, 1, 1)), (0.35, color(0.75, 0.97, 1, 0.85)), (1, color(0.1, 0.6, 0.9, 0))]), startCenter: .init(x: 512, y: 512), startRadius: 0, endCenter: .init(x: 512, y: 512), endRadius: r * (small ? 0.52 : middle ? 0.44 : 0.32), options: [])
    let shine = CGPoint(x: 512 - r * 0.28, y: 512 + r * 0.62)
    if !small { c.drawRadialGradient(shade([(0, color(0.8, 0.97, 1, 0.22)), (1, color(0.8, 0.97, 1, 0))]), startCenter: shine, startRadius: 0, endCenter: shine, endRadius: r * 0.62, options: []) }
    c.restoreGState()
    c.addEllipse(in: ball.insetBy(dx: 2, dy: 2)); c.setLineWidth(small ? 34 : middle ? 14 : 4); c.setStrokeColor(color(0.62, 0.95, 1, 0.8)); c.strokePath()
    if !small {
        c.addPath(tile); c.setLineWidth(8); c.replacePathWithStrokedPath(); c.clip()
        c.drawLinearGradient(shade([(0, color(0.85, 0.98, 1, 0.65)), (0.4, color(0.5, 0.85, 1, 0.15)), (1, color(0.4, 0.8, 1, 0.1))]), start: .init(x: 512, y: 1024 - edge), end: .init(x: 512, y: edge), options: [])
    }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[2])
for n in [16, 32, 128, 256, 512] {
    try draw(n).write(to: folder.appendingPathComponent("icon_\(n)x\(n).png"))
    try draw(n * 2).write(to: folder.appendingPathComponent("icon_\(n)x\(n)@2x.png"))
}
