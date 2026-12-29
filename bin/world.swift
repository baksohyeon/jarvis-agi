import AppKit
import SceneKit

let ground = """
#pragma arguments
float3 sun;
float night;
#pragma varyings
float lit;
#pragma body
float day = dot(normalize(_geometry.position.xyz), sun);
out.lit = night > 0.5 ? smoothstep(0.08, -0.16, day) : 0.30 + 0.70 * smoothstep(-0.12, 0.35, day);
"""
let groundLight = """
#pragma arguments
float3 tint;
#pragma body
_output.color = float4(tint * in.lit, 1.0);
"""
let air = """
#pragma arguments
float3 sun;
#pragma body
float3 n = normalize(_surface.normal);
float rim = pow(1.0 - abs(dot(n, normalize(_surface.view))), 12.0);
float3 w = normalize((scn_frame.inverseViewTransform * float4(n, 0.0)).xyz);
float day = 0.22 + 0.78 * smoothstep(-0.35, 0.5, dot(w, sun));
_output.color = float4(float3(0.16, 0.55, 1.0) * rim * 1.25 * day + float3(0.0, 0.008, 0.02), 1.0);
"""
func on(_ lat: Double, _ lon: Double) -> SIMD3<Double> { let a = lat * .pi / 180, o = lon * .pi / 180; return [cos(a) * sin(o), sin(a), cos(a) * cos(o)] }
func sunOverhead(_ now: Date) -> SIMD3<Double> {
    let days = now.timeIntervalSince1970 / 86400 - 10957.5, g = (357.529 + 0.98560028 * days) * .pi / 180
    let q = 280.459 + 0.98564736 * days, l = (q + 1.915 * sin(g) + 0.02 * sin(2 * g)) * .pi / 180
    let ra = atan2(cos(0.40909) * sin(l), cos(l)) * 180 / .pi, gmst = 280.46062 + 360.98564737 * days
    return on(asin(sin(0.40909) * sin(l)) * 180 / .pi, (ra - gmst).truncatingRemainder(dividingBy: 360))
}

struct Agent { var id = "", name = "", state = "", text = "" }
struct Meeting { var at = 0.0, end = 0.0, title = "" }

final class Satellite {
    let root = SCNNode(), shell: SCNNode, core: SCNNode, beam: SCNNode, pulse: SCNNode, tag = CATextLayer(), sub = CATextLayer()
    var agent: Agent, place: SIMD3<Float>, to: SIMD3<Float>, seed = Float.random(in: 0...6), skins: [SCNMaterial] = [], leaving = false, glow: Float = 0
    init(_ a: Agent, _ start: SIMD3<Float>) {
        agent = a; place = start; to = start
        let box = SCNSphere(radius: 0.115); box.segmentCount = 6; box.isGeodesic = true
        shell = drawn(box, ice)
        core = SCNNode(geometry: SCNSphere(radius: 0.03)); core.geometry!.materials = [light(.white, 0.9)]
        let ring = SCNNode(geometry: SCNTorus(ringRadius: 0.19, pipeRadius: 0.0022)); ring.geometry!.materials = [light(ice, 0.55)]
        beam = SCNNode(geometry: SCNCylinder(radius: 0.0016, height: 1)); beam.geometry!.materials = [light(ice, 0.3)]
        pulse = SCNNode(geometry: SCNSphere(radius: 0.014)); pulse.geometry!.materials = [light(.white, 0.9)]
        [shell, core, ring].forEach(root.addChildNode)
        root.enumerateHierarchy { n, _ in self.skins += n.geometry?.materials ?? [] }
        for (t, size, w) in [(tag, 14.0, NSFont.Weight.medium), (sub, 12.0, .regular)] {
            t.font = NSFont.systemFont(ofSize: size, weight: w); t.fontSize = size; t.contentsScale = 2; t.alignmentMode = .center; t.truncationMode = .end
        }
    }
}

