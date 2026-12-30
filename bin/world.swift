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
let iceRGB = ice.usingColorSpace(.deviceRGB)!, warmRGB = warm.usingColorSpace(.deviceRGB)!
let grey = NSColor(white: 0.8, alpha: 1), soft = NSColor(white: 0.92, alpha: 1), dim = NSColor(white: 0.3, alpha: 1), whiteRGB = NSColor(white: 1, alpha: 1)

final class Satellite {
    let root = SCNNode(), ship = Ship(), base: SCNNode, beam: SCNNode, pulse: SCNNode, tag = CATextLayer(), sub = CATextLayer()
    var agent: Agent, place: SIMD3<Float>, to: SIMD3<Float>, seed = Float.random(in: 0...6), skins: [SCNMaterial] = [], leaving = false, glow: Float = 0
    var down: Float = 0, worked = false
    var glowSent: Float = .nan, tintSent: NSColor?, shadeSent: Float = .nan, beamSent: Float = .nan
    var tagPaint: (CGRect, NSColor, Float) = (.null, .clear, .nan), subPaint: (CGRect, NSColor, Float) = (.null, .clear, .nan)
    lazy var shaded: [SCNMaterial] = skins.filter { $0.shaderModifiers != nil }
    lazy var flat: [SCNMaterial] = skins.filter { $0.shaderModifiers == nil }
    init(_ a: Agent, _ start: SIMD3<Float>) {
        agent = a; place = start; to = start
        let pad = SCNTorus(ringRadius: 0.09, pipeRadius: 0.004); pad.ringSegmentCount = 32; pad.pipeSegmentCount = 6
        base = SCNNode(geometry: pad); base.geometry!.materials = [light(ice, 0.45)]
        beam = SCNNode(geometry: SCNCylinder(radius: 0.0016, height: 1)); beam.geometry!.materials = [light(ice, 0.3)]
        pulse = SCNNode(geometry: SCNSphere(radius: 0.014)); pulse.geometry!.materials = [light(.white, 0.9)]
        root.addChildNode(ship.root)
        skins = ship.skins
        for (t, size, w) in [(tag, 14.0, NSFont.Weight.medium), (sub, 12.0, .regular)] {
            t.font = NSFont.systemFont(ofSize: size, weight: w); t.fontSize = size; t.contentsScale = 2; t.alignmentMode = .center; t.truncationMode = .end
        }
    }
}

final class World {
    static let R: Float = 15
    let root = SCNNode(), globe = SCNNode(), face = CALayer(), spin = SCNNode()
    let center = SIMD3<Float>(0, -16.35, -5.5), eye = SIMD3<Float>(0, 0, 5.2)
    var sats: [String: Satellite] = [:], order: [String] = [], lit: [SCNMaterial] = [], sunAt = Date.distantPast
    lazy var tactical = Tactical(self)
    let clock = CATextLayer(), day = CATextLayer(), now = SCNNode(geometry: SCNCylinder(radius: 0.004, height: 1)), t0 = Date(), star = VitalsStar([0, 2.35, -1.6])
    var shown: Float = 0, want: Float = 1
    var shownSent: Float = .nan, clockAt = Date.distantPast
    let hourStamp = DateFormatter(), dateStamp = DateFormatter()

