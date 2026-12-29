import AppKit
import MetalKit
import SwiftUI

let shader = """
#include <metal_stdlib>
using namespace metal;
struct U { float4 a, b, c, d; };
struct Line { float4 a, b, c; };
struct V { float4 at [[position]]; float2 q; float2 half_; float light; float pale; float round_; };

float3 turnY(float3 p, float a) { return float3(p.x * cos(a) + p.z * sin(a), p.y, p.z * cos(a) - p.x * sin(a)); }
float3 turnX(float3 p, float a) { return float3(p.x, p.y * cos(a) - p.z * sin(a), p.y * sin(a) + p.z * cos(a)); }
float3 turnZ(float3 p, float a) { return float3(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a), p.z); }
float3 axis(float3 p, float t) { return turnZ(turnX(p, 0.56 + 0.035 * sin(t * 0.37)), -0.15 + 0.03 * sin(t * 0.23)); }

float voice(float th, float t, constant U& u) {
    float a = 0.5 + 0.5 * sin(th * 3 + t * 2.3 + 1.6 * sin(th * 2 - t * 1.1));
    float b = 0.5 + 0.5 * sin(th * 8 - t * 4.3 + sin(th * 3 + t));
    float c = abs(sin(th * 19 + t * 6.7 + 2 * sin(th * 5 - t * 2.1)));
    float env = 0.10 + a * a * (0.35 + 0.65 * b) * (0.65 + 0.35 * c) + 0.16 * c * b;
    float comet = pow(0.5 + 0.5 * cos(th + t * 4.2), 22.0) + 0.6 * pow(0.5 + 0.5 * cos(th - t * 3.1 + 2.0), 40.0);
    float breath = u.a.w * 0.014 * pow(0.5 + 0.5 * sin(th * 5 - t * 1.7), 3.0);
    float swell = u.a.w * 0.040 * pow(0.5 + 0.5 * sin(th * 2 - t * 1.4), 6.0);
    return 0.008 + swell + breath + u.b.x * env * 0.43 + u.b.z * comet * 0.16 + u.b.y * 0.12 * c;
}

vertex V lines(uint v [[vertex_id]], uint i [[instance_id]], constant Line* all [[buffer(0)]], constant U& u [[buffer(1)]]) {
    constant Line& l = all[i];
    float t = u.a.z, level = u.b.x, flare = u.b.y, think = u.b.z, awake = u.a.w;
    int kind = int(l.b.w), group = int(l.c.y);
    float3 p = l.a.xyz, q = l.b.xyz;
    float light = l.c.z, width = l.a.w, pale = 0, round_ = 0, deep = 0.7, lift = 0.13, rnd = l.c.w;

    if (kind == 0 || kind == 1) {
        float way = group == 1 ? u.d.x * 1.9 : group == 2 ? -u.d.x * 3.2 : u.b.w * 0.32;
        float3 m = (p + q) * 0.5;
        float lat = m.y / max(length(m), 1e-3);
        float beat = 1 + level * (0.012 + 0.020 * sin(lat * 7 - t * 11)) * (group == 2 ? 5.0 : group == 1 ? 2.2 : 1.0) + flare * (0.12 + 0.55 * rnd * rnd) + 0.025 * awake;
        p = axis(turnY(p * beat, way), t); q = axis(turnY(q * beat, way), t);
        float3 own = turnY(m, way);
        float scan = (own.y - 0.46 * sin(t * 2.4)) / 0.040, other = (own.y - 0.46 * sin(t * 2.4 + 2.2)) / 0.022;
        light *= 1 + think * (5.5 * exp(-scan * scan) + 3.5 * exp(-other * other) - 0.45);
        light *= 1 + level * (group == 2 ? 1.3 : 0.45);
        if (kind == 0 && rnd > mix(0.42, 1.0, awake)) light = 0;
        light *= mix(0.62, 1.0, awake);
    } else if (kind == 2) {
        int k = group, part = int(rnd + 0.5);
        float radius = k == 0 ? 1.03 : k == 1 ? 1.17 : 1.31;
        radius *= mix(0.80, 1.0, awake) * (1 + flare * (0.05 + 0.04 * k) + level * 0.012);
        float tilt = (k == 0 ? 0.23 : k == 1 ? 0.34 : 1.02) + 0.07 * sin(t * 0.23 + k * 2.1) + think * 0.10 * sin(t * 1.7 + k * 2.0);
        float roll = (k == 0 ? 1.10 : k == 1 ? -0.50 : 0.36) + 0.08 * sin(t * 0.17 + k * 4.0);
        float run = part == 0 || part == 3 ? 0 : u.b.w * (k == 0 ? 0.045 : k == 1 ? -0.030 : 0.016);
        float sa = (p.x + run) * 6.2831853, sb = (q.x + run) * 6.2831853;
        p = float3(cos(sa), 0, sin(sa)) * radius * p.y; q = float3(cos(sb), 0, sin(sb)) * radius * q.y;
        p = turnZ(turnY(turnX(p, tilt), 0.20 * sin(t * 0.13 + k * 1.7)), roll);
        q = turnZ(turnY(turnX(q, tilt), 0.20 * sin(t * 0.13 + k * 1.7)), roll);
        pale = 0.65; deep = 1.0;
        light *= 1 - think * 0.25;
        light *= mix(0.55, 1.0, awake);
        if (k == 2) light *= 0.85 * mix(0.0, 1.0, awake);
        if (part == 1 || part == 2) light *= awake;
    } else if (kind == 3) {
        float r0 = 0.80 * mix(0.92, 1.0, awake) * (1 + flare * 0.22);
        float tha = p.x * 6.2831853, thb = q.x * 6.2831853;
        if (group == 0) {
            float jit = 0.60 + 0.40 * sin(rnd * 57.0 + t * (7 + 11 * fract(rnd * 13.7)));
            float len = voice(tha, t, u) * mix(1.0, jit * (0.75 + 0.5 * fract(rnd * 7.1)), min(1.0, level * 4));
            if (i % 6 == 0) len += 0.022 * awake;
            else if (i % 2 == 1) light *= saturate(level * 6 + think * 0.3 + 0.12);
            p = float3(cos(tha), 0, sin(tha)); q = p * (r0 + len); p *= r0 - len * 0.26;
            light *= 0.62 + min(1.3, len * 5.5) + think * max(0.0, len - 0.06) * 9.0;
        } else {
            float ra = group == 2 ? r0 + voice(tha, t, u) * 1.12 + 0.012 : r0, rb = group == 2 ? r0 + voice(thb, t, u) * 1.12 + 0.012 : r0;
            p = float3(cos(tha), 0, sin(tha)) * ra; q = float3(cos(thb), 0, sin(thb)) * rb;
            if (group == 2) light *= saturate(level * 3.0);
        }
        p = axis(p, t); q = axis(q, t);
        pale = 0.25; deep = 0.9; lift = 0.30;
        if (group == 0 && i % 3 != 0) light *= mix(0.15, 1.0, awake);
        light *= mix(0.55, 1.0, awake) * (1 + level * 0.35);
    } else if (kind == 4) {
        float3 s = p * (1 + flare * (0.2 + 0.5 * rnd)) * mix(0.8, 1.0, awake);
        p = axis(turnY(s, u.b.w * 0.09), t); q = p; deep = 1.2;
        light *= (0.7 + 0.3 * sin(t * (0.5 + rnd) + rnd * 40)) * awake;
    } else if (group >= 4) {
        float h = 0.50 * sin(t * 2.4 + (group - 4) * 2.2), rr = sqrt(max(0.0, 0.385 - h * h));
        float a = p.x * 6.2831853, b = q.x * 6.2831853;
        p = axis(float3(cos(a) * rr, h, sin(a) * rr), t); q = axis(float3(cos(b) * rr, h, sin(b) * rr), t);
        light *= think; pale = 0.5;
    } else {
        float way = u.d.x * (4.0 + group) * (group % 2 == 0 ? 1.0 : -1.0);
        float a = p.x * 6.2831853 + way, b = q.x * 6.2831853 + way;
        p = float3(cos(a), 0, sin(a)) * p.y; q = float3(cos(b), 0, sin(b)) * q.y;
        p = axis(turnX(turnY(turnZ(p, group * 1.9), t * 0.3), group * 1.1), t);
        q = axis(turnX(turnY(turnZ(q, group * 1.9), t * 0.3), group * 1.1), t);
        light *= think;
    }

    float eye = 5.0, fp = eye / (eye - p.z), fq = eye / (eye - q.z);
    float near = smoothstep(-deep, deep, (p.z + q.z) * 0.5);
    light *= mix(lift, 1.0, near * near * 0.5 + near * 0.5);
    float scale = u.d.z, R = u.c.w * scale;
    float2 s = p.xy * fp * R, e = q.xy * fq * R, dir = e - s;
    float len = length(dir);
    dir = len > 1e-4 ? dir / len : float2(1, 0);
    round_ = (kind == 0 && all[i].a.x == all[i].b.x && all[i].a.y == all[i].b.y) || kind == 4 || (kind == 2 && int(rnd + 0.5) == 3) ? 1 : 0;
    float wide = width * scale * mix(0.70, 1.18, near) * mix(0.82, 1.0, awake) * 0.5;
    float hw = max(wide, 0.5), hl = round_ > 0 ? 0 : len * 0.5;
    light *= saturate(wide / 0.5);
    if (round_ > 0) hw = max(wide, 0.7);
    float pad = 1 + 3.0 * scale;
    float along = (v & 1) ? 1.0 : -1.0, across = (v >> 1) ? 1.0 : -1.0;
    V o;
    o.q = float2(along * (hl + (round_ > 0 ? hw : 0) + pad), across * (hw + pad));
    float2 at = (s + e) * 0.5 + dir * o.q.x + float2(-dir.y, dir.x) * o.q.y;
    o.at = light > 0.004 ? float4(at / (u.a.xy * 0.5 * scale), 0, 1) : float4(2, 2, 0, 1);
    o.half_ = float2(hl, hw); o.light = light; o.pale = pale; o.round_ = round_;
    return o;
}
fragment float4 lineLight(V in [[stage_in]], constant U& u [[buffer(1)]]) {
    float cover, away;
    if (in.round_ > 0.5) {
        float d = length(in.q);
        cover = saturate(in.half_.y + 0.5 - d); away = max(0.0, d - in.half_.y);
    } else {
        cover = saturate(in.half_.y + 0.5 - abs(in.q.y)) * saturate(in.half_.x + 0.5 - abs(in.q.x));
        away = length(max(abs(in.q) - in.half_, 0.0));
    }
    float light = in.light * (0.95 + u.b.x * 0.25 + u.b.y);
    float peak = max(u.c.r, max(u.c.g, u.c.b));
    float3 tint = mix(u.c.rgb, float3(0.68, 0.90, 1.0) * peak, in.pale);
    float3 color = mix(tint, float3(0.93, 0.98, 1.0) * peak, saturate((light - 0.55) * 0.9 + u.b.y * 0.4));
    float bloom = exp(-away * away / (3.0 * u.d.z * u.d.z)) * saturate(in.light - 0.7) * 0.13;
    float a = cover * saturate(light);
    float shade = exp(-away * away / (4.0 * u.d.z * u.d.z)) * saturate(in.light * 2.0 - 0.35) * 0.14 * (1 - in.round_);
    return float4(color * min(1.0, a + bloom), max(a * 0.6, shade));
}

struct B { float4 at [[position]]; float2 p; };
vertex B sheet(uint v [[vertex_id]], constant U& u [[buffer(1)]]) {
    float2 c = float2(v & 1, v >> 1) * 2 - 1;
    return { float4(c, 0, 1), c * u.a.xy * 0.5 / u.c.w };
}
fragment float4 body(B in [[stage_in]], constant U& u [[buffer(1)]]) {
    float r = length(in.p), level = u.b.x, flare = u.b.y, awake = u.a.w;
    float3 color = u.c.rgb, light = 0;
    float px = 1.0 / (u.c.w * u.d.z);
    float core = r / 0.6;
    if (core < 1) light += color * (0.018 + 0.030 * level) * sqrt(1 - core * core);
    float limb = (r - 0.605 * (1 + 0.04 * level)) / 0.014;
    light += color * exp(-limb * limb) * 0.045 * awake;
    float shock = abs(r - (0.35 + (1 - flare) * 1.35)) / px;
    float turn = atan2(in.p.y, in.p.x);
    light += float3(0.8, 0.95, 1) * saturate(1.3 - shock) * saturate(flare) * 0.65 * smoothstep(-0.2, 0.5, sin(turn * 5 + 1.0) + 0.6 * sin(turn * 11));
    float hover = abs(r - 1.50) / px;
    light += color * u.d.y * saturate(1.2 - hover) * 0.45 * smoothstep(0.80, 0.86, abs(sin(atan2(in.p.y, in.p.x) * 2)));
    float dark = 0.84 * (1 - smoothstep(0.55, 1.90, r)) * mix(0.82, 1.0, awake) * saturate(length(color) * 3);
    float grain = fract(sin(dot(in.at.xy, float2(12.9898, 78.233))) * 43758.55) - 0.5;
    dark = saturate(dark + grain * step(0.004, dark) / 255.0);
    return float4(light, dark);
}
"""

