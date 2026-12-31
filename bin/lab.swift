import AppKit
import AVFoundation
import SceneKit
import SwiftUI
import Vision

let HOME = ProcessInfo.processInfo.environment["JARVIS_LAB_HOME"] ?? NSHomeDirectory() + "/.local/share/jarvis-tts/lab", INBOX = HOME + "/in"
let guardFD: Int32 = { try? FileManager.default.createDirectory(atPath: INBOX, withIntermediateDirectories: true); let fd = open(INBOX, O_EVTONLY); if fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) != 0 { exit(0) }; return fd }()
let ice = NSColor(red: 0.42, green: 0.86, blue: 1, alpha: 1), warm = NSColor(red: 1, green: 0.86, blue: 0.6, alpha: 1)
typealias Json = [String: Any]
func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
func numbers(_ v: Any?) -> [Double] { (v as? [Any])?.compactMap(number) ?? number(v).map { [$0] } ?? [] }
func vector(_ v: Any?) -> SCNVector3 { let n = numbers(v) + [0, 0, 0]; return SCNVector3(n[0], n[1], n[2]) }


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
    "open": tone(0.9) { t in sin(2 * .pi * (180 + 520 * t) * t) * 0.4 + sin(2 * .pi * (362 + 1040 * t) * t) * 0.2 },
    "tick": tone(0.09) { t in sin(2 * .pi * 2100 * t) * 0.35 },
    "pick": tone(0.22) { t in sin(2 * .pi * (t < 0.07 ? 1250 : 1880) * t) * 0.35 },
    "whoosh": tone(0.5) { t in hiss += (Double.random(in: -1...1) - hiss) * (0.05 + 0.3 * sin(.pi * t / 0.5)); return hiss * 1.1 },
]
func play(_ name: String) { if !testing, let s = sounds[name] ?? nil { s.stop(); s.volume = 0.35; s.play() } }


let contour = """
#pragma arguments
float glow;
float scan;
float3 tint;
#pragma body
float facing = abs(dot(normalize(_surface.normal), normalize(_surface.view)));
float rim = pow(1.0 - facing, 3.0);
float3 world = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
float lines = 0.86 + 0.14 * sin(world.y * 170.0 - scn_frame.time * 3.0);
float sweep = exp(-pow((world.y - scan) * 9.0, 2.0));
_output.color = float4(tint * (0.06 + rim * 0.95 + sweep * 0.9) * lines * glow, 1.0);
"""
func skin(_ tint: NSColor) -> SCNMaterial {
    let m = SCNMaterial(), c = tint.usingColorSpace(.deviceRGB)!
    m.lightingModel = .constant
    m.isDoubleSided = true
    m.blendMode = .add
    m.writesToDepthBuffer = false
    m.shaderModifiers = [.fragment: contour]
    m.setValue(1.0 as Float, forKey: "glow")
    m.setValue(-9.0 as Float, forKey: "scan")
    m.setValue(SCNVector3(c.redComponent, c.greenComponent, c.blueComponent), forKey: "tint")
    return m
}
func light(_ tint: NSColor, _ strength: Double) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = .constant
    m.blendMode = .add
    m.writesToDepthBuffer = false
    m.diffuse.contents = tint.blended(withFraction: 1 - strength, of: .black)
    return m
}
func strokes(_ points: [SCNVector3], _ pairs: [Int32], _ tint: NSColor, _ strength: Double) -> SCNGeometry {
    let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points)], elements: [SCNGeometryElement(indices: pairs, primitiveType: .line)])
    g.materials = [light(tint, strength)]
    return g
}
func dust(_ points: [SCNVector3], _ tint: NSColor, _ size: Double, _ strength: Double) -> SCNGeometry {
    let e = SCNGeometryElement(indices: (0..<Int32(points.count)).map { $0 }, primitiveType: .point)
    e.pointSize = size; e.minimumPointScreenSpaceRadius = 0.7; e.maximumPointScreenSpaceRadius = 1.8
    let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points)], elements: [e])
    g.materials = [light(tint, strength)]
    return g
}
func vertices(of g: SCNGeometry) -> [SCNVector3] {
    guard let s = g.sources(for: .vertex).first else { return [] }
    var seen = Set<SIMD3<Int32>>(), out: [SCNVector3] = []
    s.data.withUnsafeBytes { raw in
        for i in 0..<s.vectorCount {
            let at = s.dataOffset + i * s.dataStride
            let p = SIMD3(raw.loadUnaligned(fromByteOffset: at, as: Float.self), raw.loadUnaligned(fromByteOffset: at + 4, as: Float.self), raw.loadUnaligned(fromByteOffset: at + 8, as: Float.self))
            if p.x.isFinite && p.y.isFinite && p.z.isFinite && abs(p).max() < 1e5 && seen.insert(SIMD3<Int32>(p * 1000)).inserted { out.append(SCNVector3(p)) }
        }
    }
    guard let f = out.first else { return [] }
    var lo = f, hi = f
    for p in out { lo = SCNVector3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)); hi = SCNVector3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)) }
    let (a, b) = g.boundingBox
    func fit(_ v: CGFloat, _ l: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat) -> CGFloat { h - l < 1e-6 ? x : x + (v - l) / (h - l) * (y - x) }
    return out.map { SCNVector3(fit($0.x, lo.x, hi.x, a.x, b.x), fit($0.y, lo.y, hi.y, a.y, b.y), fit($0.z, lo.z, hi.z, a.z, b.z)) }
}

