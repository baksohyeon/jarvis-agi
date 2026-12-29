import AppKit
import MetalKit
import SwiftUI

let shader = """
#include <metal_stdlib>
using namespace metal;
struct U { float4 a, b, c, d; };  // a: w h (points) time awake   b: level flare think hover   c: color, radius   d: px-per-point seen - -
struct Line { float4 a, b, c; };  // a: start, width   b: end, kind   c: light0 layer light1 random
struct Layer { float4x4 m; float4 g; };  // g: gain wave swell -
struct V { float4 at [[position]]; float2 px; float half_; float light; float glow; };

float3 shape(float3 p, constant Line& l, constant U& u, constant Layer& y) {
    int kind = int(l.b.w);
    float t = u.a.z;
    if (kind == 1 || kind == 5) {  // a hair of the voice: 1 is its inner end, 5 its outer end; a dot rides on the tip
        float a = atan2(p.y, p.x);
        float w = abs(sin(a * 11 + t * 5.1) * 0.5 + sin(a * 23 - t * 8.3) * 0.3 + sin(a * 47 + t * 11) * 0.3);
        float env = 0.10 + 0.90 * pow(abs(sin(a * 1.5 - t * 1.3)), 2.0);
        float h = y.g.y * w * env * (0.6 + 0.8 * fract(sin(a * 91.7) * 43758.5));
        p.xy *= kind == 1 ? 1 - h * 0.22 : 1 + h;
    }
    if (kind == 2) p *= y.g.z * (1 + 0.16 * sin(t * (0.8 + l.c.w * 2.4) + l.c.w * 40));
    return (y.m * float4(p, 1)).xyz;
}

float3 shape_of_tip(float3 p, thread Line& l, constant U& u, constant Layer& y) {
    float a = atan2(p.y, p.x), t = u.a.z;
    float w = abs(sin(a * 11 + t * 5.1) * 0.5 + sin(a * 23 - t * 8.3) * 0.3 + sin(a * 47 + t * 11) * 0.3);
    float env = 0.10 + 0.90 * pow(abs(sin(a * 1.5 - t * 1.3)), 2.0);
    p.xy *= 1 + y.g.y * w * env * (0.6 + 0.8 * fract(sin(a * 91.7) * 43758.5));
    return (y.m * float4(p, 1)).xyz;
}
vertex V lines(uint v [[vertex_id]], uint i [[instance_id]], constant Line* all [[buffer(0)]], constant U& u [[buffer(1)]], constant Layer* layers [[buffer(2)]]) {
    constant Line& l = all[i];
    constant Layer& y = layers[int(l.c.y)];
    int kind = int(l.b.w);
    float R = u.c.w, S = u.d.x, eye = 4.2;
    bool point = kind == 2 || kind == 4 || kind == 5;
    float3 p = shape(l.a.xyz, l, u, y), q = p;
    if (kind == 0) q = shape(l.b.xyz, l, u, y);
    if (kind == 1) { Line tip = l; tip.b.w = 5; q = shape_of_tip(l.b.xyz, tip, u, y); }
    float fp = eye / (eye - p.z), fq = eye / (eye - q.z);
    float2 s = p.xy * fp * R, e = q.xy * fq * R;
    if (kind == 3) { float k = fp * mix(0.6, 1.0, u.a.w); s += l.b.xy * k; e = s + float2(l.b.z * k, 0); }
    s *= S; e *= S;
    float along = v & 1, across = (v >> 1) ? 1 : -1;
    float persp = mix(fp, fq, along), z = mix(p.z, q.z, along);
    float half_ = l.a.w * S * 0.5 * persp * persp * mix(0.8, 1.0, u.a.w), dim = 1;
    if (half_ < 0.5) { dim = half_ / 0.5; half_ = 0.5; }
    float light = mix(l.c.x, l.c.z, along) * y.g.x * u.d.y * mix(0.2, 1.0, smoothstep(-0.95, 0.85, z)) * dim;
    if (kind == 2) light *= 0.65 + 0.35 * sin(u.a.z * (1.5 + l.c.w * 3) + l.c.w * 90);
    if (kind == 3) light *= step(0.12, fract(l.c.w * 13 + u.a.z * (0.07 + 0.1 * l.c.w)));
    float2 base = mix(s, e, along);
    light *= 1 - smoothstep(208.0, 228.0, length(base) / S);
    V o;
    o.glow = smoothstep(0.75, 1.1, light);
    float extent = half_ + 1 + 3.5 * S;
    float2 at;
    if (point) {
        float2 c = float2(along * 2 - 1, across);
        at = s + c * extent; o.px = c * extent;
    } else {
        float2 dir = e - s;
        float len = length(dir);
        dir = len > 1e-4 ? dir / len : float2(1, 0);
        at = base + float2(-dir.y, dir.x) * across * extent; o.px = float2(across * extent, 0);
    }
    o.at = float4(at / (u.a.xy * S * 0.5), 0, 1);
    o.half_ = half_; o.light = light;
    return o;
}
fragment float4 lineLight(V in [[stage_in]], constant U& u [[buffer(1)]]) {
    float d = length(in.px);
    float cover = saturate(in.half_ + 0.5 - d) + in.glow * 0.11 * exp(-d / (1.6 * u.d.x));
    float light = pow(max(in.light, 0.0), 0.82) * cover;
    float3 color = mix(u.c.rgb, float3(0.95, 0.99, 1), saturate((in.light - 0.5) * 1.3 + u.b.y * 0.5));
    float shade = 0.20 * exp(-d / (1.8 * u.d.x)) * saturate(in.light * 2.5);
    return float4(color * light * (1 + u.b.y * 0.5), saturate(saturate(light) * 0.55 + shade));
}

struct B { float4 at [[position]]; float2 p; };
vertex B sheet(uint v [[vertex_id]], constant U& u [[buffer(1)]]) {
    float2 c = float2(v & 1, v >> 1) * 2 - 1;
    return { float4(c, 0, 1), c * u.a.xy * 0.5 / u.c.w };
}
fragment float4 body(B in [[stage_in]], constant U& u [[buffer(1)]]) {
    float r = length(in.p), level = u.b.x, flare = u.b.y, awake = u.a.w;
    float3 color = u.c.rgb;
    float wide = 0.11 + 0.11 * level + 0.25 * flare, k = r / wide;
    float3 light = color * exp(-k * k) * (0.20 + 0.34 * level + 0.5 * flare);
    light += float3(0.93, 0.98, 1) * exp(-k * k * 14) * (0.35 + 0.45 * level + flare);
    light += color * exp(-r * r * 2.2) * (0.030 + 0.035 * level + 0.15 * flare);
    light *= mix(0.55, 1.0, awake) * u.d.y;
    float edge = min(max(u.a.x, u.a.y) * 0.5, 228.0) / u.c.w;
    float dark = 0.62 * (1 - smoothstep(0.30, min(1.55, edge), r));  // enough to read by on a white window, not a smudge
    dark = dark * u.d.y + (fract(sin(dot(in.at.xy, float2(12.99, 78.23))) * 43758.55) - 0.5) / 255 * step(0.002, dark);
    return float4(light, saturate(dark));
}
"""

