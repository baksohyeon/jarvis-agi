import AppKit
import MetalKit
import SwiftUI

let shader = """
#include <metal_stdlib>
using namespace metal;
struct U { float4 a, b, c, d; };
struct Line { float4 a, b, c; };
struct V { float4 at [[position]]; float2 uv; float light; float along; float kind; float phase; };

float3 turnY(float3 p, float a) { return float3(p.x * cos(a) + p.z * sin(a), p.y, p.z * cos(a) - p.x * sin(a)); }
float3 turnX(float3 p, float a) { return float3(p.x, p.y * cos(a) - p.z * sin(a), p.y * sin(a) + p.z * cos(a)); }
float3 turnZ(float3 p, float a) { return float3(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a), p.z); }

float3 place(float3 p, constant Line& l, constant U& u) {
    float t = u.a.z, level = u.b.x, flare = u.b.y;
    int kind = int(l.b.w);
    if (kind == 2) {
        float ring = l.c.y, way = fmod(ring, 2.0) < 1 ? 1.0 : -1.0;
        float angle = atan2(p.z, p.x);
        float wave = sin(angle * 5 + t * 6 + ring) * 0.5 + sin(angle * 13 - t * 9 + ring * 2) * 0.5;
        p.xz *= mix(0.86, 1.0, u.a.w) * (1 + level * 0.10 * wave + flare * (0.35 + ring * 0.12));
        p.y *= 1 + level * 7 * (0.35 + 0.65 * fract(l.c.w * 7.3 + t * 2.2));
        p = turnY(p, u.b.w * way * (0.55 + 0.13 * ring) + ring);
        p = turnX(p, 0.35 + ring * 0.83 + 0.16 * sin(t * 0.31 + ring));
        return turnZ(p, ring * 1.27 + 0.12 * sin(t * 0.23 + ring * 2));
    }
    float r = length(p);
    if (kind == 0) {
        p *= 1 + level * 0.28 * sin(r * 9 - t * 8 + l.c.x * 6.28) + flare * 0.7;
        return turnX(turnY(p, u.d.x * 1.3), 0.5 + 0.2 * sin(t * 0.4));
    }
    if (kind == 3) p *= 1 + 0.06 * sin(t * (0.6 + l.c.w) + l.c.x * 6.28) + level * 0.22 * l.c.w + flare * (0.5 + 1.6 * l.c.w);
    else p *= 1 + level * 0.05 * sin(p.y * 9 + t * 7) + flare * 0.25;
    return turnX(turnY(p, -u.d.x * 0.6), 0.28);
}

vertex V lines(uint v [[vertex_id]], uint i [[instance_id]], constant Line* all [[buffer(0)]], constant U& u [[buffer(1)]]) {
    constant Line& l = all[i];
    float3 p = place(l.a.xyz, l, u), q = place(l.b.xyz, l, u);
    float R = u.c.w, eye = 3.7, fp = eye / (eye - p.z), fq = eye / (eye - q.z);
    float2 s = p.xy * fp * R, e = q.xy * fq * R;
    float2 dir = e - s;
    float len = length(dir);
    dir = len > 1e-4 ? dir / len : float2(1, 0);
    float2 side = float2(-dir.y, dir.x);
    float along = v & 1, across = (v >> 1) ? 1 : -1;
    float half_ = l.a.w * mix(fp, fq, along) * mix(0.6, 1.0, u.a.w);
    float2 at = mix(s, e, along) + side * across * half_ + dir * (along * 2 - 1) * half_;
    V o;
    o.at = float4(at / (u.a.xy * 0.5), 0, 1);
    float z = mix(p.z, q.z, along);
    o.uv = float2((along * 2 - 1) * (1 + len * 0.5 / max(half_, 1e-3)), across);
    o.light = l.c.z * mix(0.16, 1.0, smoothstep(-1.2, 1.1, z));
    if (int(l.b.w) == 2) o.light *= mix(0.45, 1.0, u.a.w);
    o.along = along; o.kind = l.b.w; o.phase = l.c.x;
    if (len > 0 ) o.uv.x = (along * 2 - 1) * (1 + 0.5 * len / max(half_, 1e-3));
    return o;
}
fragment float4 lineLight(V in [[stage_in]], constant U& u [[buffer(1)]]) {
    float glow = exp(-in.uv.y * in.uv.y * 4.5);
    float light = in.light;
    if (int(in.kind) == 3) glow = 1;
    if (int(in.kind) == 0 || int(in.kind) == 1) {
        float speed = 0.35 + u.b.z * 1.5 + u.b.x * 1.1;
        float d = fract(u.a.z * speed + in.phase) * 1.6 - 0.3 - in.along;
        light *= 0.5 + 3.2 * exp(-d * d * 60);
    }
    if (int(in.kind) == 3) { float2 q = in.uv; glow = exp(-dot(q, q) * 3.0); }
    float3 color = mix(u.c.rgb, float3(1), saturate(light * 0.32 + u.b.y * 0.5));
    return float4(color * glow * light * (0.75 + u.b.x * 0.7 + u.b.y), 0);
}

struct B { float4 at [[position]]; float2 p; };
vertex B sheet(uint v [[vertex_id]], constant U& u [[buffer(1)]]) {
    float2 c = float2(v & 1, v >> 1) * 2 - 1;
    return { float4(c, 0, 1), c * u.a.xy * 0.5 / u.c.w };
}
float hash(float3 p) { return fract(sin(dot(p, float3(12.99, 78.23, 37.72))) * 43758.55); }
float noise(float3 p) {
    float3 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
    float n = 0;
    for (int k = 0; k < 8; k++) {
        float3 o = float3(k & 1, (k >> 1) & 1, k >> 2);
        float3 w = mix(1 - f, f, o);
        n += hash(i + o) * w.x * w.y * w.z;
    }
    return n;
}
fragment float4 body(B in [[stage_in]], constant U& u [[buffer(1)]]) {
    float r = length(in.p), t = u.a.z, level = u.b.x, flare = u.b.y;
    float3 color = u.c.rgb, light = 0;
    if (r < 1) {
        float deep = sqrt(1 - r * r);
        for (int i = 0; i < 18; i++) {
            float3 p = float3(in.p, mix(-deep, deep, (i + 0.5) / 18));
            float d = length(p);
            float n = noise(turnY(p, u.d.x) * 3.4 + float3(0, -t * 0.35, t * 0.2)) * 0.65 + noise(p * 8 + t * 0.6) * 0.35;
            light += color * pow(saturate(n * 1.5 - 0.55), 2.0) * exp(-d * d * (4.2 - level * 2.0)) * 0.24 * deep;
        }
        light += color * pow(1 - deep, 3.5) * 0.38;
    }
    float beat = 0.5 + 0.5 * sin(t * 1.5), heart = r / (0.17 + 0.10 * level + 0.012 * beat + 0.3 * flare);
    light += float3(0.9, 0.98, 1) * exp(-heart * heart * 1.6) * (0.85 + 0.6 * level) + color * exp(-heart * 0.95) * 0.75;
    light += color * exp(-r * 2.4) * (0.16 + 0.25 * level + flare);
    float shock = (r - flare * 0.0 - (1 - flare) * 1.9) * 9;
    light += float3(0.8, 0.95, 1) * exp(-shock * shock) * flare * 1.4;
    light += color * u.d.y * exp(-pow((r - 1.02) * 26, 2.0)) * 0.7;
    light *= 0.93 + 0.07 * sin(in.at.y * 1.5 + t * 5);
    float edge = max(u.a.x, u.a.y) * 0.5 / u.c.w;
    float dark = 0.80 * (1 - smoothstep(0.55, min(1.75, edge), r));
    return float4(light * mix(0.8, 1.0, u.a.w) * (1 - smoothstep(edge * 0.85, edge, r)), dark);
}
struct Mote { float4 at, color; };
struct M { float4 at [[position]]; float2 uv; float4 color; };
vertex M motes(uint v [[vertex_id]], uint i [[instance_id]], constant Mote* all [[buffer(0)]], constant U& u [[buffer(1)]]) {
    constant Mote& m = all[i];
    float eye = 3.7, f = eye / (eye - m.at.z);
    float2 c = float2(v & 1, v >> 1) * 2 - 1;
    float front = m.at.z < 0 ? smoothstep(0.55, 1.05, length(m.at.xy)) : 1;
    float light = m.color.a * mix(0.12, 1.0, front) * mix(0.55, 1.0, smoothstep(-1.4, 1.0, m.at.z));
    return { float4((m.at.xy * f * u.c.w + c * m.at.w * f) / (u.a.xy * 0.5), 0, 1), c, float4(m.color.rgb, light) };
}
fragment float4 mote(M in [[stage_in]]) {
    float d = length(in.uv), core = exp(-d * d * 26), halo = exp(-d * 4.6) * (1 - smoothstep(0.8, 1.0, d));
    float gold = 1 - smoothstep(0.4, 0.6, in.color.b);
    float3 light = mix(float3(0.9), in.color.rgb, gold) * core + in.color.rgb * (core * (1 - gold) + halo * 0.62);
    return float4(light, min(1.0, core + halo * mix(1.5, 1.0, gold))) * in.color.a;
}
fragment float4 arc(B in [[stage_in]], constant U& u [[buffer(1)]], constant float2& a [[buffer(2)]]) {
    float r = length(in.p), turn = fract(atan2(in.p.x, in.p.y) / 6.2831853 + 1.0), far = (r - 1.64) * u.c.w;
    float line = exp(-far * far * 0.72), soft = exp(-far * far * 0.026) * 0.16;
    float on = 1 - smoothstep(a.x - 0.002, a.x + 0.002, turn), head = exp(-pow((turn - a.x) * 90, 2.0));
    float trail = mix(0.22, 1.0, smoothstep(a.x - 0.45, a.x, turn));
    return float4((float3(0.62, 0.9, 1) * (line + soft) * on * trail + float3(0.95, 1, 1) * head * line * 1.6) * a.y, min(1.0, (line + soft * 3) * on * trail + head * line) * a.y);
}
"""