func geometry(_ part: Json) -> SCNGeometry? {
    let n = numbers(part["size"])
    func s(_ i: Int, _ d: Double) -> CGFloat { CGFloat(i < n.count && n[i] > 0 ? n[i] : d) }
    switch part["shape"] as? String ?? "box" {
    case "sphere": let g = SCNSphere(radius: s(0, 0.5)); g.segmentCount = 28; return g
    case "cylinder": let g = SCNCylinder(radius: s(0, 0.5), height: s(1, 1)); g.radialSegmentCount = 36; g.heightSegmentCount = 2; return g
    case "cone": let g = SCNCone(topRadius: n.first.map { CGFloat(max(0, $0)) } ?? 0, bottomRadius: s(1, 0.5), height: s(2, 1)); g.radialSegmentCount = 36; g.heightSegmentCount = 3; return g
    case "torus": let g = SCNTorus(ringRadius: s(0, 0.5), pipeRadius: s(1, 0.08)); g.ringSegmentCount = 48; g.pipeSegmentCount = 10; return g
    case "tube": let g = SCNTube(innerRadius: s(0, 0.4), outerRadius: s(1, 0.5), height: s(2, 1)); g.radialSegmentCount = 40; return g
    case "capsule": let g = SCNCapsule(capRadius: s(0, 0.2), height: s(1, 1)); g.radialSegmentCount = 24; return g
    case "path":
        let p = (part["points"] as? [Any])?.map(vector) ?? []
        guard p.count > 1 else { return nil }
        return strokes(p, (0..<Int32(p.count - 1)).flatMap { [$0, $0 + 1] }, ice, 0.9)
    case "swarm", "field": return heliosGeometry(part)
    default: let g = SCNBox(width: s(0, 1), height: s(1, 1), length: s(2, 1), chamferRadius: 0); g.widthSegmentCount = 2; g.heightSegmentCount = 2; g.lengthSegmentCount = 2; return g
    }
}
func drawn(_ g: SCNGeometry, _ tint: NSColor) -> SCNNode {
    let node = SCNNode()
    if g.elements.first?.primitiveType == .line { node.geometry = g; return node }
    g.materials = [skin(tint)]
    node.geometry = g
    var points = vertices(of: g)
    let most = g is SCNSphere ? 160 : g is SCNTorus ? 120 : 5000
    if points.count > most { points = stride(from: 0, to: points.count, by: points.count / most + 1).map { points[$0] } }
    if !points.isEmpty { node.addChildNode(SCNNode(geometry: dust(points, tint.blended(withFraction: 0.45, of: .white)!, 0.010, 0.7))) }
    if let b = g as? SCNBox {
        let x = b.width / 2, y = b.height / 2, z = b.length / 2
        let c = [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1), (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)].map { SCNVector3(x * CGFloat($0.0), y * CGFloat($0.1), z * CGFloat($0.2)) }
        node.addChildNode(SCNNode(geometry: strokes(c, [0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6, 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7], tint, 0.75)))
    } else if g is SCNCylinder || g is SCNCone || g is SCNTube {
        let box = g.boundingBox, n: Int32 = 48
        var radii: [(CGFloat, CGFloat)] = []
        if let c = g as? SCNCylinder { radii = [(c.radius, box.min.y), (c.radius, box.max.y)] }
        if let c = g as? SCNCone { radii = [(c.bottomRadius, box.min.y), (c.topRadius, box.max.y)] }
        if let c = g as? SCNTube { radii = [c.innerRadius, c.outerRadius].flatMap { [($0, box.min.y), ($0, box.max.y)] } }
        for (r, y) in radii where r > 0.001 {
            let ring = (0..<n).map { SCNVector3(r * cos(CGFloat($0) / CGFloat(n) * 2 * .pi), y, r * sin(CGFloat($0) / CGFloat(n) * 2 * .pi)) }
            node.addChildNode(SCNNode(geometry: strokes(ring, (0..<n).flatMap { [$0, ($0 + 1) % n] }, tint, 0.75)))
        }
    }
    return node
}


func expo() -> Json {
    var parts: [Json] = [["name": "Unisphere", "shape": "sphere", "size": [0.42], "at": [0, 0.62, 0], "spin": 0.5],
                         ["name": "Orbit", "shape": "torus", "size": [0.6, 0.006], "at": [0, 0.62, 0], "turn": [24, 0, 12], "spin": 0.8],
                         ["name": "Orbit", "shape": "torus", "size": [0.6, 0.006], "at": [0, 0.62, 0], "turn": [-40, 0, 30], "spin": -0.6],
                         ["name": "Pedestal", "shape": "cone", "size": [0.05, 0.3, 0.2], "at": [0, 0.1, 0]],
                         ["name": "Ground", "shape": "cylinder", "size": [2.1, 0.02], "at": [0, -0.02, 0]]]
    for i in 0..<14 {
        let a = Double(i) / 14 * 2 * .pi, r = i % 2 == 0 ? 1.15 : 1.65, kinds = ["cylinder", "box", "cone", "tube"], k = kinds[i % 4], h = 0.16 + 0.05 * Double(i % 5)
        let size = k == "box" ? [0.3, h, 0.24] : k == "cone" ? [0.04, 0.17, h * 1.6] : k == "tube" ? [0.1, 0.16, h] : [0.15, h]
        parts.append(["name": "Pavilion \(i + 1)", "shape": k, "size": size, "at": [cos(a) * r, h / 2, sin(a) * r], "turn": [0, -a * 57.3, 0]])
        parts.append(["name": "Pathways", "shape": "path", "points": [[cos(a) * 0.36, 0, sin(a) * 0.36], [cos(a) * r, 0, sin(a) * r]]])
    }
    for i in 0..<40 { let a = Double(i) * 2.399, r = 0.7 + 1.3 * Double(i) / 40; parts.append(["name": "Trees", "shape": "cone", "size": [0, 0.035, 0.11], "at": [cos(a) * r, 0.055, sin(a) * r]]) }
    return ["title": "Stark Expo 1974", "parts": parts]
}
func atom() -> Json {
    var parts: [Json] = []
    for i in 0..<34 { let y = 1 - 2 * (Double(i) + 0.5) / 34, a = Double(i) * 2.39996, r = sqrt(1 - y * y); parts.append(["name": i % 2 == 0 ? "Protons" : "Neutrons", "shape": "sphere", "size": [0.12], "at": [cos(a) * r * 0.28, y * 0.28, sin(a) * r * 0.28], "color": i % 2 == 0 ? "warm" : "ice"]) }
    for i in 0..<5 {
        let turn: [Double] = [Double(i) * 37, 0, Double(i) * 61 + 15], R = 0.75 + Double(i) * 0.2
        parts.append(["name": "Shell \(i + 1)", "shape": "torus", "size": [R, 0.005], "turn": turn, "spin": i % 2 == 0 ? 1.0 : -0.8])
        parts.append(["name": "Electrons", "shape": "sphere", "size": [0.04], "orbit": R, "turn": turn, "spin": i % 2 == 0 ? 1.6 : -1.3, "copies": 2 + i])
    }
    return ["title": "New element", "parts": parts]
}
func reactor() -> Json {
    ["title": "Arc reactor", "parts": [
        ["name": "Housing", "shape": "tube", "size": [0.95, 1.05, 0.3], "turn": [90, 0, 0]], ["name": "Coils", "shape": "box", "size": [0.26, 0.2, 0.34], "orbit": 0.74, "copies": 10, "turn": [90, 0, 0]],
        ["name": "Inner ring", "shape": "torus", "size": [0.5, 0.03], "turn": [90, 0, 0], "spin": 0.6], ["name": "Conduits", "shape": "cylinder", "size": [0.02, 0.36], "orbit": 0.42, "copies": 15, "turn": [90, 0, 0], "spin": 0.4],
        ["name": "Palladium core", "shape": "cylinder", "size": [0.24, 0.2], "turn": [90, 0, 0], "color": "warm"], ["name": "Lens", "shape": "sphere", "size": [0.16], "at": [0, 0, 0.12]], ["name": "Back plate", "shape": "cylinder", "size": [0.9, 0.03], "at": [0, 0, -0.18], "turn": [90, 0, 0]]] as [Json]]
}