final class World {
    static let R: Float = 15
    let root = SCNNode(), globe = SCNNode(), face = CALayer(), spin = SCNNode()
    let center = SIMD3<Float>(0, -16.35, -5.5), eye = SIMD3<Float>(0, 0, 5.2)
    var sats: [String: Satellite] = [:], order: [String] = [], beacons: [(SCNNode, CATextLayer, Meeting)] = [], lit: [SCNMaterial] = [], sunAt = Date.distantPast
    let clock = CATextLayer(), day = CATextLayer(), now = SCNNode(geometry: SCNCylinder(radius: 0.004, height: 1)), t0 = Date()
    var shown: Float = 0, want: Float = 1

    init() {
        root.simdPosition = center
        let sea = SCNSphere(radius: CGFloat(Self.R) * 0.998); sea.segmentCount = 160
        let m = SCNMaterial(); m.lightingModel = .constant; m.shaderModifiers = [.fragment: air]; m.writesToDepthBuffer = true
        sea.materials = [m]; lit.append(m)
        let ball = SCNNode(geometry: sea); ball.renderingOrder = -10; root.addChildNode(ball)
        let halo = SCNSphere(radius: CGFloat(Self.R) * 1.012); halo.segmentCount = 160
        let h = SCNMaterial(); h.lightingModel = .constant; h.blendMode = .add; h.cullMode = .front; h.writesToDepthBuffer = false
        h.shaderModifiers = [.fragment: "#pragma body\nfloat e = abs(dot(normalize(_surface.normal), normalize(_surface.view))); _output.color = float4(float3(0.12, 0.5, 1.0) * smoothstep(0.0, 0.16, e) * 0.34, 1.0);"]
        halo.materials = [h]; let hn = SCNNode(geometry: halo); hn.renderingOrder = -20; root.addChildNode(hn)
        if let data = FileManager.default.contents(atPath: HOME + "/earth.bin"), data.count > 8 {
            let n = data.withUnsafeBytes { [Int($0.load(as: Int32.self)), Int($0.load(fromByteOffset: 4, as: Int32.self))] }
            for (k, count, from, color, size) in [(Float(0), n[0], 8, SIMD3<Float>(0.16, 0.62, 0.86), 0.020), (Float(1), n[1], 8 + n[0] * 12, SIMD3<Float>(1, 0.78, 0.45), 0.018)] {
                let source = SCNGeometrySource(data: data.subdata(in: from..<(from + count * 12)), semantic: .vertex, vectorCount: count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
                let e = SCNGeometryElement(indices: (0..<Int32(count)).map { $0 }, primitiveType: .point)
                e.pointSize = size / CGFloat(Self.R); e.minimumPointScreenSpaceRadius = k > 0 ? 1.3 : 1.0; e.maximumPointScreenSpaceRadius = 2.6
                let g = SCNGeometry(sources: [source], elements: [e]), p = SCNMaterial()
                p.lightingModel = .constant; p.blendMode = .add; p.writesToDepthBuffer = false; p.shaderModifiers = [.geometry: ground, .fragment: groundLight]
                p.setValue(SCNVector3(color), forKey: "tint"); p.setValue(k, forKey: "night")
                g.materials = [p]; lit.append(p)
                let node = SCNNode(geometry: g); node.scale = SCNVector3(Self.R, Self.R, Self.R); globe.addChildNode(node)
            }
        }
        root.addChildNode(globe)
        now.geometry!.materials = [light(.white, 0.8)]; root.addChildNode(now)
        for (t, size, w) in [(clock, 64.0, NSFont.Weight.ultraLight), (day, 17.0, .light)] { t.font = NSFont.systemFont(ofSize: size, weight: w); t.fontSize = size; t.contentsScale = 2; t.foregroundColor = NSColor(white: 1, alpha: 0.92).cgColor; face.addSublayer(t) }
    }
    func aim(_ t: Float) {
        let lon = Float(TimeZone.current.secondsFromGMT()) / 240 - 8, lat: Float = 37
        let toEye = simd_normalize(eye - center), tilt = atan2(toEye.z, toEye.y)
        globe.simdOrientation = simd_quatf(angle: tilt - 0.47, axis: [1, 0, 0]) * simd_quatf(angle: -(90 - lat) * .pi / 180, axis: [1, 0, 0])
            * simd_quatf(angle: -(lon + 7 * sin(t * 0.013)) * .pi / 180, axis: [0, 1, 0])
        if Date().timeIntervalSince(sunAt) > 20 { sunAt = Date() }
        let s = SIMD3<Float>(sunOverhead(Date())), w = globe.simdOrientation.act(s)
        for m in lit { m.setValue(SCNVector3(m.shaderModifiers?[.geometry] != nil ? s : w), forKey: "sun") }
    }
    func horizon(_ angle: Float, _ height: Float) -> SIMD3<Float> {
        let d = simd_distance(eye, center), n = (eye - center) / d, R = Self.R
        let c = n * R * R / d, r = R * sqrt(1 - R * R / d / d)
        let up = simd_normalize(SIMD3<Float>(0, 1, 0) - n * simd_dot([0, 1, 0], n)), side = simd_cross(up, n)
        return (c + (up * cos(angle) + side * sin(angle)) * r) * (1 + height / R)
    }
    func hour(_ h: Double) -> Float { Float(max(7, min(23, h)) - 14.5) * 0.047 }
    func set(_ o: Json) {
        if let list = o["agents"] as? [Json] {
            let found = list.prefix(14).map { Agent(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "", state: $0["state"] as? String ?? "", text: $0["text"] as? String ?? "") }
            for a in found {
                if let s = sats[a.id] { if s.agent.state != a.state && a.state == "blocked" { play("pick") }; s.agent = a; s.leaving = false } else {
                    let s = Satellite(a, [0, 0, 0]); s.place = horizon(Float.random(in: -0.6...0.6), 0.2)
                    root.addChildNode(s.root); root.addChildNode(s.beam); root.addChildNode(s.pulse); face.addSublayer(s.tag); face.addSublayer(s.sub); sats[a.id] = s; order.append(a.id)
                }
            }
            for (id, s) in sats where !found.contains(where: { $0.id == id }) { s.leaving = true }
        }
        if let list = o["events"] as? [Json] {
            beacons.forEach { $0.0.removeFromParentNode(); $0.1.removeFromSuperlayer() }
            beacons = list.prefix(12).compactMap { e in
                func h(_ k: String) -> Double? { let p = (e[k] as? String ?? "").split(separator: ":").compactMap { Double($0) }; return p.count == 2 ? p[0] + p[1] / 60 : nil }
                guard let at = h("at") else { return nil }
                let node = SCNNode(geometry: SCNCylinder(radius: 0.012, height: 1)), t = CATextLayer()
                node.geometry!.materials = [light(warm, 0.9)]
                t.font = NSFont.systemFont(ofSize: 13); t.fontSize = 13; t.contentsScale = 2; t.alignmentMode = .center; t.truncationMode = .end; t.string = "\(e["at"] as! String)\n\(e["title"] as? String ?? "")"
                root.addChildNode(node); face.addSublayer(t)
                return (node, t, Meeting(at: at, end: h("end") ?? at + 1, title: e["title"] as? String ?? ""))
            }
        }
    }
    func stand(_ n: SCNNode, _ a: SIMD3<Float>, _ b: SIMD3<Float>) {
        n.simdPosition = (a + b) / 2
        n.simdOrientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(b - a))
        n.simdScale = [1, simd_distance(a, b), 1]
    }
    func step(_ dt: Float, _ view: SCNView) {
        let t = Float(Date().timeIntervalSince(t0)), k = 1 - exp(-1.6 * dt)
        shown += (want - shown) * (1 - exp(-3 * dt))
        aim(t)
        root.simdPosition = center - [0, (1 - shown) * 3.2, 0]
        func put(_ l: CATextLayer, _ p: SIMD3<Float>, _ dy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor, _ alpha: Float) {
            let q = view.projectPoint(SCNVector3(root.simdPosition + p))
            l.frame = CGRect(x: q.x - w / 2, y: q.y + dy, width: w, height: h); l.foregroundColor = color.cgColor; l.opacity = alpha * shown
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "H:mm"
        clock.string = f.string(from: Date()); f.dateFormat = "M월 d일 EEEE"; day.string = f.string(from: Date())
        let size = view.bounds.size
        clock.frame = CGRect(x: 56, y: size.height - 170, width: 400, height: 78); day.frame = CGRect(x: 60, y: size.height - 196, width: 400, height: 24)
        clock.opacity = shown; day.opacity = shown
        let live = order.filter { sats[$0] != nil }, n = Float(max(1, live.count))
        for (i, id) in live.enumerated() {
            let s = sats[id]!, st = s.agent.state, stuck = st == "blocked" || st == "error", busy = st == "working"
            let span: Float = min(1.02, 0.17 * n), a = (n == 1 ? 0 : (Float(i) / (n - 1) - 0.5) * span) + 0.012 * sin(t * 0.21 + s.seed)
            s.to = horizon(a, (i % 2 == 0 ? 1.15 : 1.95) + 0.05 * sin(t * 0.7 + s.seed))
            if stuck { s.to += simd_normalize(eye - center - s.to) * 1.9 }
            s.place += (s.to - s.place) * k
            s.glow += ((s.leaving ? 0 : 1) - s.glow) * k
            s.root.simdPosition = s.place
            s.root.simdOrientation = simd_quatf(angle: t * (busy ? 1.2 : 0.25) + s.seed, axis: simd_normalize([0.3, 1, 0.12]))
            let beat = stuck ? 0.65 + 0.35 * sin(t * 4) : busy ? 1 : 0.42, tint = (stuck ? warm : ice).usingColorSpace(.deviceRGB)!
            for m in s.skins {
                if m.shaderModifiers != nil { m.setValue(Float(beat) * s.glow * 1.3, forKey: "glow"); m.setValue(SCNVector3(tint.redComponent, tint.greenComponent, tint.blueComponent), forKey: "tint") }
                else { m.multiply.contents = tint.blended(withFraction: CGFloat(1 - Float(beat) * s.glow), of: .black) }
            }
            let foot = simd_normalize(s.place) * Self.R
            stand(s.beam, foot, s.place)
            s.beam.geometry!.firstMaterial!.multiply.contents = tint.blended(withFraction: CGFloat(1 - s.glow * (busy || stuck ? 1 : 0.35)), of: .black)
            let along = (t * 0.45 + s.seed).truncatingRemainder(dividingBy: 1)
            s.pulse.isHidden = !busy; s.pulse.simdPosition = simd_mix(foot, s.place, SIMD3(repeating: along))
            if s.tag.string as? String != s.agent.name { s.tag.string = s.agent.name }
            let words = stuck ? (st == "blocked" ? "승인을 기다립니다" : "문제가 생겼습니다") : s.agent.text
            if s.sub.string as? String != words { s.sub.string = words }
            put(s.tag, s.place, 42, 230, 20, stuck ? warm : .white, s.glow * (busy || stuck ? 1 : 0.6)); put(s.sub, s.place, 25, 230, 17, NSColor(white: 0.8, alpha: 1), s.glow * (busy || stuck ? 0.8 : 0))
            if s.leaving && s.glow < 0.03 { [s.root, s.beam, s.pulse].forEach { $0.removeFromParentNode() }; [s.tag, s.sub].forEach { $0.removeFromSuperlayer() }; sats[id] = nil; order.removeAll { $0 == id } }
        }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date()), h = Double(c.hour!) + Double(c.minute!) / 60
        stand(now, horizon(hour(h), 0), horizon(hour(h), 0.42))
        for (node, text, e) in beacons {
            let past = e.end < h, soon = e.at - h < 0.5 && !past, high: Float = past ? 0.12 : soon ? 0.62 + 0.05 * sin(t * 3) : 0.4
            stand(node, horizon(hour(e.at), 0), horizon(hour(e.at), high))
            node.geometry!.firstMaterial!.multiply.contents = NSColor(white: past ? 0.3 : 1, alpha: 1)
            put(text, horizon(hour(e.at), high), 6, 150, 36, soon ? warm : NSColor(white: 0.92, alpha: 1), past ? 0 : 0.95)
        }
        CATransaction.commit()
    }
}
