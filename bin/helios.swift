import SceneKit

private func hashf(_ a: Int, _ b: Int) -> Float {
    let x = sin(Double(a) * 12.9898 + Double(b) * 78.233) * 43758.5453
    return Float(x - x.rounded(.down))
}

private struct HeliosMesh {
    var p: [SCNVector3] = [], n: [SCNVector3] = [], t: [Int32] = [], l: [Int32] = []
    mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>, _ m: SIMD3<Float>) {
        let i = Int32(p.count)
        p += [SCNVector3(a), SCNVector3(b), SCNVector3(c), SCNVector3(d)]
        n += [SCNVector3(m), SCNVector3(m), SCNVector3(m), SCNVector3(m)]
        t += [i, i + 1, i + 2, i, i + 2, i + 3]
        l += [i, i + 1, i + 1, i + 2, i + 2, i + 3, i + 3, i]
    }
    mutating func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
        let i = Int32(p.count)
        p += [SCNVector3(a), SCNVector3(b), SCNVector3(c)]
        let m = simd_normalize(simd_cross(b - a, c - a))
        n += [SCNVector3(m), SCNVector3(m), SCNVector3(m)]
        t += [i, i + 1, i + 2]
    }
    mutating func box(_ c: SIMD3<Float>, _ h: SIMD3<Float>, _ r: simd_float3x3) {
        let x = r.columns.0 * h.x, y = r.columns.1 * h.y, z = r.columns.2 * h.z
        let nx = simd_normalize(r.columns.0), ny = simd_normalize(r.columns.1), nz = simd_normalize(r.columns.2)
        func v(_ a: Float, _ b: Float, _ d: Float) -> SIMD3<Float> { c + x * a + y * b + z * d }
        quad(v(-1, -1, 1), v(1, -1, 1), v(1, 1, 1), v(-1, 1, 1), nz)
        quad(v(1, -1, -1), v(-1, -1, -1), v(-1, 1, -1), v(1, 1, -1), -nz)
        quad(v(1, -1, 1), v(1, -1, -1), v(1, 1, -1), v(1, 1, 1), nx)
        quad(v(-1, -1, -1), v(-1, -1, 1), v(-1, 1, 1), v(-1, 1, -1), -nx)
        quad(v(-1, 1, 1), v(1, 1, 1), v(1, 1, -1), v(-1, 1, -1), ny)
        quad(v(-1, -1, -1), v(1, -1, -1), v(1, -1, 1), v(-1, -1, 1), -ny)
    }
    mutating func rock(_ c: SIMD3<Float>, _ r: Float, _ seed: Int) {
        let dirs: [SIMD3<Float>] = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]
        let v = dirs.enumerated().map { c + $0.element * r * (0.62 + 0.72 * hashf(seed, $0.offset + 3)) }
        for (a, b, d) in [(0, 2, 4), (2, 1, 4), (1, 3, 4), (3, 0, 4), (2, 0, 5), (1, 2, 5), (3, 1, 5), (0, 3, 5)] {
            tri(v[a], v[b], v[d])
        }
    }
    var geometry: SCNGeometry {
        var e = [SCNGeometryElement(indices: t, primitiveType: .triangles)]
        if !l.isEmpty { e.append(SCNGeometryElement(indices: l, primitiveType: .line)) }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: p), SCNGeometrySource(normals: n)], elements: e)
    }
}