final class Part {
    let name: String, node: SCNNode, home: SCNVector3, out: SCNVector3, spinner: SCNNode, spin: Double
    var glow: Float = 0, want: Float = 1
    var sentAt: Float = .nan, sentGlow: Float = .nan, sentScan: Float = .nan, sentFlat: Float = .nan, sentHidden = true, neverPlaced = true
    init(_ name: String, _ node: SCNNode, _ spinner: SCNNode, _ spin: Double, _ out: SCNVector3) { self.name = name; self.node = node; self.spinner = spinner; self.spin = spin; home = node.position; self.out = out; node.isHidden = true }
    lazy var skins: [SCNMaterial] = { var all: [SCNMaterial] = []; node.enumerateHierarchy { n, _ in all += n.geometry?.materials ?? [] }; return all }()
    lazy var shaded: [SCNMaterial] = skins.filter { $0.shaderModifiers != nil }
    lazy var flat: [SCNMaterial] = skins.filter { $0.shaderModifiers == nil }
}
final class Model {
    let title: String, key: String, root = SCNNode(), body = SCNNode()
    var parts: [Part] = [], turn = simd_quatf(angle: 0.35, axis: [1, 0, 0]), spin = SIMD2<Float>(0.25, 0), at = SIMD3<Float>(0, 0, 0), speed = SIMD3<Float>(0, 0, 0)
    var size: Float = 1, wantSize: Float = 1, apart: Float = 1.6, wantApart: Float = 0, born = Date(), leaving = false
    var apartSent: Float = .nan
    var real: Real?, drift: Float = 0, goal: SIMD3<Float>?

    init(_ spec: Json, _ key: String) throws {
        title = spec["title"] as? String ?? (spec["real"] as? Bool == true ? (spec["file"] as? String).flatMap { Real(URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)).view["title"] as? String } : nil) ?? "Model"; self.key = key
        var made: [(String, SCNNode, SCNNode, Double)] = []
        if let file = spec["file"] as? String, spec["real"] as? Bool == true {
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath), look = Real(url)
            made = look.parts(try SCNScene(url: url, options: [.convertToYUp: true]))
            real = look
        } else if let file = spec["file"] as? String {
            let scene = try SCNScene(url: URL(fileURLWithPath: (file as NSString).expandingTildeInPath), options: [.convertToYUp: true])
            scene.rootNode.enumerateHierarchy { n, _ in
                guard let g = n.geometry?.copy() as? SCNGeometry else { return }
                let node = drawn(g, ice)
                node.transform = n.worldTransform
                made.append((n.name ?? g.name ?? "Part \(made.count + 1)", node, node, 0))
            }
        }
        for p in (spec["parts"] as? [Json] ?? []).prefix(400) {
            guard let g = geometry(p) else { continue }
            let tint = (p["color"] as? String).map { $0 == "warm" || $0 == "gold" ? warm : $0 == "white" ? .white : ice } ?? ice
            let holder = SCNNode(), spinner = SCNNode(), turn = vector(p["turn"]), k = CGFloat.pi / 180
            holder.position = vector(p["at"])
            holder.eulerAngles = SCNVector3(turn.x * k, turn.y * k, turn.z * k)
            holder.addChildNode(spinner)
            let n = max(1, min(120, Int(number(p["copies"]) ?? 1))), r = number(p["orbit"]) ?? 0
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2 * .pi, one = drawn(i == 0 ? g : g.copy() as! SCNGeometry, tint)
                one.position = SCNVector3(cos(a) * r, 0, sin(a) * r)
                one.eulerAngles = SCNVector3(0, -a, 0)
                spinner.addChildNode(one)
            }
            made.append((p["name"] as? String ?? "Part \(made.count + 1)", holder, spinner, number(p["spin"]) ?? 0))
        }
        guard !made.isEmpty else { throw NSError(domain: "nothing to draw", code: 1) }
        made.forEach { body.addChildNode($0.1) }
        let (lo, hi) = body.boundingBox, c = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
        let longest = number(real?.view["extent"]).map { CGFloat($0) } ?? max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z, 0.001), fit = 3.3 / longest
        body.scale = SCNVector3(fit, fit, fit)
        body.position = SCNVector3(-c.x * fit, -c.y * fit, -c.z * fit)
        if real != nil { body.position = SCNVector3Zero }
        root.addChildNode(body)
        for (name, node, spinner, spin) in made {
            let b = node.boundingBox, mid = node.convertPosition(SCNVector3((b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2, (b.min.z + b.max.z) / 2), to: body)
            var d = SIMD3<Float>(Float(mid.x - c.x), Float(mid.y - c.y), Float(mid.z - c.z))
            if simd_length(d) < Float(longest) * 0.02 { d = [0, Float(longest) * 0.02 * Float(parts.count + 1), 0] }
            parts.append(Part(name, node, spinner, spin, (real?.apart[name]).map(vector) ?? SCNVector3(d)))
        }
        if let real { real.lights().forEach(body.addChildNode); frame(real) }
        heliosFX(self, spec)
    }
    func frame(_ r: Real) { turn = r.turn; size = r.size; wantSize = r.size; at = r.at; spin = .zero; drift = 0 }
    func find(_ words: String) -> [Part] {
        let w = words.lowercased()
        let exact = parts.filter { $0.name.lowercased() == w }
        return exact.isEmpty ? parts.filter { $0.name.lowercased().contains(w) || w.contains($0.name.lowercased()) } : exact
    }
    func reset() {
        leaving = false; speed = .zero; spin = SIMD2<Float>(0.25, 0); at = .zero; turn = simd_quatf(angle: 0.35, axis: [1, 0, 0])
        wantSize = 1; wantApart = 0; born = Date()
        if let real { frame(real) }
        for p in parts { p.want = 1; p.glow = 1; p.sentGlow = .nan; p.sentFlat = .nan; p.sentScan = .nan; p.neverPlaced = true }
    }
    func step(_ dt: Float, _ held: Bool) {
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&apart, wantApart, 3.2); ease(&size, wantSize, 9)
        if !held {
            at += speed * dt
            speed *= exp(-(leaving ? 0.2 : 4) * dt)
            if !leaving { at *= SIMD3(repeating: 1) }
            var idle: Float = 0.16
            if let real { drift += dt; idle = real.sway * 0.12 * cos(drift * 0.12) }
            spin.x += (idle - spin.x) * (1 - exp(-1.1 * dt)); spin.y *= exp(-2.2 * dt)
            turn = simd_quatf(angle: spin.x * dt, axis: [0, 1, 0]) * simd_quatf(angle: spin.y * dt, axis: [1, 0, 0]) * turn
        }
        if let g = goal { at += (g - at) * (1 - exp(-2.5 * dt)); if simd_distance(at, g) < 0.005 || held { goal = nil } }
        root.simdPosition = at; root.simdOrientation = turn.normalized; root.simdScale = SIMD3(repeating: size)
        let age = Float(Date().timeIntervalSince(born)), scan: Float = age < 2.6 ? -1.8 + age * 1.5 : -9
        let moved = apart != apartSent
        if moved { apartSent = apart }
        for p in parts {
            ease(&p.glow, leaving ? 0 : p.want, leaving ? 3.5 : 5)
            if moved || p.neverPlaced { p.neverPlaced = false; p.node.position = SCNVector3(p.home.x + p.out.x * CGFloat(apart), p.home.y + p.out.y * CGFloat(apart), p.home.z + p.out.z * CGFloat(apart)) }
            if p.spin != 0 { p.spinner.eulerAngles.y += CGFloat(p.spin) * CGFloat(dt) }
            let hide = p.glow < 0.01
            if hide != p.sentHidden { p.sentHidden = hide; p.node.isHidden = hide }
            if p.glow != p.sentGlow || scan != p.sentScan {
                p.sentGlow = p.glow; p.sentScan = scan
                for m in p.shaded { m.setValue(p.glow, forKey: "glow"); m.setValue(scan, forKey: "scan") }
            }
            if p.glow != p.sentFlat { p.sentFlat = p.glow; for m in p.flat { m.multiply.contents = NSColor(white: CGFloat(min(1, p.glow)), alpha: 1) } }
        }
    }
}