    init() {
        hourStamp.locale = Locale(identifier: "ko_KR"); hourStamp.dateFormat = "H:mm"
        dateStamp.locale = Locale(identifier: "ko_KR"); dateStamp.dateFormat = "M월 d일 EEEE"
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
        now.geometry!.materials = [light(.white, 0.8)]; root.addChildNode(now); root.addChildNode(star.root)
        star.root.simdPosition -= center
        for (t, size, w) in [(clock, 64.0, NSFont.Weight.ultraLight), (day, 17.0, .light)] { t.font = NSFont.systemFont(ofSize: size, weight: w); t.fontSize = size; t.contentsScale = 2; t.foregroundColor = NSColor(white: 1, alpha: 0.92).cgColor; face.addSublayer(t) }
    }
    func aim(_ t: Float) {
        let lon = Float(TimeZone.current.secondsFromGMT()) / 240 - 8, lat: Float = 37
        let toEye = simd_normalize(eye - center), tilt = atan2(toEye.z, toEye.y)
        globe.simdOrientation = simd_quatf(angle: tilt - 0.47, axis: [1, 0, 0]) * simd_quatf(angle: -(90 - lat) * .pi / 180, axis: [1, 0, 0])
            * simd_quatf(angle: -(lon + 7 * sin(t * 0.013)) * .pi / 180, axis: [0, 1, 0])
        let now = Date()
        if now.timeIntervalSince(sunAt) > 0.05 { sunAt = now; let s = SIMD3<Float>(sunOverhead(now)), w = globe.simdOrientation.act(s)
            for m in lit { m.setValue(SCNVector3(m.shaderModifiers?[.geometry] != nil ? s : w), forKey: "sun") } }
    }
    func horizon(_ angle: Float, _ height: Float) -> SIMD3<Float> {
        let d = simd_distance(eye, center), n = (eye - center) / d, R = Self.R
        let c = n * R * R / d, r = R * sqrt(1 - R * R / d / d)
        let up = simd_normalize(SIMD3<Float>(0, 1, 0) - n * simd_dot([0, 1, 0], n)), side = simd_cross(up, n)
        return (c + (up * cos(angle) + side * sin(angle)) * r) * (1 + height / R)
    }
    func hour(_ h: Double) -> Float { Float(max(7, min(23, h)) - 14.5) * 0.047 }
    var hours: Double { let c = Calendar.current.dateComponents([.hour, .minute], from: Date()); return Double(c.hour!) + Double(c.minute!) / 60 }
    func set(_ o: Json) {
        if let list = o["agents"] as? [Json] {
            let found = list.prefix(14).map { Agent(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "", state: $0["state"] as? String ?? "", text: $0["text"] as? String ?? "") }
            for a in found {
                if let s = sats[a.id] { if s.agent.state != a.state && a.state == "blocked" { play("pick") }; s.agent = a; s.leaving = false } else {
                    let s = Satellite(a, [0, 0, 0]); s.place = horizon(Float.random(in: -0.6...0.6), 0.2)
                    root.addChildNode(s.root); root.addChildNode(s.base); root.addChildNode(s.beam); root.addChildNode(s.pulse); face.addSublayer(s.tag); face.addSublayer(s.sub); sats[a.id] = s; order.append(a.id)
                }
            }
            for (id, s) in sats where !found.contains(where: { $0.id == id }) { s.leaving = true }
        }
        if let list = o["events"] as? [Json] { tactical.set(list) }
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
        let still = abs(shown - shownSent) < 1e-4
        func put(_ l: CATextLayer, _ p: SIMD3<Float>, _ dy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor, _ alpha: Float, _ seen: inout (CGRect, NSColor, Float)) {
            let q = view.projectPoint(SCNVector3(root.simdPosition + p))
            let r = CGRect(x: q.x - w / 2, y: q.y + dy, width: w, height: h), a = alpha * shown
            if r != seen.0 { l.frame = r; seen.0 = r }
            if color !== seen.1 { l.foregroundColor = color.cgColor; seen.1 = color }
            if a != seen.2 { l.opacity = a; seen.2 = a }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        star.step(dt, t)
        star.root.opacity = CGFloat(shown)
        let stamp = Date()
        if stamp.timeIntervalSince(clockAt) > 1 {
            clockAt = stamp
            clock.string = hourStamp.string(from: stamp); day.string = dateStamp.string(from: stamp)
        }
        let size = view.bounds.size
        clock.frame = CGRect(x: 56, y: size.height - 170, width: 400, height: 78); day.frame = CGRect(x: 60, y: size.height - 196, width: 400, height: 24)
        if !still { clock.opacity = shown; day.opacity = shown; shownSent = shown }
        let live = order.filter { sats[$0] != nil }, n = Float(max(1, live.count))
        var slots: [(String, Float)] = [], flying: [(String, Float)] = []
        for (i, id) in live.enumerated() {
            let s = sats[id]!, st = s.agent.state, at = order.firstIndex(of: id) ?? 0
            if st == "working" || st == "blocked" || st == "error" { s.worked = true; slots.append((id, (n == 1 ? 0 : (Float(i) / (n - 1) - 0.5) * min(1.02, 0.17 * n)) + 0.012 * sin(t * 0.21 + s.seed))) }
            else if s.worked { flying.append((id, -0.42 + 0.17 * Float(at % 6))) }
            else { slots.append((id, -0.42 + 0.17 * Float(at % 6))) }
        }
        for (id, a) in slots {
            let s = sats[id]!, st = s.agent.state, stuck = st == "blocked" || st == "error", busy = st == "working"
            s.to = horizon(a, (busy || stuck ? 1.15 : 0.16) + 0.05 * sin(t * 0.7 + s.seed))
            if stuck { s.to += simd_normalize(eye - center - s.to) * 1.9 }
            s.down += (0 - s.down) * k
            s.place += (s.to - s.place) * k
            s.glow += ((s.leaving ? 0 : 1) - s.glow) * k
            s.root.simdPosition = s.place
            s.root.simdOrientation = simd_quatf(angle: stuck ? 0 : -0.5 + 0.35 * sin(t * 0.6 + s.seed), axis: [1, 0, 0])
            let beat = stuck ? 0.65 + 0.35 * sin(t * 4) : busy ? 1 : 0.42, tint = stuck ? warmRGB : iceRGB
            let glow = Float(beat) * s.glow * 1.3
            if glow != s.glowSent || tint !== s.tintSent {
                s.glowSent = glow; s.tintSent = tint
                for m in s.shaded { m.setValue(glow, forKey: "glow"); m.setValue(SCNVector3(tint.redComponent, tint.greenComponent, tint.blueComponent), forKey: "tint") }
            }
            let shade = Float(beat) * s.glow
            if shade != s.shadeSent {
                s.shadeSent = shade
                for m in s.flat { m.multiply.contents = tint.blended(withFraction: CGFloat(1 - shade), of: .black) }
            }
            s.ship.step(t, s.glow, busy, stuck, s.down, s.seed)
            let foot = simd_normalize(s.place) * Self.R
            stand(s.beam, foot, s.place)
            s.base.simdPosition = s.place
            s.base.simdOrientation = simd_quatf(angle: t * 0.4 + s.seed, axis: [0, 1, 0])
            let beam = s.glow * (busy || stuck ? 1 : 0.35)
            if beam != s.beamSent { s.beamSent = beam; s.beam.geometry!.firstMaterial!.multiply.contents = tint.blended(withFraction: CGFloat(1 - beam), of: .black) }
            let along = (t * 0.45 + s.seed).truncatingRemainder(dividingBy: 1)
            s.pulse.isHidden = !busy; s.pulse.simdPosition = simd_mix(foot, s.place, SIMD3(repeating: along))
            if s.tag.string as? String != s.agent.name { s.tag.string = s.agent.name }
            let words = stuck ? (st == "blocked" ? "승인을 기다립니다" : "문제가 생겼습니다") : s.agent.text
            if s.sub.string as? String != words { s.sub.string = words }
            put(s.tag, s.place, 42, 230, 20, stuck ? warm : .white, s.glow * (busy || stuck ? 1 : 0.6), &s.tagPaint)
            put(s.sub, s.place, 25, 230, 17, grey, s.glow * (busy || stuck ? 0.8 : 0), &s.subPaint)
            if s.leaving && s.glow < 0.03 { [s.root, s.base, s.beam, s.pulse].forEach { $0.removeFromParentNode() }; [s.tag, s.sub].forEach { $0.removeFromSuperlayer() }; sats[id] = nil; order.removeAll { $0 == id } }
        }
        for (id, a) in flying {
            let s = sats[id]!
            s.to = horizon(a, 0.16)
            s.down += (1 - s.down) * k
            s.place += (s.to - s.place) * k
            s.glow += ((s.leaving ? 0 : 1) - s.glow) * k
            s.root.simdPosition = s.place
            s.root.simdOrientation = simd_quatf(angle: 0.55 + 0.3 * s.down, axis: [1, 0, 0])
            let shade = s.glow * (1 - 0.5 * s.down)
            if shade != s.shadeSent { s.shadeSent = shade; for m in s.flat { m.multiply.contents = iceRGB.blended(withFraction: CGFloat(1 - shade), of: .black) } }
            s.ship.step(t, s.glow, false, false, s.down, s.seed)
            stand(s.beam, simd_normalize(s.place) * Self.R, s.place)
            s.base.simdPosition = s.place
            s.base.simdOrientation = simd_quatf(angle: t * 0.4 + s.seed, axis: [0, 1, 0])
            let beam = s.glow * 0.35
            if beam != s.beamSent { s.beamSent = beam; s.beam.geometry!.firstMaterial!.multiply.contents = iceRGB.blended(withFraction: CGFloat(1 - beam), of: .black) }
            s.pulse.isHidden = true
            if s.tag.string as? String != s.agent.name { s.tag.string = s.agent.name }
            if s.sub.string as? String != s.agent.text { s.sub.string = s.agent.text }
            put(s.tag, s.place, 42, 230, 20, .white, s.glow * (1 - 0.6 * s.down), &s.tagPaint)
            put(s.sub, s.place, 25, 230, 17, grey, 0, &s.subPaint)
            if s.leaving && s.glow < 0.03 { [s.root, s.base, s.beam, s.pulse].forEach { $0.removeFromParentNode() }; [s.tag, s.sub].forEach { $0.removeFromSuperlayer() }; sats[id] = nil; order.removeAll { $0 == id } }
        }
        let h = hours
        stand(now, horizon(hour(h), 0), horizon(hour(h), 0.42))
        tactical.step(t, h, view, shown)
        CATransaction.commit()
    }
}
