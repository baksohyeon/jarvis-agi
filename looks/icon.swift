import AppKit

struct Arc { let radius: Double, squash: Double, tilt: Double, from: Double, span: Double, width: Double, light: Double, level: Int }

let arcs = [
    Arc(radius: 330, squash: 1.0, tilt: 0, from: 62, span: 62, width: 13, light: 1.0, level: 0),
    Arc(radius: 330, squash: 1.0, tilt: 0, from: 128, span: 205, width: 5, light: 0.42, level: 1),
    Arc(radius: 330, squash: 1.0, tilt: 0, from: -22, span: 74, width: 5, light: 0.5, level: 1),
    Arc(radius: 262, squash: 0.86, tilt: 58, from: 28, span: 118, width: 17, light: 1.0, level: 0),
    Arc(radius: 262, squash: 0.86, tilt: 58, from: 156, span: 60, width: 6, light: 0.45, level: 2),
    Arc(radius: 236, squash: 0.62, tilt: 52, from: -70, span: 128, width: 9, light: 0.75, level: 1),
    Arc(radius: 236, squash: 0.62, tilt: 52, from: 186, span: 74, width: 13, light: 0.85, level: 0),
    Arc(radius: 214, squash: 0.36, tilt: 24, from: 0, span: 360, width: 5, light: 0.55, level: 2),
    Arc(radius: 128, squash: 1.0, tilt: 0, from: 150, span: 130, width: 7, light: 0.7, level: 2),
    Arc(radius: 128, squash: 1.0, tilt: 0, from: -40, span: 80, width: 5, light: 0.45, level: 2),
]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func shade(_ stops: [(Double, CGColor)]) -> CGGradient { CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })! }

func small(_ size: Int) -> Data {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: Double(size) / 16, y: Double(size) / 16)
    let tile = CGPath(roundedRect: .init(x: 0, y: 0, width: 16, height: 16), cornerWidth: 3.7, cornerHeight: 3.7, transform: nil)
    c.addPath(tile); c.clip()
    c.drawLinearGradient(shade([(0, color(0.08, 0.34, 0.48, 1)), (1, color(0.01, 0.07, 0.13, 1))]), start: .init(x: 8, y: 16), end: .init(x: 8, y: 0), options: [])
    c.setLineCap(.round)
    func orbit(_ from: Double, _ to: Double) {
        let turn = 32 * Double.pi / 180
        let points = stride(from: from, through: to, by: 6).map { d -> CGPoint in
            let x = 6.5 * cos(d * .pi / 180), y = 2.5 * sin(d * .pi / 180)
            return .init(x: 8 + x * cos(turn) - y * sin(turn), y: 8 + x * sin(turn) + y * cos(turn))
        }
        c.addLines(between: points); c.setLineWidth(1.2); c.setStrokeColor(color(0.6, 0.94, 1, 1)); c.strokePath()
    }
    orbit(0, 180)
    c.drawRadialGradient(shade([(0, color(0.2, 0.8, 1, 0.75)), (1, color(0.1, 0.6, 0.9, 0))]), startCenter: .init(x: 8, y: 8), startRadius: 2.4, endCenter: .init(x: 8, y: 8), endRadius: 6.2, options: [])
    c.drawRadialGradient(shade([(0, color(1, 1, 1, 1)), (0.6, color(0.86, 0.99, 1, 1)), (0.9, color(0.42, 0.88, 1, 1)), (1, color(0.3, 0.8, 1, 0))]), startCenter: .init(x: 7.6, y: 8.6), startRadius: 0, endCenter: .init(x: 8, y: 8), endRadius: 3.7, options: [])
    orbit(180, 360)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