final class Info: ObservableObject {
    @Published var title = ""
    @Published var label = ""
    @Published var panels: [(id: Int, title: String, text: String)] = []
    @Published var hands = ""
    @Published var up = false
}
let info = Info()
var nextPanel = 0

final class Stage: SCNView, SCNSceneRendererDelegate {
    var discovery: Discovery?
    var viewSize: SIMD2<Float> { SIMD2(Float(bounds.width), Float(bounds.height)) }
    var model: Model?, old: [Model] = [], held = false, last = Date(), moved = false
    var tracks: [(Date, SIMD2<Float>)] = []
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var perPoint: Float { 2 * 5.2 * tan(Float(22.5) * .pi / 180) / Float(max(1, bounds.height)) }

    func discover() {
        if let d = discovery { d.reset(); play("open"); return }
        dismiss([2.5, 0.4, 0])
        let d = Discovery(); d.screen = viewSize; d.step(0)
        discovery = d; scene!.rootNode.addChildNode(d.root)
        floor.isHidden = false
        info.title = ""; info.label = ""
        play("open")
    }
    func endDiscovery() {
        guard let d = discovery else { return }
        d.silence(); d.root.removeFromParentNode(); discovery = nil
        found.on = false
    }
    func mouseCursor(_ e: NSEvent, down: Bool, pressed: Bool = false, released: Bool = false) {
        let p = convert(e.locationInWindow, from: nil), at = SIMD2(Float(p.x), Float(p.y))
        var v = SIMD2<Float>()
        if released { v = velocity } else if !pressed, let last = discovery?.cursors[2]?.at { track(at - last) }
        discovery?.screen = viewSize
        discovery?.apply([Cursor(id: 2, at: at, down: down, pressed: pressed, released: released, velocity: v)])
    }
    func show(_ m: Model) {
        endDiscovery()
        if let live = model, live.key == m.key, !live.leaving {
            live.reset()
            for p in live.parts where p.sentHidden { p.node.isHidden = false; p.sentHidden = false }
            info.title = live.title; info.label = ""
            play("open"); return
        }
        dismiss([2.5, 0.4, 0])
        model = m
        scene!.rootNode.addChildNode(m.root)
        film(m.real)
        info.title = m.title; info.label = ""
        play("open")
    }
    var filming = false, drawnFrames = 0, counted = Date(), rate = 0.0
    func film(_ real: Real?) {
        guard filming || real != nil else { return }
        filming = real != nil
        Real.stage(real, scene!, eye.camera!)
        delegate = filming ? self : nil
        floor.isHidden = filming; motes.isHidden = filming
    }
    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        drawnFrames += 1
        let span = Date().timeIntervalSince(counted)
        if span >= 1 { rate = Double(drawnFrames) / span; drawnFrames = 0; counted = Date() }
    }
    func dismiss(_ way: SIMD3<Float>) {
        guard let m = model else { return }
        m.leaving = true; m.speed = way; m.wantSize = m.size * 0.55
        old.append(m); model = nil
        info.title = ""; info.label = ""
        if m.real != nil { film(nil) }
        play("whoosh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { m.root.removeFromParentNode(); self.old.removeAll { $0 === m } }
    }
    /// Flies in until the named part fills the middle; "" goes back.
    func focus(_ name: String) -> Bool {
        guard let m = model else { return false }
        if name.isEmpty { if let r = m.real { m.wantSize = r.size; m.goal = r.at } else { m.wantSize = 1; m.goal = .zero }; return true }
        guard let p = m.find(name).first else { return false }
        let (lo, hi) = p.node.boundingBox
        var spot = p.node.presentation.convertPosition(SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2), to: m.root)
        // a ring is all around the sun: go to the side of it nearest the eye
        let flat = max(hi.x - lo.x, hi.z - lo.z)
        if abs(spot.x) + abs(spot.z) < 0.05 && flat > 8 { spot = m.body.convertPosition(SCNVector3(0, 0, flat * 0.45), to: m.root) }
        let size = min(5, (m.real?.size ?? 1) * 2)
        m.wantSize = size; m.goal = SIMD3(0, 0, 1.2) - m.turn.act(SIMD3(Float(spot.x), Float(spot.y), Float(spot.z)) * size)
        info.label = p.name
        return true
    }
    func highlight(_ name: String) -> Bool {
        guard let m = model else { return false }
        let found = name.isEmpty ? [] : m.find(name).filter { $0.want > 0 }
        for p in m.parts where p.want > 0 { p.want = found.isEmpty ? 1 : found.contains { $0 === p } ? 1.9 : 0.16 }
        info.label = found.first?.name ?? ""
        play("pick")
        return name.isEmpty || !found.isEmpty
    }
    func remove(_ name: String) -> Bool {
        let found = model?.find(name) ?? []
        found.forEach { $0.want = 0 }
        if !found.isEmpty { play("whoosh") }
        return !found.isEmpty
    }
    func part(at point: NSPoint) -> Part? {
        for hit in hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .categoryBitMask: 1]) {
            var n: SCNNode? = hit.node
            while let c = n { if let p = model?.parts.first(where: { $0.node === c && $0.want > 0.1 }) { return p }; n = c.parent }
        }
        return nil
    }
    func track(_ d: SIMD2<Float>) { tracks.append((Date(), d)); tracks.removeAll { Date().timeIntervalSince($0.0) > 0.12 } }
    var velocity: SIMD2<Float> { tracks.filter { Date().timeIntervalSince($0.0) < 0.12 }.reduce(SIMD2<Float>(0, 0)) { $0 + $1.1 } / 0.12 }

    override func mouseDown(with e: NSEvent) {
        window?.makeKey()
        if discovery != nil { tracks = []; mouseCursor(e, down: true, pressed: true); return }
        moved = false; tracks = []
        if e.clickCount == 2 { let p = part(at: convert(e.locationInWindow, from: nil)); _ = highlight(p?.name == info.label ? "" : p?.name ?? ""); return }
        held = model != nil
    }
    override func mouseMoved(with e: NSEvent) { if discovery != nil { mouseCursor(e, down: false) } }
    override func updateTrackingAreas() { super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways], owner: self)) }
    override func mouseDragged(with e: NSEvent) { if discovery != nil { mouseCursor(e, down: true); return }; drag(SIMD2(Float(e.deltaX), Float(e.deltaY)), move: e.modifierFlags.contains(.shift)) }
    override func rightMouseDown(with e: NSEvent) { if discovery != nil { return }; held = model != nil; tracks = [] }
    override func rightMouseDragged(with e: NSEvent) { drag(SIMD2(Float(e.deltaX), Float(e.deltaY)), move: true) }
    override func rightMouseUp(with e: NSEvent) { release(moving: true) }
    override func mouseUp(with e: NSEvent) { if discovery != nil { mouseCursor(e, down: false, released: true); return }; release(moving: e.modifierFlags.contains(.shift)) }
    func drag(_ d: SIMD2<Float>, move: Bool) {
        guard let m = model, held else { return }
        moved = true; track(d)
        if move { m.at += SIMD3(d.x, -d.y, 0) * perPoint }
        else { m.turn = simd_quatf(angle: d.x * 0.006, axis: [0, 1, 0]) * simd_quatf(angle: d.y * 0.006, axis: [1, 0, 0]) * m.turn }
    }
    func release(moving: Bool) {
        defer { held = false; tracks = [] }
        guard let m = model, held, moved else { return }
        let v = velocity
        if moving {
            let w = SIMD3(v.x, -v.y, 0) * perPoint
            if simd_length(w) > 4 && m.real == nil { dismiss(w) } else { m.speed = w }
        } else { m.spin = v * 0.006 }
    }
    override func scrollWheel(with e: NSEvent) { zoom(Float(exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.06)))) }
    override func magnify(with e: NSEvent) { zoom(Float(1 + e.magnification)) }
    func zoom(_ f: Float) { if let d = discovery { d.wantScale = max(0.55, min(2.2, d.wantScale * f)) }; if let m = model { m.wantSize = max(0.15, min(5, m.wantSize * f)) } }
    func size(_ s: Float) { if let m = model { m.wantSize = max(0.15, min(5, s)) } }
    override func keyDown(with e: NSEvent) {
        if let d = discovery, e.keyCode == 15 { d.reset(); return }
        if let d = discovery, e.keyCode == 6 { d.restoreLast(); return }
        if e.keyCode == 53 { closeLab() } else { super.keyDown(with: e) } }
    func tick() {
        let dt = Float(min(0.12, Date().timeIntervalSince(last)))
        last = Date()
        model?.step(dt, held || hands.holding); old.forEach { $0.step(dt, false) }
        discovery?.step(dt)
    }
}