struct Uniforms { var a = SIMD4<Float>(), b = SIMD4<Float>(), c = SIMD4<Float>(), d = SIMD4<Float>() }
struct Line { var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float> }

struct Seeded: RandomNumberGenerator {
    var s: UInt64 = 0x1A5B_2008_2010
    mutating func next() -> UInt64 {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func anatomy() -> [Line] {
    var seed = Seeded(), all: [Line] = []
    func r(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &seed) }
    func add(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ width: Float, _ kind: Float, group: Float = 0, light: Float, phase: Float = 0, tag: Float? = nil) {
        all.append(Line(a: .init(p, width), b: .init(q, kind), c: .init(phase, group, light, tag ?? r(0, 1))))
    }
    func dot(_ p: SIMD3<Float>, _ size: Float, group: Float = 0, light: Float, kind: Float = 0) { add(p, p, size, kind, group: group, light: light) }
    func on(_ lat: Float, _ lon: Float, _ radius: Float) -> SIMD3<Float> { SIMD3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)) * radius }
    func fib(_ i: Int, _ n: Int, _ radius: Float) -> SIMD3<Float> {
        let y = 1 - 2 * (Float(i) + 0.5) / Float(n), a = Float(i) * 2.399963, s = sqrt(1 - y * y)
        return SIMD3(s * cos(a), y, s * sin(a)) * radius
    }
    func clump(_ p: SIMD3<Float>) -> Float {
        sin(5.3 * p.x + 1.7) * sin(6.1 * p.y + 0.4) * sin(4.9 * p.z + 2.2) + 0.55 * sin(11 * p.x + 4 * p.y) * sin(9.5 * p.y - 5 * p.z) * sin(10.3 * p.z + 3 * p.x)
    }
    for i in 0..<3600 {
        let p = fib(i, 3600, 0.60), c = clump(p / 0.60)
        if c < -0.12 && i % 3 != 0 { continue }
        let spark = r(0, 1) < 0.012
        dot(p, spark ? 2.0 : c > 0.22 ? 1.25 : 0.9, light: spark ? 1.5 : c > 0.22 ? r(0.55, 0.95) : r(0.14, 0.34))
    }
    for (n, deg) in [-58, -36, -16, 16, 36, 58].enumerated() {
        let lat = Float(deg) * .pi / 180, start = r(0, 6.28), length = r(2.6, 5.2), steps = 110
        for i in 0..<steps {
            let a = start + length * Float(i) / Float(steps), b = start + length * Float(i + 1) / Float(steps)
            add(on(lat, a, 0.603), on(lat, b, 0.603), 0.55, 1, light: n % 2 == 0 ? 0.42 : 0.26)
        }
        dot(on(lat, start, 0.603), 2.1, light: 1.2); dot(on(lat, start + length, 0.603), 1.6, light: 0.8)
    }
    for m in 0..<5 {
        let lon = Float(m) * 1.2566 + r(-0.3, 0.3), from = r(-1.45, -0.2), to = from + r(0.8, 1.6), steps = 50
        for i in 0..<steps {
            let a = from + (to - from) * Float(i) / Float(steps), b = from + (to - from) * Float(i + 1) / Float(steps)
            add(on(a, lon, 0.603), on(b, lon, 0.603), 0.5, 1, light: 0.24)
        }
    }
    let nodes = (0..<190).map { fib($0, 190, 0.39) + SIMD3(r(-0.025, 0.025), r(-0.025, 0.025), r(-0.025, 0.025)) }
    for (i, n) in nodes.enumerated() {
        let near = nodes.indices.filter { $0 != i }.sorted { simd_distance(nodes[$0], n) < simd_distance(nodes[$1], n) }
        for m in near.prefix(3) where m > i && r(0, 1) < 0.85 { add(n, nodes[m], 0.5, 1, group: 1, light: 0.34) }
        dot(n, 1.5, group: 1, light: r(0, 1) < 0.12 ? 1.25 : 0.6)
    }
    for i in 0..<900 { dot(fib(i, 900, 0.46 + r(-0.012, 0.012)), 0.8, group: 1, light: r(0.08, 0.28)) }
    for _ in 0..<520 {
        let p = fib(Int(r(0, 999)), 1000, 0.17 * pow(r(0, 1), 1.3))
        dot(p, r(0.8, 1.3), group: 2, light: r(0, 1) < 0.08 ? r(1.0, 1.5) : r(0.22, 0.6))
    }
    for i in stride(from: 0, to: 190, by: 8) { add(nodes[i] * 0.3, nodes[i], 0.45, 1, group: 1, light: 0.2) }
    for _ in 0..<320 { dot(fib(Int(r(0, 4999)), 5000, r(0.72, 1.5)), r(0.6, 1.2), light: r(0, 1) < 0.04 ? 0.9 : r(0.1, 0.34), kind: 4) }

    func ring(_ k: Int, _ from: Float, _ to: Float, _ ra: Float, _ rb: Float, _ width: Float, _ light: Float, _ part: Float) {
        add(SIMD3(from, ra, 0), SIMD3(to, rb, 0), width, 2, group: Float(k), light: light, tag: part)
    }
    for k in 0..<3 {
        for i in 0..<360 { ring(k, Float(i) / 360, Float(i + 1) / 360, 1, 1, 0.65, 0.62, 0) }
        for i in [0, 180] {
            let s = Float(i) / 360 + 0.13 * Float(k)
            ring(k, s, s, 1, 1, 2.8, 1.2, 3)
            ring(k, s, s + 0.00001, 0.955, 1.045, 0.7, 0.8, 0)
        }
    }
    func arc(_ k: Int, _ from: Float, _ span: Float, _ radius: Float, _ width: Float, _ light: Float) {
        let steps = max(2, Int(span * 360))
        for i in 0..<steps { ring(k, from + span * Float(i) / Float(steps), from + span * Float(i + 1) / Float(steps), radius, radius, width, light, 1) }
    }
    arc(0, 0.34, 0.10, 1.0, 1.15, 1.1); arc(0, 0.86, 0.035, 1.0, 1.0, 0.7)
    arc(1, 0.63, 0.13, 1.0, 1.15, 1.0); arc(1, 0.62, 0.15, 0.962, 0.55, 0.45)
    arc(2, 0.66, 0.07, 1.0, 1.1, 0.95); arc(2, 0.10, 0.24, 1.035, 0.55, 0.35)
    for i in 0..<64 {
        let s = 0.10 + Float(i) * 0.0038
        ring(2, s, s + 0.00001, 1.035, i % 8 == 0 ? 1.085 : 1.058, 0.55, i % 8 == 0 ? 0.8 : 0.45, 2)
    }
    for i in 0..<22 {
        let s = 0.62 + Float(i) * 0.0068
        ring(1, s, s + 0.00001, 0.962, 0.935, 0.55, 0.5, 2)
    }
    let strokes = 420
    for i in 0..<strokes { let s = Float(i) / Float(strokes); add(SIMD3(s, 0, 0), SIMD3(s, 0, 0), 0.6, 3, light: 0.68) }
    for i in 0..<360 {
        let a = SIMD3<Float>(Float(i) / 360, 0, 0), b = SIMD3<Float>(Float(i + 1) / 360, 0, 0)
        add(a, b, 0.55, 3, group: 1, light: 0.55)
        add(a, b, 0.5, 3, group: 2, light: 0.45)
    }
    for g in 0..<4 {
        let radius = 0.66 + 0.075 * Float(g), steps = 90
        for i in 0..<steps {
            let s = Float(i) / Float(steps) * 0.30, f = Float(i) / Float(steps)
            add(SIMD3(s, radius, 0), SIMD3(s + 0.30 / Float(steps), radius, 0), 1.0, 5, group: Float(g), light: 1.6 * f * f)
        }
    }
    for g in 4..<6 {
        for i in 0..<180 { add(SIMD3(Float(i) / 180, 0, 0), SIMD3(Float(i + 1) / 180, 0, 0), g == 4 ? 0.9 : 0.6, 5, group: Float(g), light: g == 4 ? 1.15 : 0.7) }
    }
    return all
}