struct Uniforms { var a = SIMD4<Float>(), b = SIMD4<Float>(), c = SIMD4<Float>(), d = SIMD4<Float>() }
struct Line { var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float> }
struct Layer { var m: simd_float4x4, g: SIMD4<Float> }

struct Seeded: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

enum Plane: Int, CaseIterable { case outer, scale, arcs, dots, pair, gyro, fine, heart, voice, core, dust, data, cometA, cometB, shock, hover }

func anatomy() -> [Line] {
    var seed = Seeded(s: 11), all: [Line] = []
    func r(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &seed) }
    func on(_ turn: Float, _ radius: Float) -> SIMD3<Float> { SIMD3(cos(turn * 2 * .pi) * radius, sin(turn * 2 * .pi) * radius, 0) }
    func add(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ width: Float, _ plane: Plane, _ light: Float, _ to: Float? = nil, kind: Float = 0) {
        all.append(Line(a: .init(p, width), b: .init(q, kind), c: .init(light, Float(plane.rawValue), to ?? light, r(0, 1))))
    }
    func arc(_ plane: Plane, _ radius: Float, _ from: Float, _ span: Float, _ width: Float, _ light: Float, tail: Bool = false, kind: Float = 0) {
        let n = max(2, Int(span * radius * 300))
        for i in 0..<n {
            let a = Float(i) / Float(n), b = Float(i + 1) / Float(n)
            add(on(from + span * a, radius), on(from + span * b, radius), width, plane, tail ? light * a * a : light, tail ? light * b * b : light, kind: kind)
        }
    }
    func ticks(_ plane: Plane, _ radius: Float, _ from: Float, _ count: Int, _ step: Float, _ length: Float, _ light: Float, every: Int = 5) {
        for i in 0..<count {
            let a = from + Float(i) * step, long = i % every == 0
            add(on(a, radius), on(a, radius + length * (long ? 2.1 : 1)), long ? 0.8 : 0.55, plane, long ? light * 1.5 : light)
        }
    }
    func dot(_ plane: Plane, _ p: SIMD3<Float>, _ size: Float, _ light: Float, kind: Float = 4) { add(p, p, size, plane, light, kind: kind) }

    arc(.outer, 1.30, 0.02, 0.71, 0.6, 0.40); arc(.outer, 1.30, 0.78, 0.17, 0.55, 0.18)
    arc(.outer, 1.30, 0.10, 0.085, 1.2, 1.05); arc(.outer, 1.262, 0.10, 0.20, 0.5, 0.34)
    arc(.outer, 1.335, 0.55, 0.045, 0.9, 0.6)
    arc(.pair, 1.085, 0.875, 0.095, 1.1, 0.80); arc(.pair, 1.115, 0.855, 0.06, 0.5, 0.35); arc(.pair, 1.085, 0.985, 0.006, 1.1, 0.80)
    arc(.outer, 1.30, 0.865, 0.05, 1.0, 0.62)
    arc(.scale, 1.15, 0.30, 0.36, 0.5, 0.22); ticks(.scale, 1.15, 0.32, 46, 0.0062, 0.022, 0.42)
    ticks(.scale, 1.15, 0.83, 14, 0.0075, 0.03, 0.55, every: 7); arc(.scale, 1.15, 0.83, 0.105, 0.5, 0.3)
    arc(.arcs, 1.0, 0.04, 0.23, 1.15, 0.95); arc(.arcs, 1.0, 0.285, 0.012, 1.15, 0.95); arc(.arcs, 1.0, 0.31, 0.006, 1.15, 0.95)
    arc(.arcs, 1.0, 0.46, 0.31, 0.6, 0.38); arc(.arcs, 0.965, 0.50, 0.12, 0.5, 0.26); arc(.arcs, 1.0, 0.83, 0.11, 0.8, 0.62)
    for k in [0.04, 0.27, 0.46, 0.77] as [Float] { add(on(k, 0.95), on(k, 1.045), 0.55, .arcs, 0.55) }
    for i in 0..<150 where (i % 50) < 34 { dot(.dots, on(Float(i) / 150, 0.87), i % 10 == 0 ? 1.9 : 1.0, i % 10 == 0 ? 0.8 : 0.42) }
    arc(.dots, 0.905, 0.60, 0.19, 0.5, 0.28)
    arc(.pair, 0.73, 0.12, 0.40, 0.6, 0.55); arc(.pair, 0.705, 0.12, 0.27, 0.5, 0.26)
    arc(.pair, 0.73, 0.64, 0.19, 0.95, 0.82); arc(.pair, 0.758, 0.69, 0.07, 0.5, 0.4)
    ticks(.pair, 0.705, 0.42, 9, 0.011, -0.028, 0.45, every: 4)
    arc(.gyro, 0.60, 0.00, 0.62, 0.55, 0.40); arc(.gyro, 0.60, 0.70, 0.22, 0.8, 0.70)
    dot(.gyro, on(0.66, 0.60), 2.4, 1.15)
    ticks(.fine, 0.40, 0.05, 40, 0.0085, 0.022, 0.40); arc(.fine, 0.40, 0.48, 0.34, 0.55, 0.42)
    arc(.heart, 0.285, 0.0, 0.29, 0.8, 0.72); arc(.heart, 0.285, 0.42, 0.14, 0.55, 0.45); arc(.heart, 0.255, 0.60, 0.33, 0.45, 0.3)
    for (from, span) in [(Float(0.02), Float(0.27)), (0.36, 0.25), (0.69, 0.27)] {
        arc(.voice, 0.53, from, span, 0.45, 0.40)
        for i in 0..<Int(span * 190) {
            let a = from + (Float(i) + 0.5) / 190
            add(on(a, 0.53), on(a, 0.53), 0.55, .voice, 0.80, 0.55, kind: 1)
            dot(.voice, on(a, 0.53), 1.15, 0.95, kind: 5)
        }
    }
    for i in 0..<1400 {
        let y = r(-1, 1), a = r(0, 2 * .pi), s = sqrt(1 - y * y), rad = pow(r(0, 1), 1.7) * (i < 1250 ? 0.17 : 0.34)
        dot(.core, SIMD3(s * cos(a), y, s * sin(a)) * rad, r(0.5, 1.25), r(0.2, 0.95) * (i < 1250 ? 1 : 0.6), kind: 2)
    }
    for _ in 0..<170 {
        let y = r(-1, 1), a = r(0, 2 * .pi), s = sqrt(1 - y * y), rad = r(0.35, 1.38)
        dot(.dust, SIMD3(s * cos(a), y, s * sin(a)) * rad, r(0.6, 1.3), r(0.1, 0.55))
    }
    let spots: [(Float, Float, Float)] = [(0.085, 1.16, 0.1), (0.37, 1.22, -0.2), (0.53, 0.90, 0.35), (0.63, 1.20, 0.15), (0.91, 1.12, -0.3), (0.20, 0.78, 0.45)]
    for (turn, radius, depth) in spots {
        let at = on(turn, radius) + SIMD3(0, 0, depth)
        func dash(_ x: Float, _ y: Float, _ w: Float, _ thick: Float, _ light: Float, _ blink: Float) {
            all.append(Line(a: .init(at, thick), b: .init(x, y, w, 3), c: .init(light, Float(Plane.data.rawValue), light, blink)))
        }
        for row in 0..<3 { for col in 0..<Int(r(3, 7)) { dash(Float(col) * 2.6, Float(row) * -2.6, 0.7, 0.9, r(0.15, 0.85), r(0, 1)) } }
        dash(0, 3.4, r(10, 22), 0.5, 0.75, 0.5); dash(0, -9, r(4, 12), 1.3, 0.45, 0.5)
        add(at, at * SIMD3(0.86, 0.86, 1), 0.45, .data, 0.05, 0.45)
    }
    for k in 0..<3 {
        arc(.cometA, 0.66, Float(k) / 3, 0.27, 1.2, 1.3, tail: true)
        dot(.cometA, on(Float(k) / 3 + 0.27, 0.66), 2.6, 1.3)
        arc(.cometB, 0.47, Float(k) / 3 + 0.1, 0.24, 0.9, 1.0, tail: true)
        dot(.cometB, on(Float(k) / 3 + 0.34, 0.47), 1.9, 1.1)
    }
    for k in 0..<5 { arc(.shock, 1, Float(k) * 0.2 + r(0, 0.05), r(0.08, 0.14), 1.1, 1.2); arc(.shock, 0.93, Float(k) * 0.2 + 0.1, r(0.05, 0.13), 0.5, 0.5) }
    for _ in 0..<90 { let a = r(0, 1), from = r(0.55, 1.05); add(on(a, from), on(a, from + r(0.05, 0.3)), 0.6, .shock, 0, r(0.3, 1.0)) }
    for k in 0..<4 { arc(.hover, 1.09, Float(k) / 4 + 0.09, 0.07, 0.9, 0.8) }
    return all
}