var hot: [String: CGRect] = [:]
struct Panels: View {
    @ObservedObject var i = info
    let blue = Color(nsColor: ice)
    func rich(_ s: String) -> Text { Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)) }
    var body: some View {
        ZStack(alignment: .topLeading) {
            DiscoveryHUD()
            VStack(alignment: .leading, spacing: 6) {
                Text(i.title.uppercased()).font(.system(size: 30, weight: .thin)).tracking(7).foregroundStyle(blue)
                if !i.label.isEmpty { Text(i.label).font(.system(size: 20, weight: .light)).foregroundStyle(.white) }
                if !i.hands.isEmpty && !found.on { Text(i.hands).font(.system(size: 13)).foregroundStyle(blue.opacity(0.7)) }
            }.padding(56)
            HStack(alignment: .top) {
                Spacer()
                VStack(spacing: 16) {
                    ForEach(i.panels, id: \.id) { p in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(p.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(blue)
                            ForEach(Array(p.text.split(separator: "\n").prefix(18).enumerated()), id: \.offset) { _, l in rich(String(l)).font(.system(size: 14)).foregroundStyle(.white.opacity(0.92)) }
                        }
                        .frame(width: 400, alignment: .leading).padding(18).background(.black.opacity(0.45))
                        .overlay(alignment: .leading) { Rectangle().fill(blue).frame(width: 1.5) }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                        .contentShape(Rectangle()).onTapGesture { i.panels.removeAll { $0.id == p.id } }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hot["\(p.id)"] = $0 }
                    }
                }.padding(56)
            }
            if i.up { VStack { Spacer(); HStack { Button("닫기  esc") { closeLab() }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(blue.opacity(0.75)).padding(10).contentShape(Rectangle()).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hot["close"] = $0 }.padding(46); Spacer() } } }
        }.animation(.spring(duration: 0.5), value: i.panels.count).animation(.easeOut(duration: 0.25), value: i.label)
    }
}