struct Uniforms { var a = SIMD4<Float>(), b = SIMD4<Float>(), c = SIMD4<Float>(), d = SIMD4<Float>() }
struct Line { var a: SIMD4<Float>, b: SIMD4<Float>, c: SIMD4<Float> }

func anatomy() -> [Line] {
    var seed = SystemRandomNumberGenerator(), all: [Line] = []
    func r(_ a: Float, _ b: Float) -> Float { Float.random(in: a...b, using: &seed) }
    func add(_ p: SIMD3<Float>, _ q: SIMD3<Float>, _ width: Float, _ kind: Float, ring: Float = 0, light: Float) {
        all.append(Line(a: .init(p, width), b: .init(q, kind), c: .init(r(0, 1), ring, light, r(0, 1))))
    }
    func ball(_ radius: Float) -> SIMD3<Float> {
        let y = r(-1, 1), a = r(0, 2 * .pi), s = sqrt(1 - y * y)
        return SIMD3(s * cos(a), y, s * sin(a)) * radius
    }
    let nodes = (0..<300).map { _ in ball(0.16 + 0.52 * pow(r(0, 1), 0.6)) }
    for (i, n) in nodes.enumerated() {
        let near = nodes.enumerated().filter { $0.offset != i }.sorted { simd_distance($0.element, n) < simd_distance($1.element, n) }
        for m in near.prefix(3) { add(n, m.element, 0.75, 0, light: 0.34) }
        add(n, n * 1.001, r(1.4, 2.8), 0, light: 0.8)
        if i % 9 == 0 { add(n * 0.1, n, 0.8, 0, light: 0.42) }
    }
    func on(_ lat: Float, _ lon: Float, _ radius: Float) -> SIMD3<Float> { SIMD3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)) * radius }
    for _ in 0..<210 {
        var lat = asin(r(-0.96, 0.96)), lon = r(0, 2 * .pi), level = r(0, 1) < 0.7
        let radius: Float = r(0, 1) < 0.65 ? 1.0 : 0.9, light = r(0.18, 0.62)
        for _ in 0..<Int.random(in: 3...7) {
            let turn = r(0.05, 0.26) * (r(0, 1) < 0.5 ? -1 : 1), steps = 3
            for _ in 0..<steps {
                let from = on(lat, lon, radius)
                if level { lon += turn / Float(steps) / max(0.3, cos(lat)) } else { lat = max(-1.45, min(1.45, lat + turn / Float(steps))) }
                add(from, on(lat, lon, radius), 0.8, 1, light: light)
            }
            level.toggle()
        }
        add(on(lat, lon, radius), on(lat, lon, radius) * 1.001, 2.4, 1, light: 0.9)
    }
    for ring in 0..<7 {
        let radius = 1.16 + 0.062 * Float(ring), n = 150 + ring * 14, gapAt = r(0, 6.28), gap = r(0.6, 2.2)
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi
            if fmod(a - gapAt + 4 * .pi, 2 * .pi) < gap { continue }
            let p = SIMD3(cos(a) * radius, 0, sin(a) * radius)
            let b = a + 2 * .pi / Float(n) * (i % 5 == 0 ? 0.35 : 0.8)
            if (i / 9 + ring) % 3 != 0 { add(p, SIMD3(cos(b) * radius, 0, sin(b) * radius), 0.8, 2, ring: Float(ring), light: 0.55) }
            if ring % 2 == 0 && i % 2 == 0 {
                let h = r(0.004, 0.026)
                add(p - SIMD3(0, h, 0), p + SIMD3(0, h, 0), 0.8, 2, ring: Float(ring), light: 0.6)
            }
        }
    }
    for _ in 0..<5200 { let p = ball(r(0.72, 1.45)); add(p, p * 1.0005, r(0.6, 1.25), 3, light: r(0.12, 0.7)) }
    return all
}