func heliosGeometry(_ part: Json) -> SCNGeometry? {
    let s = numbers(part["size"]), ring = Float(number(part["ring"]) ?? 0.6), count = max(1, min(400, Int(number(part["count"]) ?? 32)))
    var m = HeliosMesh()
    switch part["shape"] as? String ?? "" {
    case "swarm":
        let w = Float(s.count > 0 ? s[0] : 0.01), h = Float(s.count > 1 ? s[1] : 0.1), d = Float(s.count > 2 ? s[2] : 0.06)
        for i in 0..<count {
            let a = Float(i) / Float(count) * 2 * .pi, r = ring * (1 + 0.014 * (hashf(i, 7) - 0.5))
            let radial = SIMD3<Float>(cos(a), 0, sin(a)), tan = SIMD3<Float>(-sin(a), 0, cos(a))
            let lean = simd_quatf(angle: 0.42 * (hashf(i, 3) - 0.5), axis: tan)
            let rot = simd_float3x3(lean) * simd_float3x3(columns: (radial, SIMD3<Float>(0, 1, 0), tan))
            let at = SIMD3<Float>(cos(a) * r, 0.006 * (hashf(i, 11) - 0.5), sin(a) * r)
            m.box(at, SIMD3(d / 2, h / 2, w / 2), rot)
        }
    case "field":
        let r0 = Float(s.first ?? 0.02), spread = Float(number(part["spread"]) ?? 0.12), thick = Float(number(part["thick"]) ?? 0.1)
        for i in 0..<count {
            let a = Float(i) / Float(count) * 2 * .pi + hashf(i, 1) * 0.55
            let r = ring + spread * (hashf(i, 2) - 0.5) * 2, y = thick * (hashf(i, 3) - 0.5) * 2
            m.rock(SIMD3<Float>(cos(a) * r, y, sin(a) * r), r0 * (0.6 + 0.85 * hashf(i, 4)), i * 7 + 1)
        }
    default:
        return nil
    }
    return m.geometry
}

private let fireGeo = """
#pragma varyings
float3 q;
#pragma body
out.q = _geometry.position.xyz;
"""
private let fireFrag = """
#pragma arguments
float glow;
float scan;
#pragma varyings
float3 q;
#pragma body
float3 d = normalize(in.q);
float t = scn_frame.time;
float a = sin(d.x * 7.3 + t * 1.1) * sin(d.y * 8.9 - t * 0.83) * sin(d.z * 6.7 + t * 0.97);
float b = sin(d.x * 17.1 - t * 2.3) * sin(d.y * 19.7 + t * 1.9) * sin(d.z * 15.3 - t * 2.1);
float c = sin(d.x * 41.0 + t * 3.7) * sin(d.y * 37.0 - t * 3.1) * sin(d.z * 43.0 + t * 4.3);
float g = 0.60 + 0.30 * a + 0.18 * b + 0.09 * c;
float3 hot = mix(float3(1.0, 0.34, 0.05), float3(1.0, 0.98, 0.90), smoothstep(0.28, 1.02, g));
float sweep = exp(-pow((in.q.y - scan) * 9.0, 2.0));
_output.color = float4(hot * (g * 1.25 + sweep * 0.7) * glow, 1.0);
"""
private let coronaFrag = """
#pragma arguments
float glow;
float scan;
#pragma body
float e = abs(dot(normalize(_surface.normal), normalize(_surface.view)));
float pulse = 0.82 + 0.18 * sin(scn_frame.time * 1.7) * sin(scn_frame.time * 0.61 + 1.3);
_output.color = float4(float3(1.0, 0.58, 0.18) * pow(1.0 - e, 2.6) * glow * pulse * 1.6, 1.0);
"""
private let windFrag = """
#pragma arguments
float glow;
float scan;
#pragma body
float3 w = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
float sweep = exp(-pow((w.y - scan) * 9.0, 2.0));
float tw = 0.62 + 0.38 * sin(scn_frame.time * 2.3 + w.x * 34.0 + w.z * 29.0);
_output.color = float4(float3(1.0, 0.70, 0.30) * glow * tw * (0.40 + 0.60 * sweep), 1.0);
"""
private let diskGeo = """
#pragma varyings
float3 q;
#pragma body
out.q = _geometry.position.xyz;
"""
private let diskFrag = """
#pragma arguments
float glow;
float scan;
#pragma varyings
float3 q;
#pragma body
float2 d = in.q.xy * 2.0;
float r = length(d);
float a = atan2(d.y, d.x);
float ring = smoothstep(0.30, 0.42, r) * smoothstep(1.0, 0.62, r);
float sw = 0.72 + 0.28 * sin(a * 5.0 + scn_frame.time * 0.9 - r * 12.0);
_output.color = float4(float3(1.0, 0.55, 0.16) * ring * sw * glow * 0.5, 1.0);
"""
private let horizonGeo = """
#pragma varyings
float3 q;
#pragma body
out.q = _geometry.position.xyz;
"""
private let horizonFrag = """
#pragma arguments
float glow;
float scan;
#pragma varyings
float3 q;
#pragma body
float r = length(in.q.xz);
float a = atan2(in.q.z, in.q.x);
float sw = 0.55 + 0.45 * sin(a * 6.0 + scn_frame.time * 3.2 - r * 22.0);
float e = abs(dot(normalize(_surface.normal), normalize(_surface.view)));
_output.color = float4(mix(float3(0.25, 0.75, 1.0), float3(0.88, 0.98, 1.0), sw) * glow * (0.30 + sw) * (0.35 + 0.65 * pow(1.0 - e, 1.6)), 1.0);
"""