final class Hands: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Core {
        struct Obs { var tip: SIMD2<Float>; var ratio: Float; var open: SIMD2<Float>? }
        struct Euro {
            var x: SIMD2<Float>?, dx = SIMD2<Float>(), t = 0.0
            var lo: Float = 1.5, beta: Float = 10.0, hi: Float = 1.5
            mutating func reset() { x = nil; dx = .zero; t = 0 }
            mutating func apply(_ v: SIMD2<Float>, _ now: Double) -> SIMD2<Float> {
                guard let p = x else { x = v; t = now; return v }
                let dt = Float(max(1e-3, min(0.25, now - t)))
                dx += ((v - p) / dt - dx) * (1 / (1 + 1 / (2 * .pi * hi * dt)))
                let a = 1 / (1 + 1 / (2 * .pi * (lo + beta * simd_length(dx)) * dt))
                x = p + (v - p) * a; t = now
                return x!
            }
        }
        struct Slot { var euro = Euro(); var at: SIMD2<Float>?; var engaged = false; var seen = 0.0 }
        var slots = [Slot(), Slot()], grace = 0.2, enter: Float = 0.45, leave: Float = 0.65
        mutating func reset() { slots = [Slot(), Slot()] }
        mutating func step(_ obs: [Obs], _ now: Double) -> [SIMD2<Float>] {
            var used = [Bool](repeating: false, count: slots.count)
            for o in obs {
                var pick = -1, best = Float.greatestFiniteMagnitude, free = -1
                for i in slots.indices where !used[i] {
                    guard let at = slots[i].at else { if free < 0 { free = i }; continue }
                    let d = simd_distance(at, o.tip)
                    if d < best { best = d; pick = i }
                }
                if best > 0.45, free >= 0 { pick = free }
                guard pick >= 0 else { continue }
                used[pick] = true
                let on = o.ratio < (slots[pick].engaged ? leave : enter)
                if on { slots[pick].at = slots[pick].euro.apply(o.tip, now); slots[pick].seen = now }
                else { slots[pick].euro.reset(); slots[pick].at = nil; slots[pick].seen = 0 }
                slots[pick].engaged = on
            }
            var out: [SIMD2<Float>] = []
            for i in slots.indices where slots[i].engaged {
                guard let at = slots[i].at else { continue }
                if now - slots[i].seen > grace { slots[i].engaged = false; slots[i].at = nil; slots[i].euro.reset() } else { out.append(at) }
            }
            return out.sorted { $0.x < $1.x }
        }
    }
    var session: AVCaptureSession?, holding = false
    var before: [SIMD2<Float>] = [], spread: Float = 0, palm: SIMD2<Float>?, palmAt = 0.0, lastThrow = -1e9
    var core = Core(), beforeAt = 0.0, asking = false, camera = ""
    var frames = 0, sighted = 0, took = 0.0, lag = 0.0, since = Date(), measured = ""
    let queue = DispatchQueue(label: "hands", qos: .userInteractive), ask = VNDetectHumanHandPoseRequest()

    func start() {
        if testing { return }
        guard session == nil, !asking else { return }
        asking = true
        info.hands = "카메라 권한을 기다리는 중"
        AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { guard self.asking else { return }; self.asking = false; ok ? self.run() : (info.hands = "카메라 권한이 꺼져 있습니다. 시스템 설정 > 개인정보 보호 > 카메라에서 Jarvis Lab을 켜 주세요") } }
    }
    func run() {
        guard session == nil else { return }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.continuityCamera, .external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices
        // The MacBook's own camera first: it faces the person, a phone or desk camera often does not.
        guard let camera = found.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? found.first(where: { $0.deviceType == .external }) ?? found.first, let input = try? AVCaptureDeviceInput(device: camera) else { info.hands = "쓸 수 있는 카메라가 없습니다"; return }
        let s = AVCaptureSession(), out = AVCaptureVideoDataOutput()
        s.sessionPreset = s.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .vga640x480
        guard s.canAddInput(input), s.canAddOutput(out) else { info.hands = "카메라를 열 수 없습니다"; return }
        s.addInput(input); s.addOutput(out)
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        ask.maximumHandCount = 2
        core.reset(); holding = false; before = []; spread = 0; palm = nil; beforeAt = 0; palmAt = 0
        queue.async {
            if let fastest = camera.activeFormat.videoSupportedFrameRateRanges.map(\.minFrameDuration).min() {
                let want = max(fastest, CMTime(value: 1, timescale: 60))
                if (camera.activeVideoMinFrameDuration != want || camera.activeVideoMaxFrameDuration != want), (try? camera.lockForConfiguration()) != nil {
                    camera.activeVideoMinFrameDuration = want
                    camera.activeVideoMaxFrameDuration = want
                    camera.unlockForConfiguration()
                }
            }
            s.startRunning()
        }
        session = s
        self.camera = camera.localizedName
        info.hands = "손 인식 중 (\(camera.localizedName))"
    }
    func stop() { let s = session; session = nil; asking = false; holding = false; core.reset(); before = []; spread = 0; palm = nil; beforeAt = 0; palmAt = 0; info.hands = ""; queue.async { s?.stopRunning() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let asked = CACurrentMediaTime()
        try? VNImageRequestHandler(cmSampleBuffer: buffer, orientation: .up).perform([ask])
        let answered = CACurrentMediaTime()
        var obs: [Core.Obs] = [], pointers: [PinchHand] = []
        let aspect = CMSampleBufferGetImageBuffer(buffer).map { Float(CVPixelBufferGetWidth($0)) / Float(CVPixelBufferGetHeight($0)) } ?? 16 / 9
        for hand in ask.results ?? [] {
            guard let p = try? hand.recognizedPoints(.all), let thumb = p[.thumbTip], let index = p[.indexTip], let wrist = p[.wrist], let knuckle = p[.middleMCP],
                  let middle = p[.middleTip] ?? p[.middleMCP], min(thumb.confidence, index.confidence) > 0.3, min(wrist.confidence, knuckle.confidence) > 0.2 else { continue }
            func at(_ q: VNRecognizedPoint) -> SIMD2<Float> { [Float(1 - q.location.x) * aspect, Float(q.location.y)] }
            var size = max(0.03, simd_distance(at(wrist), at(knuckle)))
            if let i = p[.indexMCP], let l = p[.littleMCP], min(i.confidence, l.confidence) > 0.2 { size = max(size, 1.4 * simd_distance(at(i), at(l))) }
            let gap = simd_distance(at(thumb), at(index))
            // the index knuckle stays put while the fingers close, so pinching does not nudge the cursor
            let still = p[.indexMCP].flatMap { $0.confidence > 0.2 ? at($0) : nil } ?? at(knuckle)
            pointers.append(PinchHand(at: [still.x / aspect, still.y], ratio: gap / size))
            obs.append(Core.Obs(tip: (at(thumb) + at(index)) / 2, ratio: gap / size, open: simd_distance(at(middle), at(wrist)) > size * 1.6 ? at(knuckle) : nil))
        }
        let stamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer)), now = stamp.isFinite && stamp > 0 ? stamp : Date().timeIntervalSince1970
        let pinches = core.step(obs, now), palm = obs.compactMap(\.open).first
        note(answered - asked, CACurrentMediaTime() - CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer)), !obs.isEmpty)
        DispatchQueue.main.async {
            guard self.session != nil else { return }
            if let d = stage.discovery { d.see(pointers, now, stage.viewSize) } else { self.act(pinches, palm, now) }
        }
    }
    /// Every two seconds: frames, share with a hand, Vision time and age of the frame, shown and logged.
    func note(_ vision: Double, _ age: Double, _ seen: Bool) {
        frames += 1; sighted += seen ? 1 : 0; took += vision; lag += age
        let span = Date().timeIntervalSince(since)
        guard span >= 2 else { return }
        let line = String(format: "%.0f fps, 손 보임 %d%%, 인식 %.0f ms, 지연 %.0f ms", Double(frames) / span, sighted * 100 / frames, took / Double(frames) * 1000, lag / Double(frames) * 1000)
        frames = 0; sighted = 0; took = 0; lag = 0; since = Date()
        DispatchQueue.main.async {
            guard self.session != nil else { return }
            self.measured = line
            info.hands = "손 인식 중 (\(self.camera)) · \(line)"
            let path = HOME + "/hands.log"
            if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
            if let log = FileHandle(forWritingAtPath: path) { _ = log.seekToEndOfFile(); log.write("\(Int(Date().timeIntervalSince1970)) \(self.camera): \(line)\n".data(using: .utf8)!); try? log.close() }
        }
    }
    func act(_ pinches: [SIMD2<Float>], _ open: SIMD2<Float>?, _ now: Double) {
        let dt = Float(max(1 / 120, min(0.2, beforeAt > 0 ? now - beforeAt : 1.0 / 30)))
        beforeAt = now
        guard session != nil, let m = stage.model else { holding = false; before = []; return }
        if pinches.count == 2 {
            let d = simd_distance(pinches[0], pinches[1])
            if before.count == 2 {
                stage.zoom(d / max(0.02, spread))
                let a = pinches[1] - pinches[0], b = before[1] - before[0]
                m.turn = simd_quatf(angle: atan2(a.y, a.x) - atan2(b.y, b.x), axis: [0, 0, 1]) * m.turn
            }
            spread = d
        } else if pinches.count == 1, before.count == 1 {
            let d = pinches[0] - before[0], v = d / dt
            m.turn = simd_quatf(angle: d.x * 3.4, axis: [0, 1, 0]) * simd_quatf(angle: -d.y * 3.4, axis: [1, 0, 0]) * m.turn
            m.spin = simd_clamp(v * 2, SIMD2<Float>(-6, -6), SIMD2<Float>(6, 6))
        }
        if pinches.count != before.count { play("tick"); info.hands = "손 인식 중 (\(camera)) · 핀치 \(pinches.count) · \(measured)" }
        holding = !pinches.isEmpty; before = pinches
        if let o = open, pinches.isEmpty {
            if let p = palm, now - palmAt > 0, now - palmAt < 0.2, abs(o.x - p.x) / Float(now - palmAt) > 2.6, now - lastThrow > 1.2 && m.real == nil { lastThrow = now; stage.dismiss([(o.x - p.x) / Float(now - palmAt) * 2, 0, 0]) }
            palm = o; palmAt = now
        } else { palm = nil }
    }
}
let hands = Hands()


