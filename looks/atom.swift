import AppKit
import MetalKit
import SwiftUI

let shader = """
#include <metal_stdlib>
using namespace metal;
struct U { float4 a, b, c, d; };
struct Line { float4 a, b, c, d; };
struct V { float4 at [[position]]; float2 px; float len; float rad; float3 light; float kind; };

float3 turnY(float3 p, float a) { return float3(p.x * cos(a) + p.z * sin(a), p.y, p.z * cos(a) - p.x * sin(a)); }
float3 turnX(float3 p, float a) { return float3(p.x, p.y * cos(a) - p.z * sin(a), p.y * sin(a) + p.z * cos(a)); }
float3 turnZ(float3 p, float a) { return float3(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a), p.z); }

float3 world(float3 p, int g, float soft, constant U& u) {
    float t = u.a.z, level = u.b.x, flare = u.b.y;
    const float rate[7]  = { 0.00, -0.22, 0.45, -0.80, 1.25, 0.10, 0.00 };
    const float lean[7]  = { 0.00,  0.42, -0.55, 0.30, -0.20, 0.00, 0.00 };
    const float open[7]  = { 0.17,  0.08,  0.00, -0.05, -0.06, 0.20, 0.10 };
    float r = length(p);
    float3 d = p / max(r, 1e-4);
    float wave = sin(dot(d, float3(2.3, 3.1, -1.7)) * 2.4 - t * 7.0) * sin(dot(d, float3(-3.2, 1.2, 2.4)) * 1.9 + t * 4.6);
    float reach = smoothstep(0.25, 1.0, r);
    r *= 1 + level * (open[g] + 0.035 * wave * reach * soft) + 0.012 * sin(t * 1.5 - r * 4) * u.a.w + flare * (0.10 + 0.22 * reach);
    p = d * r;
    if (g == 6) return turnZ(turnX(turnY(p, 0.22 * sin(u.b.w * 0.19)), 0.07 * sin(t * 0.27)), 0.05 * sin(t * 0.17));
    p = turnZ(turnY(p, u.d.x * rate[g]), lean[g]);
    p = turnY(p, u.b.w * 0.22);
    return turnZ(turnX(p, 0.38 + 0.05 * sin(t * 0.21)), -0.16);
}

vertex V lines(uint v [[vertex_id]], uint i [[instance_id]], constant Line* all [[buffer(0)]], constant U& u [[buffer(1)]]) {
    constant Line& l = all[i];
    int kind = int(l.c.w), g = int(l.d.x);
    float t = u.a.z, level = u.b.x, flare = u.b.y, think = u.b.z, awake = u.a.w;
    float3 p, q;
    float along = v & 1, across = (v >> 1) ? 1 : -1, shine = l.c.z;
    if (kind == 2 || kind == 3) {
        float a0 = l.c.x, a1 = a0 + l.c.y;
        if (kind == 3) {
            a0 = l.c.x + u.d.x * l.d.y * 1.6;
            a1 = a0 + sign(l.d.y) * (0.006 + abs(l.d.y) * u.d.w * u.d.w * 0.12);
            float tmp = a0; a0 = a1; a1 = tmp;
            shine *= 0.75 + 0.15 * think + 0.6 * level;
        }
        float3 axis = normalize(world(cross(l.a.xyz, l.b.xyz), g, 0, u));
        shine *= 0.22 + 0.78 * smoothstep(0.04, 0.34, abs(axis.z));
        if (kind == 3 && l.d.w > 0.45) shine *= saturate(think + level * 1.6 + flare);
        p = world((l.a.xyz * cos(a0) + l.b.xyz * sin(a0)) * l.a.w, g, 0, u);
        q = world((l.a.xyz * cos(a1) + l.b.xyz * sin(a1)) * l.a.w, g, 0, u);
    } else if (kind == 4) {
        float beat = pow(0.5 + 0.5 * sin(l.d.z * 40 + t * (5 + 7 * l.d.w)), 3.0);
        float h = level * (0.04 + 0.19 * beat * l.d.w) + flare * 0.25 * l.d.w;
        p = world(l.a.xyz, g, 1, u);
        q = world(l.a.xyz * (1 + h + 0.001), g, 1, u);
        shine *= saturate(level * 2.0 + flare) * (0.14 + 0.68 * beat);
    } else if (kind == 6) {
        float age = fract(t * 0.85 + l.d.y);
        p = world(l.a.xyz * (0.2 + 1.05 * age), g, 0, u);
        q = p;
        shine *= level * level * 1.6 * pow(1 - age, 1.3) * smoothstep(0.0, 0.15, age);
    } else {
        p = world(l.a.xyz, g, 1, u);
        q = kind == 1 ? world(l.b.xyz, g, 1, u) : p;
    }
    const float eye = 2.7;
    float fp = eye / (eye - p.z), fq = eye / (eye - q.z);
    float R = u.c.w, scale = u.d.z;
    float2 s = p.xy * fp * R * scale * 0.93, e = q.xy * fq * R * scale * 0.93;
    float2 dir = e - s;
    float len = length(dir);
    dir = len > 1e-3 ? dir / len : float2(1, 0);
    float2 side = float2(-dir.y, dir.x);

    float3 P = mix(p, q, along);
    float f = mix(fp, fq, along);
    float width = min(l.b.w * pow(f, 1.6), kind == 0 || kind == 5 || kind == 6 ? 2.0 : 1.2) * scale * mix(0.72, 1.0, awake);
    float rad = max(width * 0.5, 0.55);
    float thin = min(1.0, width / 1.1);

    float3 n = P / max(length(P), 1e-4);
    float facing = abs(dot(n, normalize(float3(0, 0, eye) - P)));
    float rim = pow(1 - facing, 2.6);
    float depth = smoothstep(-1.15, 1.05, P.z);
    float fade = 0.06 + 0.94 * depth * depth * depth + 0.10 * depth;
    float shell = length(P);
    if (kind <= 1) shine *= mix(1.0, 0.45 + (g == 0 ? 2.5 : 1.0) * rim, smoothstep(0.3, 0.6, shell));
    else if (kind == 2) shine *= 0.6 + 1.5 * rim;
    shine *= fade;
    shine *= 1 + level * (kind == 3 ? 0.4 : g == 6 ? 0.3 : 2.6) * pow(0.5 + 0.5 * sin(shell * 13 - t * 11), 6.0);
    float scan = (P.y - 0.75 * sin(t * 2.1)) * 7.5;
    shine *= 1 + think * (kind == 3 ? 0.3 : 2.4) * exp(-scan * scan);
    if (g == 4) shine *= (0.75 + 0.9 * level + 0.35 * think) * mix(0.55, 1.0, awake);
    if (kind == 5) shine *= 0.6 + 0.4 * sin(t * (0.7 + l.d.w * 2) + l.d.z * 6.28);
    shine *= mix(0.55, 1.0, awake) * (1 + flare * 1.2 + u.d.y * 0.25);

    float2 base = mix(s, e, along);
    float ext = rad + 1.0;
    V o;
    float x = along * len + (along * 2 - 1) * ext;
    o.px = float2(x, across * ext);
    float2 at = base + dir * (along * 2 - 1) * ext + side * across * ext;
    o.at = float4(at / (u.a.xy * scale * 0.5), 0, 1);
    o.len = len; o.rad = rad;
    float3 c = u.c.rgb;
    float3 tint = mix(c * float3(0.30, 0.52, 1.0), c * float3(0.85, 1.0, 1.0), depth);
    tint = mix(tint, float3(max(c.g, c.b)), saturate(shine * 0.34 - 0.2 + flare * 0.5));
    o.light = tint * shine * thin;
    o.kind = l.c.w;
    return o;
}
fragment float4 lineLight(V in [[stage_in]]) {
    float x = in.px.x, y = in.px.y, cov;
    int kind = int(in.kind);
    if (kind == 0 || kind == 5 || kind == 6) {
        cov = saturate(in.rad + 0.5 - length(float2(x - clamp(x, 0.0, in.len), y)));
    } else {
        cov = saturate(in.rad + 0.5 - abs(y)) * saturate(x + 0.5) * saturate(in.len - x + 0.5);
        if (kind == 3) cov = saturate(in.rad + 0.5 - length(float2(x - clamp(x, 0.0, in.len), y))) * pow(1 - saturate(x / max(in.len, 1.0)), 1.6);
    }
    return float4(in.light * cov, 0);
}

struct B { float4 at [[position]]; float2 p; float2 uv; };
vertex B sheet(uint v [[vertex_id]], constant U& u [[buffer(1)]]) {
    float2 c = float2(v & 1, v >> 1) * 2 - 1;
    return { float4(c, 0, 1), c * u.a.xy * 0.5 / u.c.w, float2(c.x * 0.5 + 0.5, 0.5 - c.y * 0.5) };
}
fragment float4 finish(B in [[stage_in]], constant U& u [[buffer(1)]], texture2d<float> hdr [[texture(0)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 texel = 1.0 / float2(hdr.get_width(), hdr.get_height());
    float3 sharp = hdr.sample(s, in.uv, level(0)).rgb, soft = 0, wide = 0;
    for (int k = 0; k < 4; k++) {
        float2 o = float2(k & 1, k >> 1) * 2 - 1;
        soft += hdr.sample(s, in.uv + o * texel * 3.0, level(2)).rgb * 0.25;
        wide += hdr.sample(s, in.uv + o * texel * 12.0, level(4)).rgb * 0.25;
    }
    float r = length(in.p), t = u.a.z, level_ = u.b.x, flare = u.b.y;
    float3 color = u.c.rgb;
    float3 light = sharp + soft * 0.28 + wide * 0.34;
    float heart = r / (0.085 + 0.06 * level_ + 0.25 * flare);
    light += float3(0.75, 0.93, 1) * max(color.g, color.b) * exp(-heart * heart) * (0.30 + 0.55 * level_ + flare);
    light += color * exp(-r * r * 9) * (0.045 + 0.09 * level_ + 0.3 * flare);
    light += color * float3(0.4, 0.7, 1) * smoothstep(0.55, 1.0, r) * (1 - smoothstep(0.99, 1.09, r)) * 0.028;
    float shock = (r - 0.55 - (1 - flare) * 1.6) * 48;
    light += float3(0.75, 0.93, 1) * exp(-shock * shock) * flare * 0.3;
    float edge = min(u.a.x, u.a.y) * 0.5 / u.c.w;
    light *= 1 - smoothstep(edge * 0.82, edge * 0.99, r);
    light = 1 - exp(-light * 1.25);
    float dark = 0.85 * (1 - smoothstep(0.86, min(1.56, edge), r));
    dark *= mix(0.74, 1.0, u.a.w) * mix(0.5, 1.0, saturate(max(color.g, color.b) * 1.25));
    float a = dark + (1 - dark) * saturate(max(light.r, max(light.g, light.b)));
    float grain = fract(sin(dot(in.at.xy, float2(12.99, 78.23))) * 43758.55) - 0.5;
    a = saturate(a + grain / 255.0 * step(0.002, a));
    return float4(min(light, a), a);
}
"""