private func plasma(_ geo: String?, _ frag: String) -> SCNMaterial {
    let m = SCNMaterial()
    m.lightingModel = .constant
    m.blendMode = .add
    m.writesToDepthBuffer = false
    m.isDoubleSided = true
    m.shaderModifiers = geo.map { [.geometry: $0, .fragment: frag] } ?? [.fragment: frag]
    m.setValue(1.0 as Float, forKey: "glow")
    m.setValue(-9.0 as Float, forKey: "scan")
    return m
}

private func motes(_ count: Int, _ inner: Float, _ outer: Float) -> SCNGeometry {
    var pts: [SCNVector3] = []
    for i in 0..<count {
        let th = hashf(i, 21) * 2 * .pi, ph = acos(1 - 2 * hashf(i, 22)), r = inner + (outer - inner) * pow(hashf(i, 23), 0.6)
        var p = SIMD3<Float>(sin(ph) * cos(th), cos(ph), sin(ph) * sin(th)) * r
        p.y *= 0.45
        pts.append(SCNVector3(p))
    }
    let e = SCNGeometryElement(indices: (0..<Int32(count)).map { $0 }, primitiveType: .point)
    e.pointSize = 0.008
    e.minimumPointScreenSpaceRadius = 0.7
    e.maximumPointScreenSpaceRadius = 2.1
    return SCNGeometry(sources: [SCNGeometrySource(vertices: pts)], elements: [e])
}

private func dressStar(_ p: Part) {
    var r: Float = 0.34
    p.node.enumerateHierarchy { n, _ in
        guard let g = n.geometry, g.elements.first?.primitiveType == .triangles else { return }
        let b = g.boundingBox
        r = Float(max(b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z)) * 0.5
        g.materials = [plasma(fireGeo, fireFrag)]
    }
    let corona = SCNSphere(radius: CGFloat(r) * 1.18)
    corona.segmentCount = 40
    corona.materials = [plasma(nil, coronaFrag)]
    p.node.addChildNode(SCNNode(geometry: corona))
    let wind = motes(1400, r * 1.05, r * 2.9)
    wind.materials = [plasma(nil, windFrag)]
    p.node.addChildNode(SCNNode(geometry: wind))
    let disk = SCNPlane(width: CGFloat(r) * 3.7, height: CGFloat(r) * 3.7)
    disk.materials = [plasma(diskGeo, diskFrag)]
    let dn = SCNNode(geometry: disk)
    dn.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
    dn.renderingOrder = -5
    p.node.addChildNode(dn)
}

private func dressGate(_ p: Part) {
    p.node.enumerateHierarchy { n, _ in
        guard let g = n.geometry, g.elements.first?.primitiveType == .triangles else { return }
        g.materials = [plasma(horizonGeo, horizonFrag)]
    }
}

func heliosFX(_ model: Model, _ spec: Json) {
    guard spec["fx"] as? String == "helios" else { return }
    for p in model.parts {
        switch p.name {
        case "Captive star": dressStar(p)
        case "Jump gate north event horizon", "Jump gate south event horizon": dressGate(p)
        default: break
        }
    }
}