final class Glass: NSPanel { override var canBecomeKey: Bool { true } }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
/// The external monitor under the pointer, else any external one, else the built-in display.
func stageScreen() -> NSScreen {
    let outside = NSScreen.screens.filter { CGDisplayIsBuiltin(($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0) == 0 }
    return outside.first { $0.frame.contains(NSEvent.mouseLocation) } ?? outside.first ?? NSScreen.screens[0]
}
let area = stageScreen().frame
let window = Glass(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false; window.hidesOnDeactivate = false; window.alphaValue = 0
let testing = ProcessInfo.processInfo.environment["JARVIS_LAB_TEST"] != nil
let headless = ProcessInfo.processInfo.environment["JARVIS_LAB_TEST"] == "headless"
func canonical(_ spec: Json) -> String {
    let keys = spec.keys.sorted()
    var out = ""
    for k in keys {
        out += k + "="
        let v = spec[k]!
        if let list = v as? [Any] {
            for one in list { out += canonical(one as? Json ?? ["v": one]) + "," }
        } else if let one = v as? Json { out += canonical(one) } else { out += String(describing: v) }
        out += ";"
    }
    return out
}
window.level = testing ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1) : .mainMenu
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
let root = NSVisualEffectView(frame: NSRect(origin: .zero, size: area.size))
root.material = .hudWindow; root.blendingMode = .behindWindow; root.state = .active; root.appearance = NSAppearance(named: .darkAqua)
let shade = NSView(frame: root.bounds)
shade.wantsLayer = true; shade.layer!.backgroundColor = NSColor(red: 0.0, green: 0.012, blue: 0.03, alpha: 0.8).cgColor
let stage = Stage(frame: root.bounds, options: nil)
stage.scene = SCNScene(); stage.backgroundColor = .clear; stage.antialiasingMode = .multisampling4X; stage.wantsLayer = true; stage.rendersContinuously = true; stage.preferredFramesPerSecond = 60
let eye = SCNNode()
eye.camera = SCNCamera(); eye.camera!.fieldOfView = 45; eye.camera!.zNear = 0.01; eye.camera!.zFar = 200; eye.position = SCNVector3(0, 0, 5.2)
stage.scene!.rootNode.addChildNode(eye)
let floor = SCNNode(), motes = SCNNode()
stage.scene!.rootNode.addChildNode(floor)
stage.scene!.rootNode.addChildNode(motes)
do {
    var p: [SCNVector3] = []
    for i in -24...24 { let x = CGFloat(i) * 0.5; p += [SCNVector3(x, -1.75, -12), SCNVector3(x, -1.75, 4), SCNVector3(-12, -1.75, x), SCNVector3(12, -1.75, x)] }
    floor.addChildNode(SCNNode(geometry: strokes(p, (0..<Int32(p.count)).map { $0 }, ice, 0.10)))
    motes.addChildNode(SCNNode(geometry: dust((0..<900).map { _ in SCNVector3(CGFloat.random(in: -9...9), .random(in: -2...4), .random(in: -9...2)) }, ice, 0.01, 0.35)))
}
final class Overlay: NSHostingView<Panels> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let at = CGPoint(x: p.x, y: bounds.height - p.y)
        let live = (info.up ? ["close"] : []) + info.panels.map { "\($0.id)" }
        return live.contains { hot[$0]?.contains(at) == true } ? super.hitTest(p) : nil
    }
}
let overlay = Overlay(rootView: Panels())
overlay.frame = root.bounds
root.addSubview(shade); root.addSubview(stage); root.addSubview(overlay)
window.contentView = root

var up = false
func settle() {
    floor.isHidden = stage.filming
    info.up = up
    pace()
}
var ticker: Timer?, frames = 0
var refresh = max(1, stageScreen().maximumFramesPerSecond)
func pace() {
    if headless { return }
    let want = up ? refresh : 0
    guard want != frames || ticker == nil else { return }
    frames = want
    ticker?.invalidate()
    ticker = Timer.scheduledTimer(withTimeInterval: want > 0 ? 1 / Double(want) : 3600, repeats: true) { _ in stage.tick() }
    stage.preferredFramesPerSecond = max(1, want)
    stage.rendersContinuously = want > 0
}
var closing = false
func place() {
    let screen = stageScreen()
    refresh = max(1, screen.maximumFramesPerSecond)
    window.setFrame(screen.frame, display: true)
    [shade, stage, overlay].forEach { $0.frame = root.bounds }
}
func openLab(move: Bool = false) {
    let away = move || !up
    closing = false; up = true; settle()
    if !window.isVisible || away && window.frame != stageScreen().frame { place() }
    if !window.isVisible && !headless { window.orderFrontRegardless() }
    if !testing { window.makeKey() }
    NSAnimationContext.runAnimationGroup { $0.duration = 0.35; window.animator().alphaValue = 1 }
}
func closeLab() {
    if headless { app.terminate(nil) }
    guard window.isVisible, !closing else { return }
    hands.stop(); stage.endDiscovery(); stage.dismiss([0, 0, -6]); info.panels = []
    closing = true
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; window.animator().alphaValue = 0 }) { if closing { app.terminate(nil) } }
}

let anything: (Any) -> Bool = { _ in true }, truth: (Any) -> Bool = { $0 is Bool }, word: (Any) -> Bool = { $0 is String }, amount: (Any) -> Bool = { number($0) != nil }, object: (Any) -> Bool = { $0 is Json }
let ORDERS: [String: (Any) -> Bool] = ["close": anything, "restore": anything, "dismiss": anything, "clear": anything, "show": anything, "hands": truth, "panel": object, "planet": object,
    "focus": word,
    "highlight": word, "photo": word, "see": object, "explode": amount, "scale": amount, "spin": amount, "remove": { $0 is String || $0 is [String] }]