enum Work: String, CaseIterable { case working, watching, blocked, resident, serving }
struct Mote { var at: SIMD4<Float>, color: SIMD4<Float> }
let HOUR: TimeInterval = 3600, MOTES = 1200, TRAIL = 40

func chance(_ seed: UInt32, _ n: UInt32) -> Float {
    var x = seed &+ n &* 0x9E37_79B9
    x = (x ^ (x >> 16)) &* 0x45D9_F3B5; x = (x ^ (x >> 16)) &* 0x45D9_F3B5
    return Float((x ^ (x >> 16)) & 0xFFFF) / 65535
}

struct Body {
    let seed: UInt32
    var work: Work, gone = false
    var phase: Float, light: Float = 0, faint: Float = 0, wait: Float = 0, slot: Float = 0, busy: Float = 0, dive: Float = 0

    init(_ seed: UInt32, _ work: Work) { self.seed = seed; self.work = work; phase = chance(seed, 1) * 6.283 }
    var star: Bool { work == .resident || work == .serving }
    var over: Bool { gone && (star ? light < 0.01 : dive >= 1) }

    mutating func pass(_ dt: Float, _ place: Float) {
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&light, gone && star ? 0 : 1, 2)
        ease(&faint, work == .watching ? 1 : 0, 1.5); ease(&wait, work == .blocked && !gone ? 1 : 0, 2.2); ease(&busy, work == .serving ? 1 : 0, 3)
        if wait < 0.05 { slot = place } else { ease(&slot, place, 2) }
        if gone { dive = min(1, dive + dt / 1.5) }
        phase += dt * speed * (1 + 3 * dive)
    }
    var speed: Float { (chance(seed, 2) < 0.5 ? -1 : 1) * (0.6 + 0.5 * chance(seed, 3)) * (1 - 0.6 * faint) }

    func orbit(_ a: Float) -> SIMD3<Float> {
        let pull = dive * dive * (3 - 2 * dive), radius = (1.2 + 0.3 * chance(seed, 4)) * (1 - pull)
        let tilt = (chance(seed, 5) - 0.5) * 2.2, lean = (chance(seed, 6) - 0.5) * 2.2
        let x = cos(a) * radius, y = -sin(a) * sin(tilt) * radius, z = sin(a) * cos(tilt) * radius
        let round = SIMD3(x * cos(lean) - y * sin(lean), x * sin(lean) + y * cos(lean), z)
        return round * (1 - wait) + SIMD3(sin(slot) * 1.23, cos(slot) * 1.23, 0.62) * wait
    }

    func motes(_ time: Float, _ spin: Float, _ dim: Float) -> [Mote] {
        if star {
            let lon = chance(seed, 7) * 6.283 + spin, up = (chance(seed, 8) - 0.5) * 1.3, flat = (1 - up * up).squareRoot()
            let blink = busy * (0.6 + 0.4 * sin(time * 5 + phase))
            return [Mote(at: .init(sin(lon) * flat, up, cos(lon) * flat, 6 + 7 * blink), color: .init(0.75, 0.93, 1, dim * light * (0.65 + 0.6 * blink)))]
        }
        let blue = SIMD3<Float>(0.35, 0.86, 1), gold = SIMD3<Float>(1, 0.77, 0.28), beat = 0.72 + 0.28 * sin(time * 2.4)
        let color = blue * (1 - wait) + gold * wait, power = dim * light * (1 - 0.6 * faint) * (1 - 0.9 * max(0, dive * 5 - 4))
        let step = 0.017 * speed * (1 + 1.5 * dive), tail = wait > 0.97 ? 1 : TRAIL
        return (0..<tail).map { i in
            let k = 1 - Float(i) / Float(TRAIL), head = i == 0
            return Mote(at: .init(orbit(phase - Float(i) * step), head ? 10 - 2 * faint + 10 * wait * beat : 3.4 * k + 1),
                        color: .init(color, power * (head ? 1 + 0.2 * wait : 0.36 * k * k * (1 - wait) * (1 - 0.5 * faint))))
        }
    }
}