struct Pose {
    var time: Float = 0, awake: Float = 1, level: Float = 0, think: Float = 0, flare: Float = 0, hover: Float = 0, seen: Float = 1
    var spin: Float = 0, inner: Float = 0, age: Float = 9
    var color = SIMD3<Float>(0.5, 0.86, 1)
}

func turn(_ axis: SIMD3<Float>, _ angle: Float) -> simd_float4x4 { simd_float4x4(simd_quatf(angle: angle, axis: axis)) }
func layers(_ p: Pose) -> [Layer] {
    let X = SIMD3<Float>(1, 0, 0), Y = SIMD3<Float>(0, 1, 0), Z = SIMD3<Float>(0, 0, 1)
    let t = p.time, open = p.awake, loud = p.level, think = p.think
    let sway = turn(Y, 0.30 * sin(t * 0.23) + 0.08) * turn(X, -0.16 + 0.10 * sin(t * 0.31))
    return Plane.allCases.map { plane in
        var x: Float = 0, y: Float = 0, z: Float = 0, a: Float = 0, size: Float = 1, gain: Float = 1
        var wave: Float = 0, swell: Float = 1
        switch plane {
        case .outer: x = 0.42; y = -0.30; z = -0.24; a = p.spin * 0.16; size = 1 + loud * 0.035; gain = 0.55 + 0.45 * open
        case .scale: x = -0.30; y = 0.46; z = -0.14; a = -p.spin * 0.11; size = 1 + loud * 0.07; gain = open
        case .arcs: x = 0.20 + 0.06 * sin(t * 0.4); y = 0.24; z = 0.14; a = p.spin * 0.27; size = 1 + loud * 0.09; gain = 0.72 + 0.28 * open
        case .dots: x = -0.52; y = -0.34; z = -0.28; a = -p.spin * 0.20; size = 1 + loud * 0.09; gain = open
        case .pair: x = 0.55; y = 0.38; z = 0.26; a = -p.inner * 0.55 + 1.2; size = 1 + loud * 0.08; gain = 0.55 + 0.45 * open
        case .gyro: x = 0.98 + 0.12 * sin(t * 0.27); y = 0.55 + 0.35 * sin(p.inner * 0.33); z = 0; a = p.inner * 0.8; size = 1 + loud * 0.12; gain = open
        case .fine: x = -0.40 - 0.3 * think; y = 0.20 + 0.3 * think; z = 0.18; a = p.inner * 0.95; size = 1 + loud * 0.10; gain = open
        case .heart: x = 0.35 + 0.35 * think; y = -0.45; z = 0.05; a = -p.inner * 1.7; size = 1 + loud * 0.22; gain = 0.45 + 0.55 * open
        case .voice: x = 0.12; y = -0.14; z = 0.05; a = t * 0.12; size = 1 + loud * 0.16; wave = 0.012 + 0.40 * pow(loud, 1.4); gain = open * (0.30 + 0.85 * min(1, loud * 1.5)) * (1 - 0.7 * think)
        case .core: y = p.inner * 0.9; x = 0.3; swell = (1 + 1.25 * loud + 2.6 * p.flare) * (0.8 + 0.2 * open); gain = 0.7 + 0.3 * open
        case .dust: y = p.spin * 0.12; x = 0.2; size = 1 + loud * 0.06 + p.flare * 0.3; gain = 0.15 + 0.85 * open
        case .data: a = p.spin * 0.045; size = 1 + loud * 0.04; gain = open * (0.85 + 0.3 * think)
        case .cometA: x = 0.85; y = -0.50; z = 0.05; a = p.inner * 2.6; gain = think
        case .cometB: x = -0.75; y = 0.70; z = 0.1; a = -p.inner * 3.4; gain = think
        case .shock: size = 0.25 + 1.3 * (1 - exp(-p.age * 2.6)); gain = p.flare * 1.3
        case .hover: a = t * 0.3; gain = p.hover * 0.8
        }
        if plane != .shock && plane != .hover { size *= 1 + p.flare * 0.12 }
        var shift = matrix_identity_float4x4
        shift.columns.3 = SIMD4(0, 0, z, 1)
        let flat = plane == .shock || plane == .hover
        var m = (flat ? matrix_identity_float4x4 : sway) * shift * turn(Y, y) * turn(X, x) * turn(Z, a)
        m.columns.0 *= size; m.columns.1 *= size; m.columns.2 *= size
        return Layer(m: m, g: .init(gain, wave, swell, 0))
    }
}