func obey(_ o: Json) -> String {
    var trouble: [String] = []
    for (key, value) in o {
        guard let fits = ORDERS[key] else { return "unknown order \(key). Known: " + ORDERS.keys.sorted().joined(separator: ", ") }
        guard fits(value) else { return "wrong value for \(key)" }
    }
    if o["close"] != nil { closeLab(); return "closed" }
    if Set(o.keys).isSubset(of: ["photo"]) { photo(o); return "ok" }
    if let v = o["see"] as? Json { openLab(); return see(v, o) }
    openLab(move: o["show"] != nil)
    if let s = o["show"] {
        let named = (s as? String)?.lowercased()
        let spec: Json? = named == "expo" ? expo() : named == "atom" || named == "element" ? atom() : named == "reactor" ? reactor() : named == "helios" ? helios() : s as? Json
        do {
            if named == "discover" { stage.discover() }
            else if let spec {
                let key = named ?? ((spec["file"] as? String).map { (($0 as NSString).expandingTildeInPath) + "\u{1}" + String((try? FileManager.default.attributesOfItem(atPath: ($0 as NSString).expandingTildeInPath)[.modificationDate] as? Date ?? Date.distantPast)?.timeIntervalSince1970 ?? 0) + (spec["real"] as? Bool == true ? "\u{1}real" : "") } ?? canonical(spec))
                stage.show(try Model(spec, key))
            } else { trouble.append("no such model: \(s). Give {title, parts} or expo, atom, reactor") }
        } catch { trouble.append("could not show it: \(error.localizedDescription)") }
    }
    if let v = o["highlight"] as? String, !stage.highlight(v) { trouble.append("no part called \(v)") }
    if let v = o["remove"] { for n in (v as? [String]) ?? [v as? String ?? ""] where !stage.remove(n) { trouble.append("no part called \(n)") } }
    if o["restore"] != nil { stage.discovery?.reset(); stage.model?.parts.forEach { $0.want = 1 }; info.label = "" }
    if let v = number(o["explode"]) { stage.model?.wantApart = Float(max(0, min(3, v))); play("whoosh") }
    if let v = number(o["scale"]) { stage.size(Float(v)) }
    if let v = number(o["spin"]) { stage.model?.spin.x = Float(v) }
    if o["dismiss"] != nil { stage.endDiscovery(); stage.dismiss([5, 0.6, 0]) }
    if let p = o["panel"] as? Json {
        let title = p["title"] as? String ?? "", text = p["text"] as? String ?? ""
        if let at = info.panels.firstIndex(where: { $0.title == title && $0.text == text }) {
            let one = info.panels.remove(at: at); info.panels.append(one)
        } else { info.panels = Array((info.panels + [(id: nextPanel, title: title, text: text)]).suffix(4)); nextPanel += 1 }
        play("tick")
    }
    if o["clear"] != nil { info.panels = []; stage.endDiscovery(); stage.dismiss([5, 0.6, 0]) }
    if let v = o["focus"] as? String, !stage.focus(v) { trouble.append("no part called \(v)") }
    if let p = o["planet"] as? Json { trouble += planetShow(p) }
    if let h = o["hands"] as? Bool { h ? hands.start() : hands.stop() }
    photo(o); settle()
    let names = stage.model.map { m in Array(NSOrderedSet(array: m.parts.filter { $0.want > 0 }.map(\.name))) as! [String] } ?? []
    return (trouble.isEmpty ? "ok" : trouble.joined(separator: "; ")) + (stage.model.map { " | \($0.title): " + names.prefix(40).joined(separator: ", ") } ?? "") + (stage.discovery.map { " | " + $0.status } ?? "") + (info.hands.isEmpty ? "" : " | " + info.hands) + (stage.filming ? String(format: " | %.0f fps", stage.rate) : "")
}
/// Test builds only: feeds made-up hands through the same path as the camera, at 30 frames a second of its own clock.
var fed = 0.0
func see(_ v: Json, _ o: Json) -> String {
    guard testing, let d = stage.discovery else { return "only in a test, with discover shown" }
    let pointers = (v["hands"] as? [Json] ?? []).map { h -> PinchHand in let a = numbers(h["at"]) + [0.5, 0.5]; return PinchHand(at: [Float(a[0]), Float(a[1])], ratio: Float(number(h["ratio"]) ?? 1)) }
    for _ in 0..<Int(number(v["frames"]) ?? 0) { fed += 1.0 / 30; d.see(pointers, fed, stage.viewSize); d.step(1.0 / 30) }
    for m in v["mouse"] as? [Json] ?? [] {
        let a = numbers(m["at"]) + [0, 0], kind = m["kind"] as? String ?? "move"
        let type: NSEvent.EventType = kind == "down" ? .leftMouseDown : kind == "up" ? .leftMouseUp : kind == "drag" ? .leftMouseDragged : .mouseMoved
        guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: a[0], y: a[1]), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
        kind == "down" ? stage.mouseDown(with: e) : kind == "up" ? stage.mouseUp(with: e) : kind == "drag" ? stage.mouseDragged(with: e) : stage.mouseMoved(with: e)
        d.step(1.0 / 30)
    }
    for _ in 0..<Int((number(v["wait"]) ?? 0) * 30) { d.step(1.0 / 30) }
    photo(o)
    var out = d.probe; out["screen"] = [stage.viewSize.x, stage.viewSize.y]
    return String(data: try! JSONSerialization.data(withJSONObject: out), encoding: .utf8)!
}
func offscreen(_ path: String) {
    let size = stage.bounds.size, renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    renderer.scene = stage.scene; renderer.pointOfView = eye
    let picture = renderer.snapshot(atTime: 1, with: size, antialiasingMode: .multisampling4X)
    let over = MainActor.assumeIsolated { ImageRenderer(content: DiscoveryHUD().frame(width: size.width, height: size.height).environment(\.colorScheme, .dark)).nsImage }
    let canvas = NSImage(size: size, flipped: false) { rect in
        NSColor(red: 0.0, green: 0.015, blue: 0.035, alpha: 1).setFill(); rect.fill()
        picture.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        over?.draw(in: rect)
        return true
    }
    if let tiff = canvas.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) }
}
func photo(_ o: Json) {
    if headless { if let path = o["photo"] as? String { offscreen(path) }; return }
    if let path = o["photo"] as? String { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { if let png = NSBitmapImageRep(data: stage.snapshot().tiffRepresentation!)?.representation(using: .png, properties: [:]) { try? png.write(to: URL(fileURLWithPath: path)) } } }
}
try? FileManager.default.createDirectory(atPath: INBOX, withIntermediateDirectories: true)
try? FileManager.default.createDirectory(atPath: HOME + "/out", withIntermediateDirectories: true)
FileHandle.standardError.write("window \(window.windowNumber)\n".data(using: .utf8)!)
let began = Date()
pace()
func readOrders() {
    for f in ((try? FileManager.default.contentsOfDirectory(atPath: INBOX)) ?? []).sorted() where f.hasSuffix(".json") {
        let path = INBOX + "/" + f
        guard let data = FileManager.default.contents(atPath: path) else { continue }
        try? FileManager.default.removeItem(atPath: path)
        let answer = (try? JSONSerialization.jsonObject(with: data) as? Json).map(obey) ?? "not a JSON object"
        try? answer.write(toFile: HOME + "/out/" + f, atomically: true, encoding: .utf8)
    }
    if !headless && !window.isVisible && Date().timeIntervalSince(began) > 20 { app.terminate(nil) }
}
let inbox = DispatchSource.makeFileSystemObjectSource(fileDescriptor: open(INBOX, O_EVTONLY), eventMask: .write, queue: .main)
inbox.setEventHandler { readOrders() }
inbox.resume()
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in readOrders() }
app.run()