final class State: ObservableObject {
    @Published var mode = ""
    @Published var text = ""
    @Published var card = ""
    @Published var ko = ""
    @Published var approve = ""
    @Published var over = ""
    var ticket = 0
    var muted = false
    @Published var cardBelow = false
    @Published var tight = false
    @Published var room = 352.0
    @Published var cardFull = 100.0
    var cardRect = CGRect.zero, askRect = CGRect.zero
    @Published var shift = 0.0
    @Published var wideShift = 0.0
    @Published var askFull = 40.0
    var who = "jarvis", textAt = Date.distantPast, cardAt = Date.distantPast, flareAt = Date.distantPast, passAt = Date.distantPast
    var level: Float = 0, hover = false
    var works: [UInt32: Work] = [:], meeting = 0.0

    func look(at world: [String: Any]) {
        works = [:]
        for work in Work.allCases { for seed in (world[work.rawValue] as? [Int] ?? []).prefix(16) { works[UInt32(truncatingIfNeeded: seed)] = work } }
        meeting = world["meeting"] as? Double ?? 0
    }
}
let state = State()

final class Renderer: NSObject, MTKViewDelegate {
    let queue: MTLCommandQueue, bodyLook: MTLRenderPipelineState, lineLook: MTLRenderPipelineState, moteLook: MTLRenderPipelineState, arcLook: MTLRenderPipelineState, parts: MTLBuffer, skies: [MTLBuffer], count: Int
    let began = Date()
    var last = Date(), awake: Float = 0, shown: Float = 0, think: Float = 0, breath: Float = 0, calm: Float = 0, spin: Float = 0, inner: Float = 0, hover: Float = 0
    var color = SIMD3<Float>(0.25, 0.8, 1), seen: Float = 0, frames = 0
    var flare: Float = 0, dark: Float = 0, bodies: [Body] = [], tide: Float = 0, load: Float = 0, loadAt = Date.distantPast, arrived: Float = 99, ring: Float = 0, full: Float = 0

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
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
            return try device.makeRenderPipelineState(descriptor: d)
        }
        queue = device.makeCommandQueue()!
        bodyLook = try look("sheet", "body")
        lineLook = try look("lines", "lineLight")
        let lines = anatomy()
        moteLook = try look("motes", "mote"); arcLook = try look("sheet", "arc")
        skies = (0..<3).map { _ in device.makeBuffer(length: MOTES * MemoryLayout<Mote>.stride)! }
        count = lines.count
        parts = device.makeBuffer(bytes: lines, length: count * MemoryLayout<Line>.stride)!
    }

    func live(_ dt: Float, _ now: Date) {
        for i in bodies.indices {
            if let work = state.works[bodies[i].seed], !bodies[i].gone, bodies[i].star == (work == .resident || work == .serving) { bodies[i].work = work } else { bodies[i].gone = true }
        }
        let known = Set(bodies.map(\.seed))
        for (seed, work) in state.works.sorted(by: { $0.key < $1.key }) where !known.contains(seed) { bodies.append(Body(seed, work)) }
        var waiting: Float = 0
        for i in bodies.indices {
            bodies[i].pass(dt, 0.9 + 0.36 * waiting)
            if bodies[i].work == .blocked && !bodies[i].gone { waiting += 1 }
            if bodies[i].over && !bodies[i].star { arrived = 0 }
        }
        bodies.removeAll(where: \.over)
        arrived += dt
        if now.timeIntervalSince(loadAt) > 5 {
            var loads = [0.0, 0, 0]; getloadavg(&loads, 3)
            load = Float(min(1, loads[0] / Double(ProcessInfo.processInfo.activeProcessorCount))); loadAt = now
        }
        tide += dt * (0.9 + 1.5 * load)
        let left = state.meeting - now.timeIntervalSince1970, near = left > 0 && left < HOUR
        ring += ((near ? 1 : 0) - ring) * (1 - exp(-1.5 * dt))
        if near { full = Float(1 - left / HOUR) }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = Date()
        step(now)
        guard seen > 0.01, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let buffer = queue.makeCommandBuffer() else { return }
        paint(pass, buffer, view.bounds.size, Float(view.drawableSize.width / view.bounds.width), now)
        buffer.present(drawable)
        buffer.commit()
        view.preferredFramesPerSecond = resting && !state.hover ? 30 : 60
    }

    var resting: Bool { ["standby", "off", "deaf", ""].contains(state.mode) }
    func step(_ now: Date) {
        let dt = Float(min(0.1, now.timeIntervalSince(last)))
        last = now
        let mode = state.mode
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&awake, resting ? 0 : 1, 4); ease(&shown, state.level, state.level > shown ? 22 : 8)
        ease(&think, mode == "thinking" || mode == "waking" ? 1 : 0, 4); ease(&hover, state.hover ? 1 : 0, 10); ease(&seen, mode.isEmpty ? 0 : 1, 5)
        let want: SIMD3<Float> = mode == "hearing" ? .init(0.55, 0.95, 1) : mode == "thinking" ? .init(0.3, 0.62, 1) : mode == "off" || mode == "deaf" ? .init(0.10, 0.14, 0.17) : .init(0.2, 0.8, 1)
        color += (want - color) * (1 - exp(-5 * dt))
        live(dt, now)
        let since = Float(now.timeIntervalSince(state.flareAt))
        flare = since < 5 ? exp(-since * 1.5) * min(1, since * 12) : 0
        flare = max(flare, arrived < 4 ? 0.2 * exp(-arrived * 1.7) * min(1, arrived * 12) : 0)
        spin += dt * (0.22 + 0.35 * awake + 1.5 * think + 1.6 * shown + 4 * flare)
        inner += dt * (0.12 + 0.18 * awake + 0.7 * think + 0.5 * shown)
        breath += dt * 2.6
        calm += ((mode == "standby" ? 1 : 0) - calm) * (1 - exp(-3 * dt))
        dark += ((mode == "off" || mode == "deaf" ? 1 : 0) - dark) * (1 - exp(-4 * dt))
    }

    func paint(_ pass: MTLRenderPassDescriptor, _ buffer: MTLCommandBuffer, _ size: CGSize, _ scale: Float, _ now: Date) {
        guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = Uniforms()
        u.a = .init(Float(size.width), Float(size.height), Float(now.timeIntervalSince(began)), awake)
        u.b = .init(shown * (resting ? 0.3 : 1), flare, think, spin)
        let gone = Float(now.timeIntervalSince(state.passAt)), away = gone < 1.6 ? sin(.pi * gone / 1.6) : 0
        let swell = think * sin(breath) + 0.7 * calm * sin(tide)
        u.c = .init(color * (seen * (1 - 0.8 * away) * (1 + 0.45 * swell)), (REST + (AWAKE - REST) * awake) * (0.85 + 0.15 * seen) * (1 - 0.12 * away) * (1 + 0.035 * swell))
        u.d = .init(inner, hover, scale, 0)
        e.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        e.setRenderPipelineState(bodyLook)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        e.setRenderPipelineState(lineLook)
        e.setVertexBuffer(parts, offset: 0, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        let dim = seen * (1 - 0.8 * away) * (1 - 0.8 * dark) * (1 - 0.35 * awake)
        if ring > 0.01 {
            var arc = SIMD2<Float>(full, 0.75 * ring * dim)
            e.setRenderPipelineState(arcLook)
            e.setFragmentBytes(&arc, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        let motes = bodies.flatMap { $0.motes(u.a.z, spin, dim) }.prefix(MOTES)
        if !motes.isEmpty {
            let sky = skies[frames % skies.count]
            motes.withUnsafeBytes { sky.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            e.setRenderPipelineState(moteLook)
            e.setVertexBuffer(sky, offset: 0, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: motes.count)
        }
        e.endEncoding()
        frames += 1
    }
}

let WIDTH = 820.0, HEIGHT = 1400.0, ORB = 460.0, REST: Float = 78, AWAKE: Float = 118, ice = Color(red: 0.72, green: 0.95, blue: 1), gold = Color(red: 1, green: 0.84, blue: 0.55)
func say(_ word: String) { print(word); fflush(stdout); if word.hasPrefix("approve") || word.hasPrefix("deny") { state.approve = "" } }
func answer(_ word: String) {
    guard let event = NSApp.currentEvent?.cgEvent, event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return }
    say("\(word) \(state.ticket)")
}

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
        .modifier(Pane(radius: 26, dim: 0.34))
        .environment(\.colorScheme, .dark)
    }
}