struct Uniforms { var a = SIMD4<Float>(), b = SIMD4<Float>(), c = SIMD4<Float>(), d = SIMD4<Float>() }
struct Line { var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float>, d: SIMD4<Float> }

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

func geodesic(_ n: Int) -> (points: [SIMD3<Float>], edges: [(Int, Int)]) {
    let g: Float = (1 + sqrt(5)) / 2
    let v: [SIMD3<Float>] = [[-1, g, 0], [1, g, 0], [-1, -g, 0], [1, -g, 0], [0, -1, g], [0, 1, g], [0, -1, -g], [0, 1, -g], [g, 0, -1], [g, 0, 1], [-g, 0, -1], [-g, 0, 1]]
    let faces = [[0,11,5],[0,5,1],[0,1,7],[0,7,10],[0,10,11],[1,5,9],[5,11,4],[11,10,2],[10,7,6],[7,1,8],[3,9,4],[3,4,2],[3,2,6],[3,6,8],[3,8,9],[4,9,5],[2,4,11],[6,2,10],[8,6,7],[9,8,1]]
    var points: [SIMD3<Float>] = [], index: [SIMD3<Int32>: Int] = [:], edges: [(Int, Int)] = [], seen = Set<SIMD2<Int32>>()
    for f in faces {
        var grid: [[Int]] = []
        for i in 0...n {
            var row: [Int] = []
            for j in 0...(n - i) {
                let p = simd_normalize(v[f[0]] * Float(n - i - j) + v[f[1]] * Float(i) + v[f[2]] * Float(j))
                let key = SIMD3<Int32>(Int32((p.x * 4000).rounded()), Int32((p.y * 4000).rounded()), Int32((p.z * 4000).rounded()))
                if index[key] == nil { index[key] = points.count; points.append(p) }
                row.append(index[key]!)
            }
            grid.append(row)
        }
        for i in 0..<n {
            for j in 0..<(n - i) {
                for (a, b) in [(grid[i][j], grid[i + 1][j]), (grid[i][j], grid[i][j + 1]), (grid[i + 1][j], grid[i][j + 1])] {
                    if seen.insert(SIMD2(Int32(min(a, b)), Int32(max(a, b)))).inserted { edges.append((a, b)) }
                }
            }
        }
    }
    return (points, edges)
}