final class Painter {
    let device: MTLDevice, queue: MTLCommandQueue, bodyLook: MTLRenderPipelineState, lineLook: MTLRenderPipelineState, parts: MTLBuffer, count: Int
    init(_ device: MTLDevice, _ format: MTLPixelFormat) throws {
        self.device = device
        let library = try device.makeLibrary(source: shader, options: nil)
        func look(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            let c = d.colorAttachments[0]!
            c.pixelFormat = format
            c.isBlendingEnabled = true  // light adds up; only the dark halo and the lines cover what is behind
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        queue = device.makeCommandQueue()!
        bodyLook = try look("sheet", "body")
        lineLook = try look("lines", "lineLight")
        let lines = anatomy()
        count = lines.count
        parts = device.makeBuffer(bytes: lines, length: count * MemoryLayout<Line>.stride)!
    }

    func paint(_ e: MTLRenderCommandEncoder, _ p: Pose, size: CGSize, scale: Float) {
        var u = Uniforms()
        u.a = .init(Float(size.width), Float(size.height), p.time, p.awake)
        u.b = .init(p.level, p.flare, p.think, p.hover)
        u.c = .init(p.color * p.seen, (52 + 66 * p.awake) * (0.85 + 0.15 * p.seen))
        u.d = .init(scale, p.seen, 0, 0)
        var planes = layers(p)
        e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setRenderPipelineState(bodyLook)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        e.setRenderPipelineState(lineLook)
        e.setVertexBuffer(parts, offset: 0, index: 0)
        e.setVertexBytes(&planes, length: MemoryLayout<Layer>.stride * planes.count, index: 2)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
    }
}

final class State: ObservableObject {
    @Published var mode = ""
    @Published var text = ""
    @Published var card = ""
    @Published var ko = ""
    @Published var approve = ""
    var muted = false
    @Published var cardBelow = false
    @Published var room = 352.0  // height there is for the card on this screen
    @Published var cardFull = 100.0  // height of all its text
    var cardRect = CGRect.zero  // where the card is, from the top left of the window
    var who = "jarvis", textAt = Date.distantPast, cardAt = Date.distantPast, flareAt = Date.distantPast
    var level: Float = 0, hover = false
}
let state = State()

final class Renderer: NSObject, MTKViewDelegate {
    let painter: Painter
    let began = Date()
    var last = Date(), pose = Pose(awake: 0, seen: 0)