struct Pane: ViewModifier {
    let radius: Double, dim: Double
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(.white.opacity(0.1)), in: shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.06), .white.opacity(0.06), .white.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.7).allowsHitTesting(false))
        } else {
            content.background(.black.opacity(dim)).background(.ultraThinMaterial).clipShape(shape).overlay(shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

struct Choice: ButtonStyle {
    let main: Bool
    @ObservedObject var s = state
    func makeBody(configuration: Configuration) -> some View {
        let me = main ? "approve" : "deny", lit = s.over == me
        return configuration.label.font(.system(size: 15, weight: main ? .semibold : .medium)).foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 44)
            .background(Capsule().fill(main ? Color(red: 0.05, green: 0.56, blue: 0.86).opacity(lit ? 1 : 0.9) : .white.opacity(lit ? 0.24 : 0.15)))
            .scaleEffect(configuration.isPressed ? 0.96 : 1).contentShape(Capsule())
            .onHover { s.over = $0 ? me : s.over == me ? "" : s.over }
            .animation(.spring(duration: 0.25), value: configuration.isPressed).animation(.easeOut(duration: 0.15), value: lit)
    }
}

struct Approval: View {
    @ObservedObject var s = state
    let text: String
    var body: some View {
        let cut = text.range(of: "\n\n"), from = cut.map { String(text[..<$0.lowerBound]) } ?? "Jarvis", ask = cut.map { String(text[$0.upperBound...]) } ?? text
        let long = s.askFull > 200
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text("이대로 할까요, 보스?").font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                Text(from).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).truncationMode(.middle)
            }.padding(.horizontal, 6)
            ScrollView {
                Text(ask).font(.system(size: 12, design: .monospaced)).lineSpacing(4).foregroundStyle(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { s.askFull = $0 }
            }
            .frame(height: min(200, s.askFull)).scrollDisabled(!long)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: long ? 0.84 : 1), .init(color: .black.opacity(long ? 0.12 : 1), location: 1)], startPoint: .top, endPoint: .bottom))
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.16)))
            HStack(spacing: 10) {
                Button("거절") { answer("deny") }.buttonStyle(Choice(main: false))
                Button("승인") { answer("approve") }.buttonStyle(Choice(main: true))
            }
        }
        .padding(18).modifier(Pane(radius: 34, dim: 0.34))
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
        .id(s.card).frame(width: 460).frame(maxHeight: s.cardFull).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.cardRect = $0 }
        .offset(x: s.shift).transition(.scale(scale: 0.86).combined(with: .opacity))
    }
    @ViewBuilder var words: some View {
        if s.tight { subtitle; approval } else { approval; subtitle }
    }
    @ViewBuilder var subtitle: some View {
        if !s.text.isEmpty {
            VStack(spacing: 5) {
                Text(s.text).font(.system(size: 21, weight: .medium)).foregroundStyle(s.who == "you" ? .white : ice)
                if !s.ko.isEmpty { Text(s.ko).font(.system(size: 21)).foregroundStyle(.white.opacity(0.95)) }
            }
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            .lineLimit(5).multilineTextAlignment(.center)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .modifier(Pane(radius: 26, dim: 0.34))
                .frame(maxWidth: 560).offset(x: s.wideShift).transition(.opacity)
        }
    }
    @ViewBuilder var approval: some View {
        if !s.approve.isEmpty {
            Approval(text: s.approve).frame(width: 460).environment(\.colorScheme, .dark)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.askRect = $0 }
            .offset(x: s.shift)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack { Spacer(minLength: 0); if !s.card.isEmpty && !s.cardBelow { card }; if s.tight { VStack(spacing: 10) { words }.padding(.top, 10) } }.frame(height: s.room).padding(.top, HEIGHT / 2 - 178 - s.room)
            Color.clear.frame(height: 356)
            VStack(spacing: 10) {
                if !s.tight { words }
                if !s.card.isEmpty && s.cardBelow { card }
                Spacer(minLength: 0)
            }.frame(height: s.room).padding(.bottom, HEIGHT / 2 - 178 - s.room)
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
        for (title, word) in [(state.muted ? "소리 켜기" : "소리 끄기", "mute"), (state.mode == "off" ? "마이크 켜기" : "마이크 끄기", "mic"), ("글로 말하기", "write"), ("지난 대화 보기", "log"), ("바탕화면 켜기/끄기", "home"), ("-", ""), ("자비스 종료", "quit")] {
            let item = title == "-" ? NSMenuItem.separator() : NSMenuItem(title: title, action: #selector(choose), keyEquivalent: "")
            item.representedObject = word; item.target = self; menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc func choose(_ item: NSMenuItem) { if let w = item.representedObject as? String { if w == "write" { writing.open(); return }; if w == "mute" { state.muted.toggle() }; say(w) } }
    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        if moved { remember() } else if overSphere(NSEvent.mouseLocation) { touched() } else { state.card = "" }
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
let metal = MTKView(frame: .init(x: (WIDTH - ORB) / 2, y: (HEIGHT - ORB) / 2, width: ORB, height: ORB), device: MTLCreateSystemDefaultDevice())
metal.colorPixelFormat = .bgra8Unorm
metal.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
metal.layer?.isOpaque = false
let renderer: Renderer
do { renderer = try Renderer(metal) } catch { FileHandle.standardError.write("hologram: \(error)\n".data(using: .utf8)!); exit(1) }
metal.delegate = renderer
final class Glass: NSHostingView<Words> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = window!.convertPoint(toScreen: point)
        return !overSphere(p) && (overQuestion(p) || overCard(p)) ? super.hitTest(point) : nil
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

final class Writing: NSPanel, NSTextFieldDelegate {
    let field = NSTextField()
    override var canBecomeKey: Bool { true }
    init() {
        super.init(contentRect: .init(x: 0, y: 0, width: 380, height: 46), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        appearance = NSAppearance(named: .darkAqua)
        let all = NSRect(x: 0, y: 0, width: 380, height: 46), root = NSView(frame: all)
        let glass = NSHostingView(rootView: Color.clear.frame(width: 372, height: 42).modifier(Pane(radius: 21, dim: 0.34)))
        glass.frame = all
        field.frame = .init(x: 24, y: 11, width: 332, height: 24)
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: 17, weight: .medium); field.textColor = .white
        field.cell?.usesSingleLineMode = true; field.cell?.isScrollable = true
        field.delegate = self
        root.addSubview(glass); root.addSubview(field)
        contentView = root
    }
    func open() {
        let area = window.screen?.visibleFrame ?? .infinite
        let middle = NSPoint(x: window.frame.midX, y: window.frame.midY), y = middle.y + (state.tight ? -176 : 130)
        setFrameOrigin(.init(x: min(max(middle.x - 190, area.minX + 8), area.maxX - 388), y: min(max(y, area.minY + 8), area.maxY - 54)))
        window.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
    }
    func away() { window.removeChildWindow(self); orderOut(nil) }
    override func resignKey() { super.resignKey(); away() }
    func send() {
        let words = field.stringValue.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        field.stringValue = ""
        if !words.isEmpty { say("type " + words) }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { textView.unmarkText(); send(); return true }
        if command == #selector(NSResponder.cancelOperation(_:)) { field.stringValue = ""; away(); return true }
        return false
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let edits: [String: Selector] = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSResponder.selectAll(_:))]
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let key = event.charactersIgnoringModifiers, let edit = edits[key] {
            return NSApp.sendAction(edit, to: nil, from: self)
        }
        return super.performKeyEquivalent(with: event)
    }
}
let writing = Writing()
func touched() {
    if writing.isVisible { writing.away(); return }
    switch state.mode {
    case "off", "deaf": writing.open()
    case "standby": say("click"); writing.open()
    default: say("click")
    }
}

func center() -> NSPoint { .init(x: window.frame.midX, y: window.frame.midY) }
func overSphere(_ p: NSPoint) -> Bool {
    !state.mode.isEmpty && hypot(p.x - center().x, p.y - center().y) < (["standby", "off", "deaf"].contains(state.mode) ? 100 : 140)
}
func overCard(_ p: NSPoint) -> Bool {
    !state.card.isEmpty && inside(state.cardRect, p)
}
func overQuestion(_ p: NSPoint) -> Bool { !state.approve.isEmpty && inside(state.askRect, p) }
func inside(_ r: CGRect, _ p: NSPoint) -> Bool { r.contains(.init(x: p.x - window.frame.minX, y: window.frame.maxY - p.y)) }
func away(_ r: NSRect) -> Double { hypot(center().x - min(max(center().x, r.minX), r.maxX), center().y - min(max(center().y, r.minY), r.maxY)) }
func moveTo(_ p: NSPoint) { window.setFrameOrigin(.init(x: p.x - WIDTH / 2, y: p.y - HEIGHT / 2)); settle() }
func settle() {
    let screen = NSScreen.screens.min { away($0.frame) < away($1.frame) }
    state.cardBelow = center().y > (screen?.frame.midY ?? 0)
    if let area = screen?.visibleFrame {
        func inward(_ half: Double) -> Double {
            let room = WIDTH / 2 - half
            return min(room, max(-room, max(area.minX + half - center().x, min(0, area.maxX - half - center().x))))
        }
        state.shift = inward(238); state.wideShift = inward(288)
    }
    if let area = screen?.visibleFrame { state.tight = center().y - area.minY < min(178 + 490, area.maxY - center().y) }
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
    guard let area = NSScreen.screens.first?.visibleFrame else { return }
    moveTo(.init(x: area.maxX - 210, y: area.minY + 235))
}
place()
NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in place() }
var ownClock: Timer?
let heartbeat = Timer(timeInterval: 0.25, repeats: true) { _ in
    guard ownClock == nil, Date().timeIntervalSince(renderer.last) > 0.5 else { return }
    FileHandle.standardError.write("the display stopped asking for frames, drawing by an own clock\n".data(using: .utf8)!)
    metal.isPaused = true
    metal.enableSetNeedsDisplay = false
    let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in metal.draw() }
    RunLoop.main.add(clock, forMode: .common)
    ownClock = clock
}
RunLoop.main.add(heartbeat, forMode: .common)
Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
    if NSEvent.pressedMouseButtons != 0 { return }
    let p = NSEvent.mouseLocation
    state.hover = overSphere(p)
    window.ignoresMouseEvents = !(state.hover || overCard(p) || overQuestion(p))
}
if ProcessInfo.processInfo.environment["HOLOGRAM_STALL"] != nil {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { metal.isPaused = true }
    for t in [1.2, 3.2] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { FileHandle.standardError.write("frames at \(t) s: \(renderer.frames)\n".data(using: .utf8)!) } }
}
if ProcessInfo.processInfo.environment["HOLOGRAM_TEST"] != nil {
    window.level = .init(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        for (name, r) in [("ask", state.askRect), ("card", state.cardRect)] {
            let x = window.frame.minX + r.minX, y = window.frame.maxY - r.maxY
            FileHandle.standardError.write("\(name) on screen x \(Int(x))...\(Int(x + r.width)) y \(Int(y))...\(Int(y + r.height)) shift \(Int(state.shift)) tight \(state.tight)\n".data(using: .utf8)!)
        }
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
            if e["pass"] != nil { state.passAt = Date() }
            if let w = e["world"] as? [String: Any] { state.look(at: w) }
            if let v = e["level"] as? Double { state.level = Float(max(0, min(1, v))) }
            if let m = e["mode"] as? String, m != state.mode {
                state.mode = m
                if m == "hearing", writing.isVisible, writing.field.stringValue.isEmpty { writing.away() }
            }
            if let t = e["text"] as? String {
                state.who = e["who"] as? String ?? "jarvis"
                state.text = t
                state.ko = e["ko"] as? String ?? ""
                let stamp = Date()
                state.textAt = stamp
                DispatchQueue.main.asyncAfter(deadline: .now() + 6 + Double(t.count) / 12) { if state.textAt == stamp { state.text = "" } }
            }
            if let a = e["approve"] as? String { state.approve = a }
            if let n = e["ticket"] as? Int { state.ticket = n }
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