func helios() -> Json {
    var parts: [Json] = []
    func add(_ name: String, _ shape: String, _ size: [Double], _ at: [Double] = [0, 0, 0], _ color: String = "ice", _ extra: Json = [:]) {
        var o: Json = ["name": name, "shape": shape, "size": size, "at": at, "color": color]
        for (k, v) in extra { o[k] = v }
        parts.append(o)
    }
    add("Captive star", "sphere", [0.34], [], "warm")
    add("Photosphere cage", "torus", [0.40, 0.005], [], "warm", ["spin": 3])
    add("Containment ring alpha", "torus", [0.47, 0.008], [], "ice", ["turn": [62, 0, 0], "spin": -2])
    add("Containment ring beta", "torus", [0.53, 0.008], [], "ice", ["turn": [-62, 0, 0], "spin": 1.6])
    add("Lifting jet north", "cone", [0.005, 0.055, 0.55], [0, 0.68, 0], "warm")
    add("Lifting jet south", "cone", [0.055, 0.005, 0.55], [0, -0.68, 0], "warm")
    for (band, y, ring, count, spin) in [(1, 0.0, 0.62, 44, 0.5), (2, 0.19, 0.74, 36, -0.35), (3, -0.19, 0.74, 36, -0.35), (4, 0.36, 0.62, 26, 0.45), (5, -0.36, 0.62, 26, 0.45)] {
        add("Dyson swarm band \(band)", "swarm", [0.010, 0.095, 0.062], [0, y, 0], "ice", ["ring": ring, "count": count, "spin": spin])
    }
    add("Ringworld deck", "tube", [1.04, 1.11, 0.13], [], "white", ["spin": 0.15])
    add("Ringworld cities", "swarm", [0.020, 0.048, 0.020], [], "warm", ["ring": 1.065, "count": 96, "spin": 0.15])
    add("Shadow squares", "box", [0.010, 0.045, 0.14], [], "white", ["copies": 16, "orbit": 0.94, "spin": -0.6])
    for (y, side) in [(1.10, "north"), (-1.10, "south")] {
        add("Jump gate \(side)", "torus", [0.30, 0.026], [0, y, 0], "white", ["spin": 0.8])
        add("Jump gate \(side) event horizon", "torus", [0.185, 0.007], [0, y, 0], "ice", ["spin": -4])
        add("Jump gate \(side) emitters", "capsule", [0.013, 0.09], [0, y, 0], "warm", ["copies": 12, "orbit": 0.35, "spin": 0.8])
    }
    add("Defence grid", "torus", [1.42, 0.004], [], "ice", ["spin": -0.1])
    add("Orbital railguns", "cylinder", [0.016, 0.20], [], "ice", ["copies": 12, "orbit": 1.42, "spin": -0.1])
    add("Sentinel drones", "field", [0.014], [0, 0.18, 0], "warm", ["ring": 1.30, "count": 26, "spread": 0.06, "thick": 0.5, "spin": 0.7])
    add("Dreadnought spine", "box", [0.075, 0.075, 0.46], [1.62, 0.22, 0], "white")
    add("Dreadnought bridge", "box", [0.085, 0.085, 0.10], [1.62, 0.27, -0.16], "white")
    add("Dreadnought engines", "cone", [0.055, 0.018, 0.14], [1.62, 0.22, 0.30], "warm", ["turn": [90, 0, 0]])
    add("Escort fighters", "cone", [0.0015, 0.024, 0.10], [0, -0.22, 0], "ice", ["copies": 9, "orbit": 1.58, "turn": [90, 0, 0], "spin": 0.9])
    add("Asteroid belt", "field", [0.016], [0, -0.08, 0], "white", ["ring": 1.80, "count": 110, "spread": 0.16, "thick": 0.16, "spin": 0.08])
    add("Warp beacons", "cone", [0.001, 0.030, 0.20], [0, 0.14, 0], "ice", ["copies": 6, "orbit": 2.02, "spin": -0.05])
    return ["title": "Helios megastructure", "parts": parts, "fx": "helios"]
}