    init(_ view: MTKView) throws { painter = try Painter(view.device!, view.colorPixelFormat) }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = Date(), dt = Float(min(0.1, now.timeIntervalSince(last)))
        last = now
        let mode = state.mode, resting = mode == "standby" || mode == "off" || mode.isEmpty
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&pose.awake, resting ? 0 : 1, 4); ease(&pose.level, state.level * (resting ? 0.3 : 1), state.level > pose.level ? 22 : 8)
        ease(&pose.think, mode == "thinking" || mode == "waking" ? 1 : 0, 4); ease(&pose.hover, state.hover ? 1 : 0, 10); ease(&pose.seen, mode.isEmpty ? 0 : 1, 5)
        pose.color += (tint(mode) - pose.color) * (1 - exp(-5 * dt))
        let since = Float(now.timeIntervalSince(state.flareAt))
        pose.age = since
        pose.flare = since < 5 ? exp(-since * 1.5) * min(1, since * 12) : 0
        pose.spin += dt * (0.22 + 0.35 * pose.awake + 0.8 * pose.think + 0.9 * pose.level + 3 * pose.flare)
        pose.inner += dt * (0.12 + 0.18 * pose.awake + 0.9 * pose.think + 0.5 * pose.level + 2 * pose.flare)
        pose.time = Float(now.timeIntervalSince(began))
        guard pose.seen > 0.01, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = painter.queue.makeCommandBuffer(), let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        painter.paint(e, pose, size: view.bounds.size, scale: Float(view.drawableSize.width / view.bounds.width))
        e.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        let still = resting && !state.hover && pose.flare < 0.01 && pose.awake < 0.02
        view.preferredFramesPerSecond = still ? (view.window?.occlusionState.contains(.visible) ?? true ? 20 : 2) : 60
    }
}