func anatomy() -> [Line] {
    var seed = Seeded(s: 0x1A2B3C), all: [Line] = []
    func r(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &seed) }
    func dirn() -> SIMD3<Float> {
        let y = r(-1, 1), a = r(0, 2 * .pi), s = sqrt(1 - y * y)
        return SIMD3(s * cos(a), y, s * sin(a))
    }
    func add(_ a: SIMD3<Float>, _ aw: Float, _ b: SIMD3<Float>, _ width: Float, _ angle: Float, _ span: Float, _ light: Float, _ kind: Float, group: Int, speed: Float = 0) {
        all.append(Line(a: .init(a, aw), b: .init(b, width), c: .init(angle, span, light, kind), d: .init(Float(group), speed, r(0, 1), r(0, 1))))
    }
    func dot(_ p: SIMD3<Float>, _ width: Float, _ light: Float, group: Int, kind: Float = 0) { add(p, 0, p, width, 0, 0, light, kind, group: group) }
    func wire(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ width: Float, _ light: Float, group: Int) { add(p, 0, q, width, 0, 0, light, 1, group: group) }
    func basis(_ n: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
        let u = simd_normalize(simd_cross(n, abs(n.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)))
        return (u, simd_cross(n, u))
    }
    func patch(_ d: SIMD3<Float>, _ k: Float) -> Float {
        (sin(simd_dot(d, SIMD3(3.1, 1.3, -2.2)) * k + 1) + sin(simd_dot(d, SIMD3(-1.7, 2.9, 1.1)) * k + 4) + sin(simd_dot(d, SIMD3(0.8, -2.0, 3.3)) * k + 2)) / 3
    }

    let outer = geodesic(11)
    for (i, j) in outer.edges {
        let a = outer.points[i], b = outer.points[j], m = patch(simd_normalize(a + b), 1.05)
        if m > 0.08 { wire(a, b, 0.5, 0.11 + 0.22 * min(1, (m - 0.08) * 2.5), group: 0) }
    }
    for p in outer.points {
        let m = patch(p, 1.05)
        dot(p, m > 0.08 ? 1.25 : 0.9, m > 0.08 ? r(0.45, 1.0) : r(0.16, 0.45), group: 0)
        if r(0, 1) < 0.035 { dot(p, r(1.7, 2.4), 1.25, group: 0) }
        if r(0, 1) < 0.4 { add(p, 0, p, 0.45, 0, 0, 0.7, 4, group: 0) }
    }
    for k in 0..<17 {
        let lat = -1.36 + Float(k) * 0.17, rad: Float = 0.775, n = max(24, Int(150 * cos(lat)))
        let ph = r(0, 6.28), lobes = Float(Int.random(in: 1...3, using: &seed)), major = k % 4 == 0
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi, env = sin(a * lobes + ph)
            if env < -0.15 { continue }
            let b = a + 2 * .pi / Float(n), c = cos(lat) * rad, y = sin(lat) * rad
            wire(SIMD3(cos(a) * c, y, sin(a) * c), SIMD3(cos(b) * c, y, sin(b) * c), major ? 0.75 : 0.5, (major ? 0.5 : 0.22) * min(1, (env + 0.15) * 1.6), group: 1)
        }
    }
    for i in 0..<1500 {
        let y = 1 - 2 * (Float(i) + 0.5) / 1500, a = Float(i) * 2.39996, s = sqrt(1 - y * y)
        dot(SIMD3(s * cos(a), y, s * sin(a)) * 0.775, 0.85, r(0.12, 0.6), group: 1)
    }
    let mid = geodesic(5)
    for (i, j) in mid.edges where patch(mid.points[i], 1.4) > -0.25 { wire(mid.points[i] * 0.52, mid.points[j] * 0.52, 0.55, 0.26, group: 2) }
    for p in mid.points { dot(p * 0.52, 1.5, r(0.45, 1.1), group: 2) }
    let heart = geodesic(3)
    for (i, j) in heart.edges { wire(heart.points[i] * 0.235, heart.points[j] * 0.235, 0.6, 0.55, group: 3) }
    for p in heart.points { dot(p * 0.235, 1.6, 1.3, group: 3) }
    for _ in 0..<700 { dot(dirn() * r(0.27, 0.34), 0.8, r(0.15, 0.6), group: 3) }
    for _ in 0..<1100 { let k = r(0, 1); dot(dirn() * (0.015 + 0.17 * k * k), r(0.7, 1.3), r(0.2, 0.8), group: 4) }
    for _ in 0..<90 {
        let d = dirn(), from = r(0.1, 0.24), to = r(0.34, 0.76), light = r(0.12, 0.45)
        for k in 0..<5 {
            let a = from + (to - from) * Float(k) / 5, b = from + (to - from) * Float(k + 1) / 5
            wire(d * a, d * b, 0.5, light * (1 - Float(k) / 6), group: 3)
        }
        dot(d * to, 1.6, light * 2.4, group: 3)
    }
    let radii: [Float] = [0.40, 0.46, 0.60, 0.66, 0.88, 0.94, 1.00, 1.07, 1.15]
    for c in 0..<30 {
        let radius = radii[c % radii.count], (u, v) = basis(dirn()), ph = r(0, 6.28), lobes = Float(1 + c % 2)
        let group = radius < 0.5 ? 3 : radius < 0.7 ? 2 : radius < 0.95 ? 1 : 5
        let bright: Float = c % 7 == 0 ? 0.6 : r(0.18, 0.48), n = 128
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi, env = sin(a * lobes + ph)
            if env < -0.35 { continue }
            add(u, radius, v, c % 7 == 0 ? 0.7 : 0.5, a, 2 * .pi / Float(n), bright * min(1, pow((env + 0.35) / 1.1, 1.6)), 2, group: group)
        }
        let speed = r(0.35, 1.25) * (c % 3 == 0 ? -1 : 1) / max(0.55, radius)
        for _ in 0..<Int.random(in: 16...30, using: &seed) {
            add(u, radius * r(0.996, 1.004), v, r(0.7, 1.25), r(0, 6.28), 0, r(0.4, 1.7), 3, group: group, speed: speed * r(0.8, 1.2))
        }
    }
    for (k, tilt) in [SIMD3<Float>(0.30, 0.86, 0.42), SIMD3(-0.76, 0.22, 0.61), SIMD3(0.58, -0.45, 0.68)].enumerated() {
        let (u, v) = basis(simd_normalize(tilt)), radius: Float = [1.17, 0.90, 0.66][k], group = 6, n = 180
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi, da = 2 * .pi / Float(n)
            add(u, radius, v, 0.8, a, da, 0.5, 2, group: group)
            if (i + 20 * k) % 60 < 38 { add(u, radius - 0.028, v, 0.5, a, da, 0.32, 2, group: group) }
            if i % (12 - 3 * k) == 0 { add(u, radius, v, r(0.8, 1.3), a, 0, r(0.5, 1.3), 3, group: group, speed: k == 1 ? -0.35 : 0.5) }
            if i % 4 == 0 { wire((u * cos(a) + v * sin(a)) * radius, (u * cos(a) + v * sin(a)) * (radius + (i % 20 == 0 ? 0.04 : 0.018)), 0.5, 0.45, group: group) }
        }
    }
    for w in 0..<3 {
        for i in 0..<520 {
            let y = 1 - 2 * (Float(i) + 0.5) / 520, a = Float(i) * 2.39996 + Float(w), s = sqrt(1 - y * y)
            add(SIMD3(s * cos(a), y, s * sin(a)), 0, .zero, 0.9, 0, 0, 0.9, 6, group: 4, speed: 0)
            all[all.count - 1].d.y = Float(w) / 3
        }
    }
    for _ in 0..<1500 { let k = r(0, 1); dot(dirn() * (0.55 + 0.8 * k), r(0.55, 1.1), r(0.05, 0.4) * (1.1 - k * 0.6), group: 5, kind: 5) }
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
    let device: MTLDevice, queue: MTLCommandQueue, filmLook: MTLRenderPipelineState, lineLook: MTLRenderPipelineState, parts: MTLBuffer, count: Int
    let began = Date()
    var last = Date(), awake: Float = 0, shown: Float = 0, think: Float = 0, spin: Float = 0, inner: Float = 0, hover: Float = 0
    var color = SIMD3<Float>(0.2, 0.8, 1), seen: Float = 0
    var gathered: MTLTexture?

    init(_ device: MTLDevice, _ format: MTLPixelFormat) throws {
        self.device = device
        let library = try device.makeLibrary(source: shader, options: nil)
        func look(_ v: String, _ f: String, _ format: MTLPixelFormat, add: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            let c = d.colorAttachments[0]!
            c.pixelFormat = format
            if add {
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        queue = device.makeCommandQueue()!
        lineLook = try look("lines", "lineLight", .rgba16Float, add: true)
        filmLook = try look("sheet", "finish", format, add: false)
        let lines = anatomy()
        count = lines.count
        parts = device.makeBuffer(bytes: lines, length: count * MemoryLayout<Line>.stride)!
    }

    static func want(_ mode: String) -> SIMD3<Float> {
        mode == "hearing" ? .init(0.55, 0.95, 1) : mode == "thinking" ? .init(0.3, 0.64, 1) : mode == "off" ? .init(0.19, 0.26, 0.32) : .init(0.2, 0.8, 1)
    }
    static func flowRate(_ awake: Float, _ think: Float, _ level: Float) -> Float { 0.12 + 0.18 * awake + 0.7 * think + 0.5 * level }

    func uniforms(size: CGSize, scale: Float, time: Float, level: Float, flare: Float) -> Uniforms {
        var u = Uniforms()
        u.a = .init(Float(size.width), Float(size.height), time, awake)
        u.b = .init(level, flare, think, spin)
        u.c = .init(color * seen, (52 + 66 * awake) * (0.85 + 0.15 * seen))
        u.d = .init(inner, hover, scale, Renderer.flowRate(awake, think, level))
        return u
    }

    func encode(_ buffer: MTLCommandBuffer, _ pass: MTLRenderPassDescriptor, _ u: inout Uniforms) {
        guard let target = pass.colorAttachments[0].texture else { return }
        if gathered?.width != target.width || gathered?.height != target.height {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: target.width, height: target.height, mipmapped: true)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            gathered = device.makeTexture(descriptor: d)
        }
        guard let gathered else { return }
        let first = MTLRenderPassDescriptor()
        first.colorAttachments[0].texture = gathered
        first.colorAttachments[0].loadAction = .clear
        first.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        first.colorAttachments[0].storeAction = .store
        guard let e = buffer.makeRenderCommandEncoder(descriptor: first) else { return }
        e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setVertexBuffer(parts, offset: 0, index: 0)
        e.setRenderPipelineState(lineLook)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        e.endEncoding()
        if let b = buffer.makeBlitCommandEncoder() { b.generateMipmaps(for: gathered); b.endEncoding() }
        guard let f = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        f.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        f.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        f.setFragmentTexture(gathered, index: 0)
        f.setRenderPipelineState(filmLook)
        f.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        f.endEncoding()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = Date(), dt = Float(min(0.1, now.timeIntervalSince(last)))
        last = now
        let mode = state.mode, resting = mode == "standby" || mode == "off" || mode.isEmpty
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&awake, resting ? 0 : 1, 4); ease(&shown, state.level, state.level > shown ? 22 : 8)
        ease(&think, mode == "thinking" || mode == "waking" ? 1 : 0, 4); ease(&hover, state.hover ? 1 : 0, 10); ease(&seen, mode.isEmpty ? 0 : 1, 5)
        color += (Renderer.want(mode) - color) * (1 - exp(-5 * dt))
        let since = Float(now.timeIntervalSince(state.flareAt)), flare = since < 5 ? exp(-since * 1.5) * min(1, since * 12) : 0
        spin += dt * (0.22 + 0.35 * awake + 1.5 * think + 1.6 * shown + 4 * flare)
        inner += dt * Renderer.flowRate(awake, think, shown)
        guard seen > 0.01, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer() else { return }
        let scale = Float(view.drawableSize.width / view.bounds.width)
        var u = uniforms(size: view.bounds.size, scale: scale, time: Float(now.timeIntervalSince(began)), level: shown * (resting ? 0.3 : 1), flare: flare)
        encode(buffer, pass, &u)
        buffer.present(drawable)
        buffer.commit()
        view.preferredFramesPerSecond = resting && !state.hover ? 30 : 60
    }

    func still(_ mode: String, level: Float, flare: Float = 0, pixels: Int, target: MTLTexture, time: Float = 12.3) -> (bytes: [UInt8], gpu: Double) {
        let resting = mode == "standby" || mode == "off"
        awake = resting ? 0 : 1; shown = level; think = mode == "thinking" ? 1 : 0; hover = 0; seen = 1
        color = Renderer.want(mode); spin = time * (0.22 + 0.35 * awake + 0.5 * think); inner = time * Renderer.flowRate(awake, think, level)
        var u = uniforms(size: .init(width: 460, height: 460), scale: Float(pixels) / 460, time: time, level: level, flare: flare)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let buffer = queue.makeCommandBuffer()!
        encode(buffer, pass, &u)
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        target.getBytes(&bytes, bytesPerRow: pixels * 4, from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0)
        return (bytes, buffer.gpuEndTime - buffer.gpuStartTime)
    }
}