final class State: ObservableObject {
    @Published var mode = ""
    @Published var text = ""
    @Published var card = ""
    @Published var ko = ""
    @Published var approve = ""
    var muted = false
    @Published var cardBelow = false
    var who = "jarvis", textAt = Date.distantPast, cardAt = Date.distantPast, flareAt = Date.distantPast
    var level: Float = 0, hover = false
}
let state = State()

final class Renderer: NSObject, MTKViewDelegate {
    let queue: MTLCommandQueue, bodyLook: MTLRenderPipelineState, lineLook: MTLRenderPipelineState, parts: MTLBuffer, count: Int
    let began = Date()
    var last = Date(), awake: Float = 0, shown: Float = 0, think: Float = 0, spin: Float = 0, inner: Float = 0, hover: Float = 0
    var color = SIMD3<Float>(0.25, 0.8, 1), seen: Float = 0, flare: Float = 0, resting = true

    init(_ view: MTKView) throws {
        let device = view.device!, library = try device.makeLibrary(source: shader, options: nil)
        func look(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            let c = d.colorAttachments[0]!
            c.pixelFormat = view.colorPixelFormat
            c.isBlendingEnabled = true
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

    static func tint(_ mode: String) -> SIMD3<Float> {
        mode == "hearing" ? .init(0.55, 0.95, 1) : mode == "thinking" ? .init(0.3, 0.62, 1) : mode == "off" ? .init(0.24, 0.32, 0.38) : .init(0.24, 0.78, 1)
    }

    func uniforms(_ size: CGSize, _ scale: Float, _ time: Float) -> Uniforms {
        var u = Uniforms()
        u.a = .init(Float(size.width), Float(size.height), time, awake)
        u.b = .init(shown * (resting ? 0.3 : 1), flare, think, spin)
        u.c = .init(color * seen, (52 + 66 * awake) * (0.85 + 0.15 * seen))
        u.d = .init(inner, hover, scale, 0)
        return u
    }

    func encode(_ e: MTLRenderCommandEncoder, _ uniforms: Uniforms) {
        var u = uniforms
        e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setRenderPipelineState(bodyLook)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        e.setRenderPipelineState(lineLook)
        e.setVertexBuffer(parts, offset: 0, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        e.endEncoding()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = Date(), dt = Float(min(0.1, now.timeIntervalSince(last)))
        last = now
        let mode = state.mode
        resting = mode == "standby" || mode == "off" || mode.isEmpty
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&awake, resting ? 0 : 1, 4); ease(&shown, state.level, state.level > shown ? 22 : 8)
        ease(&think, mode == "thinking" || mode == "waking" ? 1 : 0, 4); ease(&hover, state.hover ? 1 : 0, 10); ease(&seen, mode.isEmpty ? 0 : 1, 5)
        color += (Renderer.tint(mode) - color) * (1 - exp(-5 * dt))
        let since = Float(now.timeIntervalSince(state.flareAt))
        flare = since < 5 ? exp(-since * 1.5) * min(1, since * 12) : 0
        spin += dt * (0.22 + 0.35 * awake + 1.5 * think + 1.6 * shown + 4 * flare)
        inner += dt * (0.12 + 0.18 * awake + 0.7 * think + 0.5 * shown)
        guard seen > 0.01, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(), let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = Float(view.drawableSize.width / view.bounds.width)
        encode(e, uniforms(view.bounds.size, scale, Float(now.timeIntervalSince(began))))
        buffer.present(drawable)
        buffer.commit()
        view.preferredFramesPerSecond = resting && !state.hover ? 30 : 60
    }
}

func photo(_ renderer: Renderer, _ device: MTLDevice, _ path: String) {
    func texture(_ w: Int, _ h: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget; d.storageMode = .shared
        return device.makeTexture(descriptor: d)!
    }
    func frame(_ t: MTLTexture, _ u: Uniforms) -> Double {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = t
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        let buffer = renderer.queue.makeCommandBuffer()!
        renderer.encode(buffer.makeRenderCommandEncoder(descriptor: pass)!, u)
        buffer.commit(); buffer.waitUntilCompleted()
        return (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
    }
    func pose(_ mode: String, _ level: Float, flare: Float = 0, hover: Float = 0) {
        renderer.hover = hover
        renderer.resting = mode == "standby" || mode == "off"
        renderer.awake = renderer.resting ? 0 : 1
        renderer.shown = level; renderer.think = mode == "thinking" || mode == "waking" ? 1 : 0; renderer.seen = 1; renderer.flare = flare
        renderer.color = Renderer.tint(mode); renderer.spin = 7.3; renderer.inner = 3.1
    }
    let orb = CGSize(width: ORB, height: ORB)
    func sheet(_ file: String, _ cell: Int, _ columns: Int, _ shots: [(String, Float, Float, SIMD3<Float>)]) {
        let rows = (shots.count + columns - 1) / columns, w = cell * columns, h = cell * rows
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let t = texture(cell, cell)
        var tile = [UInt8](repeating: 0, count: cell * cell * 4)
        for (n, shot) in shots.enumerated() {
            pose(shot.0, shot.1, flare: shot.2, hover: file.hasSuffix("-1x.png") && n == 3 ? 1 : 0)
            _ = frame(t, renderer.uniforms(orb, Float(cell) / Float(ORB), 12.4))
            t.getBytes(&tile, bytesPerRow: cell * 4, from: MTLRegionMake2D(0, 0, cell, cell), mipmapLevel: 0)
            for y in 0..<cell {
                for x in 0..<cell {
                    let i = (y * cell + x) * 4, o = ((n / columns * cell + y) * w + n % columns * cell + x) * 4, keep = 1 - Float(tile[i + 3]) / 255
                    for c in 0..<3 { out[o + c] = UInt8(min(255, Float(tile[i + 2 - c]) + shot.3[c] * keep + 0.5)) }
                }
            }
        }
        let image = out.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        }
        try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
    }
    let dark = SIMD3<Float>(5, 7, 11), pale = SIMD3<Float>(214, 217, 221), stem = String(path.dropLast(path.hasSuffix(".png") ? 4 : 0))
    sheet(path, 640, 3, [("standby", 0, 0, dark), ("listening", 0.05, 0, dark), ("thinking", 0, 0, dark),
                         ("speaking", 0.4, 0, dark), ("speaking", 0.9, 0, dark), ("listening", 0.05, 0, pale)])
    sheet(stem + "-detail.png", 920, 1, [("speaking", 0.9, 0, dark)])
    sheet(stem + "-flare.png", 920, 2, [("listening", 0.1, 0.8, dark), ("speaking", 0.5, 0, pale)])
    sheet(stem + "-1x.png", 460, 4, [("off", 0, 0, dark), ("standby", 0, 0, pale), ("hearing", 0.5, 0, dark), ("waking", 0, 0, dark)])
    for (name, size) in [("920x920", CGSize(width: ORB, height: ORB)), ("1640x920 (the live view)", CGSize(width: WIDTH, height: ORB))] {
        for (mode, level) in [("speaking", Float(0.9)), ("thinking", Float(0))] {
            pose(mode, level)
            let t = texture(Int(size.width * 2), Int(size.height * 2))
            for i in 0..<10 { _ = frame(t, renderer.uniforms(size, 2, Float(i) / 60)) }
            let times = (0..<60).map { frame(t, renderer.uniforms(size, 2, 12 + Float($0) / 60)) }
            print(String(format: "GPU %@ %@: mean %.3f ms, max %.3f ms (%d instances)", name, mode, times.reduce(0, +) / 60, times.max()!, renderer.count))
        }
    }
}

let WIDTH = 820.0, HEIGHT = 1060.0, ORB = 460.0, ice = Color(red: 0.72, green: 0.95, blue: 1), gold = Color(red: 1, green: 0.84, blue: 0.55)
func say(_ word: String) { print(word); fflush(stdout); if word == "approve" || word == "deny" { state.approve = "" } }

struct Card: View {
    let text: String
    func rich(_ s: String) -> Text {
        Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
    }
    var body: some View {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(lines.prefix(16).enumerated()), id: \.offset) { _, line in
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
            if lines.count > 16 { Text("…").foregroundStyle(ice) }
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
    var card: some View { Card(text: s.card).frame(width: 460).transition(.scale(scale: 0.86).combined(with: .opacity)) }
    var body: some View {
        VStack(spacing: 0) {
            VStack { Spacer(minLength: 0); if !s.card.isEmpty && !s.cardBelow { card } }.frame(height: HEIGHT / 2 - 178)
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
            }.frame(height: HEIGHT / 2 - 178)
        }
        .animation(.spring(duration: 0.45), value: s.card).animation(.easeOut(duration: 0.2), value: s.text)
    }
}

final class Panel: NSPanel {
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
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
let metal = MTKView(frame: .init(x: (WIDTH - ORB) / 2, y: (HEIGHT - ORB) / 2, width: WIDTH, height: ORB), device: MTLCreateSystemDefaultDevice())
metal.colorPixelFormat = .bgra8Unorm
metal.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
metal.layer?.isOpaque = false
let renderer: Renderer
do { renderer = try Renderer(metal) } catch { FileHandle.standardError.write("hologram: \(error)\n".data(using: .utf8)!); exit(1) }
metal.delegate = renderer
if let i = CommandLine.arguments.firstIndex(of: "--photo"), i + 1 < CommandLine.arguments.count { photo(renderer, metal.device!, CommandLine.arguments[i + 1]); exit(0) }
final class Glass: NSHostingView<Words> { override func hitTest(_ point: NSPoint) -> NSView? { state.approve.isEmpty || overSphere(NSEvent.mouseLocation) ? nil : super.hitTest(point) } }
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
    guard !state.card.isEmpty, abs(p.x - center().x) < 230 else { return false }
    let dy = p.y - center().y
    return state.cardBelow ? dy < -178 && dy > -420 : dy > 178 && dy < 420
}
func moveTo(_ p: NSPoint) { window.setFrameOrigin(.init(x: p.x - WIDTH / 2, y: p.y - HEIGHT / 2)); settle() }
func settle() {
    let screen = NSScreen.screens.first { $0.frame.contains(center()) }
    state.cardBelow = center().y > (screen?.frame.midY ?? 0)
}
func remember() { UserDefaults.standard.set([center().x, center().y], forKey: "jarvis.hologram.center"); settle() }
func place() {
    let kept = UserDefaults.standard.array(forKey: "jarvis.hologram.center") as? [Double] ?? []
    if kept.count == 2, NSScreen.screens.contains(where: { $0.frame.contains(.init(x: kept[0], y: kept[1])) }) { return moveTo(.init(x: kept[0], y: kept[1])) }
    guard let area = NSScreen.screens.first?.visibleFrame else { return }
    moveTo(.init(x: area.maxX - 210, y: area.minY + 235))
}
place()
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in place() }
Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
    if NSEvent.pressedMouseButtons != 0 { return }
    let p = NSEvent.mouseLocation
    state.hover = overSphere(p)
    let asking = !state.approve.isEmpty && abs(p.x - center().x) < 230 && p.y < center().y - 150 && p.y > window.frame.minY
    window.ignoresMouseEvents = !(state.hover || overCard(p) || asking)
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
                DispatchQueue.main.asyncAfter(deadline: .now() + 20 + Double(c.count) / 10) { if state.cardAt == stamp { state.card = "" } }
            }
        }
    }
    DispatchQueue.main.async { app.terminate(nil) }
}
app.run()