func tint(_ mode: String) -> SIMD3<Float> {
    switch mode {
    case "hearing": return .init(0.70, 0.95, 1)
    case "thinking": return .init(0.40, 0.70, 1)
    case "off": return .init(0.16, 0.22, 0.27)
    default: return .init(0.48, 0.85, 1)
    }
}

func photograph(_ out: String) {
    let painter = try! Painter(MTLCreateSystemDefaultDevice()!, .bgra8Unorm)
    func render(_ pose: Pose, _ px: Int) -> ([UInt8], Double) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: px, height: px, mipmapped: false)
        d.usage = .renderTarget; d.storageMode = .shared
        let texture = painter.device.makeTexture(descriptor: d)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let buffer = painter.queue.makeCommandBuffer()!, e = buffer.makeRenderCommandEncoder(descriptor: pass)!
        painter.paint(e, pose, size: .init(width: 460, height: 460), scale: Float(px) / 460)
        e.endEncoding(); buffer.commit(); buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: px * px * 4)
        texture.getBytes(&bytes, bytesPerRow: px * 4, from: MTLRegionMake2D(0, 0, px, px), mipmapLevel: 0)
        return (bytes, buffer.gpuEndTime - buffer.gpuStartTime)
    }
    func write(_ rgba: [UInt8], _ w: Int, _ h: Int, _ path: String) {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)!
        rgba.withUnsafeBufferPointer { rep.bitmapData!.update(from: $0.baseAddress!, count: rgba.count) }
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
    func lay(_ tile: [UInt8], _ px: Int, on sheet: inout [UInt8], width: Int, x: Int, y: Int, back: (Float, Float, Float)) {
        for row in 0..<px { for col in 0..<px {
            let s = (row * px + col) * 4, d = ((row + y) * width + col + x) * 4, keep = 1 - Float(tile[s + 3]) / 255
            for (c, b) in [back.0, back.1, back.2].enumerated() { sheet[d + c] = UInt8(min(255, Float(tile[s + 2 - c]) + b * keep + 0.5)) }
            sheet[d + 3] = 255
        } }
    }
    func pose(_ mode: String, _ level: Float, flare: Float = 0) -> Pose {
        var p = Pose()
        let resting = mode == "standby" || mode == "off", thinking = mode == "thinking"
        p.time = 7.3; p.awake = resting ? 0 : 1; p.level = level; p.think = thinking ? 1 : 0
        p.spin = thinking ? 7.9 : 4.6; p.inner = thinking ? 8.3 : 2.4; p.color = tint(mode)
        p.flare = flare; p.age = flare > 0 ? 0.3 : 9
        return p
    }
    let T = 640, W = T * 3, dark: (Float, Float, Float) = (5, 7, 11)
    var sheet = [UInt8](repeating: 0, count: W * T * 2 * 4)
    let tiles = [pose("standby", 0), pose("listening", 0.04), pose("thinking", 0), pose("speaking", 0.4), pose("speaking", 0.9), pose("listening", 0.04)]
    for (i, p) in tiles.enumerated() {
        lay(render(p, T).0, T, on: &sheet, width: W, x: i % 3 * T, y: i / 3 * T, back: i == 5 ? (214, 216, 220) : dark)
    }
    write(sheet, W, T * 2, out)
    var big = [UInt8](repeating: 0, count: 920 * 920 * 4)
    lay(render(pose("speaking", 0.6), 920).0, 920, on: &big, width: 920, x: 0, y: 0, back: dark)
    write(big, 920, 920, out.replacingOccurrences(of: ".png", with: "-native.png"))
    var burst = [UInt8](repeating: 0, count: T * T * 4)
    lay(render(pose("listening", 0.1, flare: 0.62), T).0, T, on: &burst, width: T, x: 0, y: 0, back: dark)
    write(burst, T, T, out.replacingOccurrences(of: ".png", with: "-flare.png"))
    for _ in 0..<5 { _ = render(pose("speaking", 0.9), 920) }
    var total = 0.0, worst = 0.0
    for i in 0..<60 {
        var p = pose("speaking", 0.9)
        p.time += Float(i) / 60
        let ms = render(p, 920).1 * 1000
        total += ms; worst = max(worst, ms)
    }
    print(String(format: "gpu 920x920 speaking 0.9: mean %.3f ms, max %.3f ms over 60 frames; %d instances", total / 60, worst, painter.count))
}

let WIDTH = 820.0, HEIGHT = 1400.0, ORB = 460.0, ice = Color(red: 0.72, green: 0.95, blue: 1), gold = Color(red: 1, green: 0.84, blue: 0.55)
func say(_ word: String) { print(word); fflush(stdout); if word == "approve" || word == "deny" { state.approve = "" } }