func photograph(_ path: String) throws {
    let device = MTLCreateSystemDefaultDevice()!, renderer = try Renderer(device, .bgra8Unorm)
    func texture(_ n: Int) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: n, height: n, mipmapped: false)
        d.usage = [.renderTarget]; d.storageMode = .shared
        return device.makeTexture(descriptor: d)!
    }
    func sheet(_ file: String, tile: Int, columns: Int, _ shots: [(String, Float, Float, (Int, Int, Int))]) throws {
        let rows = (shots.count + columns - 1) / columns, w = tile * columns, h = tile * rows, t = texture(tile)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 3, bitsPerPixel: 24)!
        let out = rep.bitmapData!
        for (k, shot) in shots.enumerated() {
            let (mode, level, flare, bg) = shot
            let frame = renderer.still(mode, level: level, flare: flare, pixels: tile, target: t).bytes
            for y in 0..<tile {
                for x in 0..<tile {
                    let i = (y * tile + x) * 4, o = ((k / columns * tile + y) * w + k % columns * tile + x) * 3
                    let keep = 1 - Float(frame[i + 3]) / 255
                    out[o] = UInt8(min(255, Float(frame[i + 2]) + Float(bg.0) * keep + 0.5))
                    out[o + 1] = UInt8(min(255, Float(frame[i + 1]) + Float(bg.1) * keep + 0.5))
                    out[o + 2] = UInt8(min(255, Float(frame[i]) + Float(bg.2) * keep + 0.5))
                }
            }
        }
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
    }
    let dark = (5, 7, 11), pale = (212, 214, 216)
    try sheet(path, tile: 640, columns: 3, [("standby", 0, 0, dark), ("listening", 0.04, 0, dark), ("thinking", 0, 0, dark),
                                            ("speaking", 0.4, 0, dark), ("speaking", 0.9, 0, dark), ("listening", 0.04, 0, pale)])
    let stem = (path as NSString).deletingPathExtension
    try sheet(stem + "-extra.png", tile: 920, columns: 2, [("listening", 0.04, 0, dark), ("listening", 0, 0.7, dark)])
    try sheet(stem + "-rest.png", tile: 920, columns: 3, [("standby", 0, 0, dark), ("standby", 0, 0, pale), ("off", 0, 0, pale)])
    let t = texture(920)
    for _ in 0..<5 { _ = renderer.still("speaking", level: 0.9, pixels: 920, target: t) }
    var total = 0.0, worst = 0.0
    for i in 0..<60 {
        let g = renderer.still("speaking", level: 0.9, pixels: 920, target: t, time: 12 + Float(i) / 60).gpu
        total += g; worst = max(worst, g)
    }
    let wide = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1640, height: 920, mipmapped: false)
    wide.usage = [.renderTarget]
    let broad = device.makeTexture(descriptor: wide)!
    var u = renderer.uniforms(size: .init(width: 820, height: 460), scale: 2, time: 12.3, level: 0.9, flare: 0), sum = 0.0
    for i in 0..<65 {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = broad; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        let buffer = renderer.queue.makeCommandBuffer()!
        renderer.encode(buffer, pass, &u)
        buffer.commit(); buffer.waitUntilCompleted()
        if i >= 5 { sum += buffer.gpuEndTime - buffer.gpuStartTime }
    }
    print(String(format: "gpu 1640x920 (live view shape) mean %.3f ms", sum / 60 * 1000))
    print(String(format: "instances %d  gpu 920x920 mean %.3f ms  worst %.3f ms  (60 frames, one after another)", renderer.count, total / 60 * 1000, worst * 1000))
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

if let at = CommandLine.arguments.firstIndex(of: "--photo"), at + 1 < CommandLine.arguments.count {
    do { try photograph(CommandLine.arguments[at + 1]) } catch { FileHandle.standardError.write("hologram: \(error)\n".data(using: .utf8)!); exit(1) }
    exit(0)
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
do { renderer = try Renderer(metal.device!, metal.colorPixelFormat) } catch { FileHandle.standardError.write("hologram: \(error)\n".data(using: .utf8)!); exit(1) }
metal.delegate = renderer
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