func draw(_ size: Int) -> Data {
    if size <= 40 { return small(size) }
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let level = size <= 40 ? 0 : size <= 72 ? 1 : 2, bold = size <= 20 ? 3.4 : size <= 40 ? 2.5 : size <= 72 ? 1.7 : size <= 140 ? 1.25 : 1.0, zoom = level == 0 ? 1.12 : 1.0
    c.scaleBy(x: Double(size) / 1024, y: Double(size) / 1024)
    let tile = CGPath(roundedRect: .init(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: .init(width: 0, height: -10 * Double(size) / 1024), blur: 26 * Double(size) / 1024, color: color(0, 0, 0, 0.4))
    c.addPath(tile); c.setFillColor(color(0.02, 0.06, 0.1, 1)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(tile); c.clip()
    c.drawLinearGradient(shade([(0, color(0.075, 0.235, 0.34, 1)), (0.55, color(0.02, 0.085, 0.14, 1)), (1, color(0.008, 0.03, 0.055, 1))]), start: .init(x: 512, y: 924), end: .init(x: 512, y: 100), options: [])
    c.setBlendMode(.plusLighter)
    c.drawRadialGradient(shade([(0, color(0.1, 0.55, 0.75, 0.5)), (0.45, color(0.03, 0.26, 0.4, 0.22)), (1, color(0, 0, 0, 0))]), startCenter: .init(x: 512, y: 512), startRadius: 0, endCenter: .init(x: 512, y: 512), endRadius: 430, options: [])
    for a in arcs where a.level <= level {
        let steps = max(24, Int(a.span / 2)), turn = a.tilt * .pi / 180
        func point(_ i: Int) -> CGPoint {
            let t = (a.from + a.span * Double(i) / Double(steps)) * .pi / 180, x = cos(t) * a.radius * zoom, y = sin(t) * a.radius * a.squash * zoom
            return .init(x: 512 + x * cos(turn) - y * sin(turn), y: 512 + x * sin(turn) + y * cos(turn))
        }
        let points = (0...steps).map(point), fine = level == 2 ? 0.72 : 1.0, whole = a.span >= 360
        func edge(_ i: Int, _ side: Double) -> CGPoint {
            let p = points[max(0, i - 1)], q = points[min(steps, i + 1)], l = max(0.001, hypot(q.x - p.x, q.y - p.y))
            let t = Double(i) / Double(steps), taper = whole || level == 0 ? 1 : 0.12 + 0.88 * pow(sin(.pi * min(1, t * 0.92 + 0.04)), 0.6), w = a.width * bold * fine * taper / 2 * side
            return .init(x: points[i].x - (q.y - p.y) / l * w, y: points[i].y + (q.x - p.x) / l * w)
        }
        let body = CGMutablePath()
        body.addLines(between: (0...steps).map { edge($0, 1) } + (0...steps).reversed().map { edge($0, -1) })
        body.closeSubpath()
        for (blur, strength) in [(46.0, 0.55), (16.0, 0.8)] {
            c.saveGState()
            c.setShadow(offset: .zero, blur: blur * Double(size) / 1024, color: color(0.15, 0.72, 1, a.light * strength))
            c.addPath(body); c.setFillColor(color(0.72, 0.95, 1, a.light * 0.5)); c.fillPath()
            c.restoreGState()
        }
    }
    if level == 2 {
        for i in 0..<220 {
            let r = 30 + 105 * pow(Double((i * 7919) % 1000) / 1000, 1.7), t = Double(i) * 2.39996, s = 2.2 + Double((i * 31) % 10) * 0.32
            c.setFillColor(color(0.6, 0.93, 1, 0.85 - r / 180)); c.fillEllipse(in: .init(x: 512 + cos(t) * r - s, y: 512 + sin(t) * r - s, width: 2 * s, height: 2 * s))
        }
    }
    let core = level == 0 ? 150.0 : level == 1 ? 125.0 : 112.0
    c.drawRadialGradient(shade([(0, color(1, 1, 1, 1)), (0.24, color(0.82, 0.98, 1, 0.95)), (0.5, color(0.2, 0.78, 1, 0.42)), (1, color(0, 0.3, 0.5, 0))]), startCenter: .init(x: 512, y: 512), startRadius: 0, endCenter: .init(x: 512, y: 512), endRadius: core, options: [])
    c.setBlendMode(.normal)
    c.addPath(tile); c.setLineWidth(size <= 72 ? 22 : 7); c.replacePathWithStrokedPath(); c.clip()
    c.drawLinearGradient(shade([(0, color(0.75, 0.95, 1, 0.6)), (0.4, color(0.5, 0.85, 1, 0.14)), (1, color(0.4, 0.8, 1, 0.1))]), start: .init(x: 512, y: 924), end: .init(x: 512, y: 100), options: [])
    c.restoreGState()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for n in [16, 32, 128, 256, 512] {
    try draw(n).write(to: folder.appendingPathComponent("icon_\(n)x\(n).png"))
    try draw(n * 2).write(to: folder.appendingPathComponent("icon_\(n)x\(n)@2x.png"))
}