struct Card: View {
    let text: String
    func rich(_ s: String) -> Text {
        Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
    }
    var body: some View {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if line.hasPrefix("|") {
                    let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                                rich(cell).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(i == 0 ? ice : .white.opacity(0.92))
                            }
                        }
                        Rectangle().fill(ice.opacity(0.16)).frame(height: 0.5)
                    }
                } else if line.hasPrefix("#") {
                    rich(line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))).font(.system(size: 14, weight: .semibold)).foregroundStyle(ice)
                } else {
                    rich(line.hasPrefix("- ") ? "·  " + line.dropFirst(2) : line).foregroundStyle(.white.opacity(0.94))
                }
            }
        }
        .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(.black.opacity(0.76)).background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(LinearGradient(colors: [ice.opacity(0.8), ice.opacity(0.1), ice.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

struct Words: View {
    @ObservedObject var s = state
    var card: some View {
        ScrollView(.vertical) {
            Card(text: s.card).fixedSize(horizontal: false, vertical: true).frame(width: 460)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { s.cardFull = $0 }
                .onTapGesture { s.card = "" }
        }
        .id(s.card).frame(width: 460).frame(maxHeight: s.cardFull).clipShape(RoundedRectangle(cornerRadius: 12))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.cardRect = $0 }
        .transition(.scale(scale: 0.86).combined(with: .opacity))
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack { Spacer(minLength: 0); if !s.card.isEmpty && !s.cardBelow { card } }.frame(height: s.room).padding(.top, HEIGHT / 2 - 178 - s.room)
            Color.clear.frame(height: 356)
            VStack(spacing: 10) {
                if !s.text.isEmpty {
                    VStack(spacing: 5) {
                        Text(s.text).font(.system(size: 21, weight: .medium)).foregroundStyle(s.who == "you" ? .white : ice)
                        if !s.ko.isEmpty { Text(s.ko).font(.system(size: 21)).foregroundStyle(.white.opacity(0.95)) }
                    }
                    .lineLimit(5).multilineTextAlignment(.center)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.8)))
                        .padding(.horizontal, 24).transition(.opacity)
                }
                if !s.approve.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("이대로 할까요, 보스?").font(.system(size: 14, weight: .semibold)).foregroundStyle(gold)
                        Text(s.approve).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white).lineLimit(12).frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 10) {
                            Button { say("deny") } label: { Text("거절").frame(maxWidth: .infinity).padding(.vertical, 8).overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.4))) }
                            Button { say("approve") } label: { Text("승인").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 8).background(RoundedRectangle(cornerRadius: 8).fill(gold)).foregroundStyle(.black) }
                        }.buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.white)
                    }
                    .padding(16).background(.black.opacity(0.86)).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.7))).frame(width: 460).environment(\.colorScheme, .dark)
                }
                if !s.card.isEmpty && s.cardBelow { card }
                Spacer(minLength: 0)
            }.frame(height: s.room).padding(.bottom, HEIGHT / 2 - 178 - s.room)
        }
        .animation(.spring(duration: 0.45), value: s.card).animation(.easeOut(duration: 0.2), value: s.text)
    }
}

final class Panel: NSPanel {
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }  // only the sphere must stay on screen
}
final class Grip: NSView {
    var from = NSPoint.zero, origin = NSPoint.zero, moved = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { from = NSEvent.mouseLocation; origin = window!.frame.origin; moved = false; NSCursor.closedHand.push() }
    override func mouseDragged(with event: NSEvent) {
        let at = NSEvent.mouseLocation
        if hypot(at.x - from.x, at.y - from.y) > 3 { moved = true }
        if moved { window!.setFrameOrigin(.init(x: origin.x + at.x - from.x, y: origin.y + at.y - from.y)) }
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, word) in [(state.muted ? "소리 켜기" : "소리 끄기", "mute"), (state.mode == "off" ? "마이크 켜기" : "마이크 끄기", "mic"), ("지난 대화 보기", "log"), ("바탕화면 켜기/끄기", "home"), ("-", ""), ("자비스 종료", "quit")] {
            let item = title == "-" ? NSMenuItem.separator() : NSMenuItem(title: title, action: #selector(choose), keyEquivalent: "")
            item.representedObject = word; item.target = self; menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc func choose(_ item: NSMenuItem) { if let w = item.representedObject as? String { if w == "mute" { state.muted.toggle() }; say(w) } }
    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        if moved { remember() } else if overSphere(NSEvent.mouseLocation) { say("click") } else { state.card = "" }
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--photo"), i + 1 < CommandLine.arguments.count { photograph(CommandLine.arguments[i + 1]); exit(0) }  // offscreen only

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = Panel(contentRect: .init(x: 0, y: 0, width: WIDTH, height: HEIGHT), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
window.isOpaque = false
window.backgroundColor = .clear
window.hasShadow = false
window.level = .statusBar
window.ignoresMouseEvents = true
window.hidesOnDeactivate = false
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

let root = Grip(frame: .init(x: 0, y: 0, width: WIDTH, height: HEIGHT))
let metal = MTKView(frame: .init(x: (WIDTH - ORB) / 2, y: (HEIGHT - ORB) / 2, width: ORB, height: ORB), device: MTLCreateSystemDefaultDevice())
metal.colorPixelFormat = .bgra8Unorm
metal.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
metal.layer?.isOpaque = false
let renderer: Renderer
do { renderer = try Renderer(metal) } catch { FileHandle.standardError.write("hologram: \(error)\n".data(using: .utf8)!); exit(1) }
metal.delegate = renderer
final class Glass: NSHostingView<Words> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {  // only the approval buttons and the card take the pointer
        let p = window!.convertPoint(toScreen: point)
        return !overSphere(p) && (!state.approve.isEmpty || overCard(p)) ? super.hitTest(point) : nil
    }
}
final class Through: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
let light = Through(frame: root.bounds)
light.addSubview(metal)
let words = Glass(rootView: Words())
words.frame = root.bounds
root.addSubview(light)
root.addSubview(words)
window.contentView = root

func center() -> NSPoint { .init(x: window.frame.midX, y: window.frame.midY) }
func overSphere(_ p: NSPoint) -> Bool {
    !state.mode.isEmpty && hypot(p.x - center().x, p.y - center().y) < (state.mode == "standby" || state.mode == "off" ? 74 : 140)
}
func overCard(_ p: NSPoint) -> Bool {
    !state.card.isEmpty && state.cardRect.contains(.init(x: p.x - window.frame.minX, y: window.frame.maxY - p.y))
}
func moveTo(_ p: NSPoint) { window.setFrameOrigin(.init(x: p.x - WIDTH / 2, y: p.y - HEIGHT / 2)); settle() }
func settle() {
    let screen = NSScreen.screens.first { $0.frame.contains(center()) }
    state.cardBelow = center().y > (screen?.frame.midY ?? 0)
    if let area = screen?.visibleFrame { state.room = min(HEIGHT / 2, max(320, state.cardBelow ? center().y - area.minY : area.maxY - center().y)) - 178 - 8 }
}
func putAway(_ stamp: Date, after seconds: Double) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        guard state.cardAt == stamp else { return }
        if overCard(NSEvent.mouseLocation) { putAway(stamp, after: 5) } else { state.card = "" }
    }
}
func remember() { UserDefaults.standard.set([center().x, center().y], forKey: "jarvis.hologram.center"); settle() }
func place() {
    let kept = UserDefaults.standard.array(forKey: "jarvis.hologram.center") as? [Double] ?? []
    if kept.count == 2, NSScreen.screens.contains(where: { $0.frame.contains(.init(x: kept[0], y: kept[1])) }) { return moveTo(.init(x: kept[0], y: kept[1])) }
    guard let area = NSScreen.screens.first?.visibleFrame else { return }  // the first screen has the menu bar
    moveTo(.init(x: area.maxX - 210, y: area.minY + 235))
}
place()
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in place() }
Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
    if NSEvent.pressedMouseButtons != 0 { return }  // never change hands in the middle of a drag
    let p = NSEvent.mouseLocation
    state.hover = overSphere(p)
    let asking = !state.approve.isEmpty && abs(p.x - center().x) < 230 && p.y < center().y - 150 && p.y > window.frame.minY
    window.ignoresMouseEvents = !(state.hover || overCard(p) || asking)
}
if ProcessInfo.processInfo.environment["HOLOGRAM_TEST"] != nil {  // behind everything; turns the wheel over the card after two seconds
    window.level = .init(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        let c = state.cardRect, at = NSPoint(x: c.midX, y: window.frame.height - c.midY), under = root.hitTest(at)
        var v = under
        while v != nil && !(v is NSScrollView) { v = v!.superview }
        let wheel = NSEvent(cgEvent: CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -4000, wheel2: 0, wheel3: 0)!)!
        (v ?? under)?.scrollWheel(with: wheel)
        FileHandle.standardError.write("card \(c) of \(state.cardFull), room \(state.room), under the pointer: \(under.map { "\(type(of: $0))" } ?? "nothing"), scroller \(v != nil)\n".data(using: .utf8)!)
    }
}
window.orderFrontRegardless()
FileHandle.standardError.write("window \(window.windowNumber)\n".data(using: .utf8)!)

DispatchQueue.global().async {
    while let line = readLine() {
        guard let e = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
        DispatchQueue.main.async {
            if e["flare"] != nil { state.flareAt = Date() }
            if let v = e["level"] as? Double { state.level = Float(max(0, min(1, v))) }
            if let m = e["mode"] as? String, m != state.mode { state.mode = m }
            if let t = e["text"] as? String {
                state.who = e["who"] as? String ?? "jarvis"
                state.text = t
                state.ko = e["ko"] as? String ?? ""
                let stamp = Date()
                state.textAt = stamp
                DispatchQueue.main.asyncAfter(deadline: .now() + 6 + Double(t.count) / 12) { if state.textAt == stamp { state.text = "" } }
            }
            if let a = e["approve"] as? String { state.approve = a }
            if let c = e["card"] as? String {
                state.card = c
                let stamp = Date()
                state.cardAt = stamp
                putAway(stamp, after: 20 + Double(c.count) / 10)
            }
        }
    }
    DispatchQueue.main.async { app.terminate(nil) }
}
app.run()
