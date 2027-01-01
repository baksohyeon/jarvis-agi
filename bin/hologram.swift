import AppKit
import Carbon.HIToolbox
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

enum Mode: String { case unset = "", off, waking, standby, listening, hearing, thinking, speaking, deaf }

final class State: ObservableObject {
    @Published var mode = Mode.unset
    @Published var bright = false
    @Published var text = ""
    @Published var card = ""
    @Published var ko = ""
    @Published var approve = ""
    @Published var over = ""
    var ticket = 0
    @Published var muted = false
    @Published var micMuted = false
    @Published var ptt = false
    var holding = false
    var unheard: Bool { micMuted || mode == .deaf }
    @Published var barUp = false
    @Published var barHidden = UserDefaults.standard.bool(forKey: BAR_HIDDEN)
    @Published var typing = false
    @Published var said = 0.0
    @Published var saidFull = 60.0
    var textRect = CGRect.zero
    @Published var cardBelow = false
    @Published var tight = false
    @Published var room = 352.0
    @Published var cardFull = 100.0
    var cardRect = CGRect.zero, askRect = CGRect.zero, barRect = CGRect.zero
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

    var resting: Bool { [.standby, .off, .deaf, .unset].contains(state.mode) }
    func step(_ now: Date) {
        let dt = Float(min(0.1, now.timeIntervalSince(last)))
        last = now
        let mode = state.mode
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&awake, resting ? 0 : 1, 4); ease(&shown, state.level, state.level > shown ? 22 : 8)
        ease(&think, mode == .thinking || mode == .waking ? 1 : 0, 4); ease(&hover, state.hover ? 1 : 0, 10); ease(&seen, mode == .unset ? 0 : 1, 5)
        let want: SIMD3<Float> = mode == .hearing ? .init(0.55, 0.95, 1) : mode == .thinking ? .init(0.3, 0.62, 1) : mode == .off ? .init(0.10, 0.14, 0.17) : .init(0.2, 0.8, 1)
        color += (want - color) * (1 - exp(-5 * dt))
        live(dt, now)
        let since = Float(now.timeIntervalSince(state.flareAt))
        flare = since < 5 ? exp(-since * 1.5) * min(1, since * 12) : 0
        flare = max(flare, arrived < 4 ? 0.2 * exp(-arrived * 1.7) * min(1, arrived * 12) : 0)
        spin += dt * (0.22 + 0.35 * awake + 1.5 * think + 1.6 * shown + 4 * flare)
        inner += dt * (0.12 + 0.18 * awake + 0.7 * think + 0.5 * shown)
        breath += dt * 2.6
        calm += ((mode == .standby ? 1 : 0) - calm) * (1 - exp(-3 * dt))
        dark += ((mode == .off || mode == .deaf ? 1 : 0) - dark) * (1 - exp(-4 * dt))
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

let BAR_HIDDEN = "jarvis.hologram.barHidden"
let WIDTH = 820.0, HEIGHT = 1400.0, ORB = 460.0, NEAR = 178.0, FAR = 236.0, REST: Float = 78, AWAKE: Float = 118, ice = Color(red: 0.72, green: 0.95, blue: 1), gold = Color(red: 1, green: 0.84, blue: 0.55)
func say(_ word: String) { print(word); fflush(stdout); if word.hasPrefix("approve") || word.hasPrefix("deny") { state.approve = "" } }
func history() { if state.card.hasPrefix("## 지난 대화") { state.card = "" } else { say("log") } }
func answer(_ word: String) {
    guard let event = NSApp.currentEvent?.cgEvent, event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return }
    say("\(word) \(state.ticket)")
}

enum Look {
    static let rim = 4.0, frost = 0.76, shade = 0.16
    static let speech = 19.0, large = 17.0, choice = 16.0, chat = 14.5, body = 14.0, small = 13.0, tiny = 12.0, date = 11.5, name = 11.0, icon = 18.0
    static let cardCorner = 24.0, speechCorner = 26.0, keyCorner = 20.0, bubbleCorner = 15.0, fieldCorner = 21.0, statusCorner = 27.0
    static let keyWide = 68.0, keyTall = 54.0, statusWide = 86.0, choiceTall = 46.0, panelWide = 460.0, speechWide = 560.0, inset = 22.0
    static let veil = 0.24
}
var veil: Color { (state.bright ? Color.white : .black).opacity(Look.veil) }
var ink: Color { state.bright ? Color(white: 0.08) : .white }
var glow: Color { state.bright ? Color(red: 0, green: 0.42, blue: 0.6) : Color(red: 0.55, green: 0.92, blue: 1) }

enum Piece: Equatable {
    case turn(mine: Bool, time: String, said: [String], panel: String = ""), note(String), row([String]), title(String), quote(String), code(String), line(String)
}

func pieces(_ text: String) -> [Piece] {
    let history = text.hasPrefix("## 지난 대화")
    var found: [Piece] = [], fenced = false, columns = 0
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("```") { fenced.toggle(); continue }
        if fenced { found.append(.code(raw)); continue }
        if line.isEmpty { continue }
        if line.hasPrefix("|") {
            var cells = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            cells.removeFirst()
            if line.count > 1, line.hasSuffix("|") { cells.removeLast() }
            if !cells.isEmpty, cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }) { continue }
            if columns == 0 { columns = cells.count }
            found.append(.row(cells + Array(repeating: "", count: max(0, columns - cells.count))))
            continue
        }
        columns = 0
        let part = line.dropFirst().split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        if history, line.hasPrefix("@"), part.count == 3 {
            if part[0] == "p", case let .turn(mine, time, said, _) = found.last {
                found[found.count - 1] = .turn(mine: mine, time: time, said: said, panel: part[2].replacingOccurrences(of: "\u{2424}", with: "\n"))
            } else if part[0] == "d" {
                found.append(.note(part[2]))
            } else if part[0] == "n" {
                found.append(.note("\(part[2])  \(part[1])"))
            } else {
                found.append(.turn(mine: part[0] == "me", time: part[1], said: part[2].split(separator: "\t", maxSplits: 1).map(String.init)))
            }
        } else if line.range(of: "^#{1,6} ", options: .regularExpression) != nil {
            found.append(.title(line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))))
        } else if line.hasPrefix("> ") {
            found.append(.quote(String(line.dropFirst(2))))
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            found.append(.line(raw.prefix { $0 == " " } + "·  " + line.dropFirst(2)))
        } else {
            found.append(.line(line))
        }
    }
    return found
}

func tame(_ words: String) -> String {
    let all = Array(words)
    var out = "", code = false
    func word(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
    for (at, c) in all.enumerated() {
        let before = at > 0 ? all[at - 1] : " ", after = at + 1 < all.count ? all[at + 1] : " "
        if c == "`" { code.toggle() }
        if !code, c == "_", before == "_" || after == "_" {
            out += "\\_"
        } else if !code, c == "*", word(before), word(after) {
            out += "\\*"
        } else {
            out.append(c)
        }
    }
    return out
}

struct Card: View {
    let text: String
    @ObservedObject var s = state
    func rich(_ s: String) -> Text {
        Text((try? AttributedString(markdown: tame(s), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
    }
    // English is what was spoken, in the accent colour; Korean under it is its subtitle. Either may quote the other.
    func english(_ words: String) -> Bool {
        words.unicodeScalars.filter { $0.isASCII && $0.properties.isAlphabetic }.count > words.unicodeScalars.filter { ("가"..."힣").contains($0) }.count
    }
    func turn(mine: Bool, time: String, said: [String], panel: String) -> some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            Text("\(mine ? "나" : "자비스")  \(time)").font(.system(size: Look.name, weight: .medium)).foregroundStyle(mine ? ink.opacity(0.6) : glow)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(said.enumerated()), id: \.offset) { at, words in
                    if mine {
                        rich(words).foregroundStyle(ink)
                    } else if english(words) {
                        rich(words).fontWeight(.medium).foregroundStyle(glow)
                    } else {
                        rich(words).foregroundStyle(ink.opacity(at > 0 ? 0.85 : 1))
                    }
                }
                if !panel.isEmpty {
                    Rectangle().fill(ink.opacity(0.3)).frame(height: 0.5).padding(.vertical, 2)
                    blocks(panel)
                }
            }
                .font(.system(size: Look.chat)).lineSpacing(5).textSelection(.enabled).tint(glow)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background((mine ? glow.opacity(0.22) : ink.opacity(0.09)), in: RoundedRectangle(cornerRadius: Look.bubbleCorner, style: .continuous))
        }
        .padding(mine ? .leading : .trailing, 44).padding(.top, 5)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
    // What a reply showed on screen, inside its bubble. Table columns take the width their words need.
    func blocks(_ text: String) -> some View {
        var groups: [[Piece]] = []
        for piece in pieces(text) {
            if case .row = piece, case .row = groups.last?.first { groups[groups.count - 1].append(piece) } else { groups.append([piece]) }
        }
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                if case .row = group[0] { table(group) } else { block(group[0]) }
            }
        }
        .font(.system(size: Look.body))
    }
    func table(_ rows: [Piece]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { at, piece in
                if case let .row(cells) = piece {
                    GridRow {
                        ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                            rich(cell).fontWeight(at == 0 ? .semibold : i == 0 ? .medium : .regular).foregroundStyle(ink)
                        }
                    }
                    if at < rows.count - 1 { Rectangle().fill(ink.opacity(at == 0 ? 0.55 : 0.2)).frame(height: 0.5).gridCellUnsizedAxes(.horizontal) }
                }
            }
        }
    }
    @ViewBuilder func block(_ piece: Piece) -> some View {
        switch piece {
        case let .title(words):
            rich(words).font(.system(size: Look.chat, weight: .semibold))
        case let .quote(words):
            rich(words).foregroundStyle(ink.opacity(0.85)).padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(glow.opacity(0.7)).frame(width: 2) }
        case let .code(words):
            Text(verbatim: words.isEmpty ? " " : words).font(.system(size: Look.small, design: .monospaced))
        case let .line(words):
            rich(words)
        default:
            EmptyView()
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(pieces(text).enumerated()), id: \.offset) { _, piece in
                switch piece {
                case let .turn(mine, time, said, panel):
                    turn(mine: mine, time: time, said: said, panel: panel)
                case let .note(words):
                    Text(words).font(.system(size: Look.date)).foregroundStyle(ink.opacity(0.55))
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 2)
                case let .row(cells):
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                            rich(cell).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(ink).fontWeight(i == 0 ? .medium : .regular)
                        }
                    }
                    Rectangle().fill(ink.opacity(0.3)).frame(height: 0.5)
                case let .title(words):
                    rich(words).font(.system(size: Look.large, weight: .medium))
                case .quote, .code, .line:
                    block(piece)
                }
            }
        }
        .font(.system(size: Look.body)).frame(maxWidth: .infinity, alignment: .leading).padding(Look.inset)
        .modifier(Pane(radius: Look.cardCorner, reading: true))
        .environment(\.colorScheme, .dark)
    }
}

struct Mist: NSViewRepresentable {
    let bright: Bool
    func makeNSView(context: Context) -> NSVisualEffectView { let v = NSVisualEffectView(); v.blendingMode = .behindWindow; v.state = .active; return v }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = bright ? .popover : .hudWindow; v.appearance = NSAppearance(named: bright ? .aqua : .darkAqua) }
}

struct Pane: ViewModifier {
    let radius: Double
    var reading = false
    @ObservedObject var s = state
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let edge = shape.strokeBorder(LinearGradient(colors: [ink.opacity(0.7), ink.opacity(0.12), ink.opacity(0.32)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5).allowsHitTesting(false)
        let written = content.foregroundStyle(ink).shadow(color: (s.bright ? Color.white : .black).opacity(0.55), radius: 1.5)
        let mist = Mist(bright: s.bright).opacity(0.8).mask(shape.inset(by: 16).fill(.black).blur(radius: 12))
        if #available(macOS 26.0, *) {
            if reading {
                let core = shape.inset(by: Look.rim)
                written.background(core.fill((s.bright ? Color.white : .black).opacity(Look.shade))).background(Mist(bright: s.bright).opacity(Look.frost).clipShape(core)).glassEffect(.clear, in: shape)
            } else {
                written.background(mist).glassEffect(.clear, in: shape).overlay(edge)
            }
        } else {
            written.background(.ultraThinMaterial).clipShape(shape).overlay(edge)
        }
    }
}

struct Choice: ButtonStyle {
    let main: Bool
    @ObservedObject var s = state
    @Environment(\.accessibilityReduceMotion) var still
    func makeBody(configuration: Configuration) -> some View {
        let me = main ? "approve" : "deny", lit = s.over == me
        let fill = main ? Color(red: 0, green: 0.42, blue: 0.92).opacity(lit ? 1 : 0.92) : ink.opacity(lit ? 0.24 : 0.14)
        let face = configuration.label.font(.system(size: Look.choice, weight: .semibold)).foregroundStyle(main ? .white : ink).shadow(color: .clear, radius: 0)
            .frame(maxWidth: .infinity).frame(height: Look.choiceTall).background(Capsule().fill(fill)).contentShape(Capsule())
        return Group { if #available(macOS 26.0, *) { face.glassEffect(.clear.interactive(), in: Capsule()) } else { face } }
            .overlay(Capsule().strokeBorder(.white.opacity(main ? 0.45 : 0.3), lineWidth: 0.5).allowsHitTesting(false))
            .scaleEffect(still ? 1 : configuration.isPressed ? 0.97 : lit ? 1.02 : 1)
            .onHover { s.over = $0 ? me : s.over == me ? "" : s.over }
            .animation(.spring(duration: 0.25), value: configuration.isPressed).animation(.easeOut(duration: 0.15), value: lit)
    }
}

struct Key: ButtonStyle {
    let name: String
    @ObservedObject var s = state
    @Environment(\.accessibilityReduceMotion) var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: Look.keyWide, height: Look.keyTall)
            .background(RoundedRectangle(cornerRadius: Look.keyCorner, style: .continuous).fill(ink.opacity(configuration.isPressed ? 0.22 : s.over == name ? 0.12 : 0.001)))
            .background(RoundedRectangle(cornerRadius: Look.keyCorner, style: .continuous).fill(veil))
            .contentShape(RoundedRectangle(cornerRadius: Look.keyCorner, style: .continuous))
            .modifier(Pane(radius: Look.keyCorner))
            .overlay(RoundedRectangle(cornerRadius: Look.keyCorner, style: .continuous).strokeBorder(glow.opacity(s.over == name ? 0.9 : 0), lineWidth: 1).allowsHitTesting(false))
            .scaleEffect(still ? 1 : configuration.isPressed ? 0.94 : s.over == name ? 1.06 : 1)
            .onHover { s.over = $0 ? name : s.over == name ? "" : s.over }
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed).animation(.easeOut(duration: 0.15), value: s.over == name)
    }
}

struct Approval: View {
    @ObservedObject var s = state
    let text: String
    var body: some View {
        let cut = text.range(of: "\n\n"), from = cut.map { String(text[..<$0.lowerBound]) } ?? "Jarvis", ask = cut.map { String(text[$0.upperBound...]) } ?? text
        let tall = min(200, max(80, s.room - 230 - (s.typing ? 56 : 0))), long = s.askFull > tall
        VStack(alignment: .leading, spacing: 14) {
            Text("이대로 할까요, 보스?").font(.system(size: Look.speech, weight: .medium))
            ScrollView {
                Text(ask).font(.system(size: Look.small, design: .monospaced)).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { s.askFull = $0 }
            }
            .frame(height: min(tall, s.askFull)).scrollDisabled(!long).scrollIndicators(.visible)
            .overlay(alignment: .leading) { Rectangle().fill(ink.opacity(0.4)).frame(width: 0.5) }
            if long { Text("아래로 더 있습니다").font(.system(size: Look.tiny, weight: .semibold)).padding(.leading, 12).padding(.top, -8) }
            Text(from).font(.system(size: Look.small)).opacity(0.8).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 10) {
                Button { answer("deny") } label: { Label("거절", systemImage: "xmark") }.buttonStyle(Choice(main: false))
                Button { answer("approve") } label: { Label("승인", systemImage: "checkmark") }.buttonStyle(Choice(main: true))
            }
        }
        .padding(Look.inset).modifier(Pane(radius: Look.cardCorner))
    }
}

struct Words: View {
    @ObservedObject var s = state
    @Environment(\.accessibilityReduceMotion) var still
    // Panels come out of the orb and leave by fading.
    var arrive: AnyTransition {
        still ? .opacity : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)).combined(with: .offset(y: s.tight ? 12 : -12)), removal: .opacity)
    }
    var move: Animation { still ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.85) }
    func tab(_ symbol: String, _ name: String, _ does: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: Look.icon, weight: .semibold)).frame(height: 22).contentTransition(.symbolEffect(.replace))
                Text(name).font(.system(size: Look.name, weight: .semibold))
            }
        }.buttonStyle(Key(name: name)).help(does).accessibilityLabel(does)
    }
    var doing: (String, String) {
        if !s.approve.isEmpty { return ("checkmark.shield", "승인 대기") }
        if s.micMuted && [.standby, .listening, .deaf].contains(s.mode) { return ("mic.slash", "마이크 꺼짐") }
        if s.ptt && [.standby, .listening].contains(s.mode) { return ("hand.tap", "눌러서 말하기") }
        switch s.mode {
        case .hearing, .listening: return ("waveform", "듣는 중")
        case .thinking: return ("ellipsis", "생각 중")
        case .speaking: return ("speaker.wave.3", "말하는 중")
        case .waking: return ("sunrise", "깨는 중")
        case .off: return ("powersleep", "잠듦")
        case .deaf: return ("ear.trianglebadge.exclamationmark", "안 들림")
        default: return ("moon.zzz", "대기 중")
        }
    }
    var bar: some View {
        HStack(spacing: 8) {
            tab("keyboard", "입력", s.typing ? "입력창 닫기" : "글로 말하기") { writing.toggle() }
            tab("clock.arrow.circlepath", "대화", "지난 대화 보기") { history() }
            VStack(spacing: 4) {
                Image(systemName: doing.0).font(.system(size: Look.large, weight: .semibold)).frame(height: 22)
                    .contentTransition(.symbolEffect(.replace)).symbolEffect(.variableColor.iterative, isActive: !still && [.hearing, .listening, .thinking, .speaking].contains(s.mode))
                Text(doing.1).font(.system(size: Look.name, weight: .medium)).contentTransition(.opacity)
            }
            .animation(.easeOut(duration: 0.2), value: doing.1).frame(width: Look.statusWide, height: Look.keyTall).background(Capsule().fill(veil)).modifier(Pane(radius: Look.statusCorner)).accessibilityElement(children: .combine)
            tab(s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", "소리", s.muted ? "소리 켜기" : "소리 끄기") { s.muted.toggle(); say("mute") }
            tab(s.micMuted || s.mode == .off ? "mic.slash.fill" : "mic.fill", "마이크", s.mode == .off ? "깨우기" : s.micMuted ? "마이크 켜기" : s.ptt ? "누르고 있는 동안 말하기" : "마이크 끄기") {
                if s.mode == .off || s.micMuted || !s.ptt { say("mic") }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if s.ptt && !s.micMuted && s.mode != .off { hold(true) } }
                .onEnded { _ in hold(false) })
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.barRect = $0 }
        .offset(x: s.shift, y: s.barUp ? -194 : 194)
    }
    var card: some View {
        ScrollView(.vertical) {
            Card(text: s.card).fixedSize(horizontal: false, vertical: true).frame(width: Look.panelWide)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { s.cardFull = $0 }
                .onTapGesture { s.card = "" }
        }
        .defaultScrollAnchor(s.card.hasPrefix("## 지난 대화") ? .bottom : .top)
        .id(s.card).frame(width: Look.panelWide).frame(maxHeight: min(s.cardFull, max(120, s.room - typed - (s.text.isEmpty ? 0 : s.said + 10)))).clipShape(RoundedRectangle(cornerRadius: Look.cardCorner, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.cardRect = $0 }
        .offset(x: s.shift).transition(arrive)
    }
    var typed: Double { s.typing ? 56 : 0 }
    @ViewBuilder var field: some View {
        if s.typing {
            Color.clear.frame(width: 380, height: 46)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { writing.sit($0) }
                .offset(x: s.shift)
        }
    }
    // English in the accent colour, Korean in ink. Never cut off: what does not fit scrolls.
    @ViewBuilder var subtitle: some View {
        if !s.text.isEmpty {
            let tall = max(120, s.room - typed - (s.card.isEmpty ? 0 : 130))
            ScrollView(.vertical) {
                VStack(spacing: 9) {
                    Text(s.text).font(.system(size: Look.speech, weight: .medium)).foregroundStyle(s.who == "jarvis" ? glow : ink)
                    if !s.ko.isEmpty { Text(s.ko).font(.system(size: Look.large)).foregroundStyle(ink) }
                }
                .lineSpacing(5).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 26).padding(.vertical, 16).frame(maxWidth: Look.speechWide)
                .modifier(Pane(radius: Look.speechCorner, reading: true))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { s.saidFull = $0 }
            }
            .scrollIndicators(s.saidFull > tall ? .visible : .hidden)
            .id(s.text).frame(width: Look.speechWide, height: min(tall, s.saidFull)).clipShape(RoundedRectangle(cornerRadius: Look.speechCorner, style: .continuous))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.textRect = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { s.said = $0 }
            .offset(x: s.wideShift).transition(arrive)
        }
    }
    @ViewBuilder var approval: some View {
        if !s.approve.isEmpty {
            Approval(text: s.approve).frame(width: Look.panelWide).environment(\.colorScheme, .dark)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { s.askRect = $0 }
            .offset(x: s.shift).transition(arrive)
        }
    }
    // Far from the orb to near: card, spoken words, input. A question stands alone.
    @ViewBuilder var side: some View {
        VStack(spacing: 10) {
            if !s.tight { field }
            if !s.approve.isEmpty {
                approval
            } else {
                if s.tight && !s.card.isEmpty { card }
                subtitle
                if !s.tight && !s.card.isEmpty { card }
            }
            if s.tight { field }
        }
    }
    var body: some View {
        let top = s.barUp && !s.barHidden ? FAR : NEAR, bottom = s.barUp || s.barHidden ? NEAR : FAR
        VStack(spacing: 0) {
            VStack { Spacer(minLength: 0); if s.tight { side } }.frame(height: s.room).padding(.top, HEIGHT / 2 - top - s.room)
            Color.clear.frame(height: top + bottom)
            VStack { if !s.tight { side }; Spacer(minLength: 0) }.frame(height: s.room).padding(.bottom, HEIGHT / 2 - bottom - s.room)
        }
        .overlay { if s.mode != .unset && !s.barHidden { bar } }
        .animation(move, value: s.card).animation(move, value: s.approve).animation(move, value: s.text.isEmpty).animation(move, value: s.typing)
    }
}

class LitPanel: NSPanel {
    @objc(_hasActiveAppearance) dynamic func activeLook() -> Bool { true }
    @objc(_hasKeyAppearance) dynamic func keyLook() -> Bool { true }
}
final class Panel: LitPanel {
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
        for (title, word) in [(state.muted ? "소리 켜기" : "소리 끄기", "mute"), (state.mode == .off ? "깨우기" : state.micMuted ? "마이크 켜기" : "마이크 끄기", "mic"), ("음성 감지로 듣기", "voice"), ("눌러서 말하기 (⌃⌥T)", "ptt"), ("글로 말하기", "write"), ("지난 대화 보기", "log"), (state.barHidden ? "단추 막대 보이기" : "단추 막대 숨기기", "bar"), ("-", ""), ("자비스 종료", "quit")] {
            let item = title == "-" ? NSMenuItem.separator() : NSMenuItem(title: title, action: #selector(choose), keyEquivalent: "")
            item.representedObject = word; item.target = self; menu.addItem(item)
            if word == (state.ptt ? "ptt" : "voice") { item.state = .on }
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc func choose(_ item: NSMenuItem) { if let w = item.representedObject as? String { if w == "write" { writing.open(); return }; if w == "bar" { state.barHidden.toggle(); UserDefaults.standard.set(state.barHidden, forKey: BAR_HIDDEN); return }; if w == "mute" { state.muted.toggle() }; if w == "log" { history() } else { say(w) } } }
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
        return !overSphere(p) && (overQuestion(p) || overCard(p) || overText(p) || overBar(p)) ? super.hitTest(point) : nil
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

struct Line2: View {
    @ObservedObject var s = state
    var body: some View {
        HStack { Spacer(); Image(systemName: "return").font(.system(size: Look.small, weight: .medium)).opacity(0.8).padding(.trailing, 18) }
            .frame(width: 372, height: 42).background(RoundedRectangle(cornerRadius: Look.fieldCorner, style: .continuous).fill(veil)).modifier(Pane(radius: Look.fieldCorner))
            .overlay(RoundedRectangle(cornerRadius: Look.fieldCorner, style: .continuous).strokeBorder(glow.opacity(0.8), lineWidth: 1))
    }
}
var headless = false
final class Writing: LitPanel, NSTextFieldDelegate {
    let field = NSTextField(), thumb = NSImageView()
    var pasteboard = NSPasteboard.general
    var folder = NSHomeDirectory() + "/.local/share/jarvis-tts/pasted"
    var picture: Data? {
        didSet {
            thumb.image = picture.flatMap(NSImage.init(data:))
            thumb.isHidden = picture == nil
            field.frame.size.width = picture == nil ? 310 : 266
        }
    }
    override var canBecomeKey: Bool { !headless }
    init() {
        super.init(contentRect: .init(x: 0, y: 0, width: 380, height: 46), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        appearance = NSAppearance(named: .darkAqua)
        let all = NSRect(x: 0, y: 0, width: 380, height: 46), root = NSView(frame: all)
        let glass = NSHostingView(rootView: Line2())
        glass.frame = all
        field.frame = .init(x: 24, y: 11, width: 310, height: 24)
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: Look.large, weight: .medium); field.textColor = .white
        field.cell?.usesSingleLineMode = true; field.cell?.isScrollable = true
        field.delegate = self
        thumb.frame = .init(x: 300, y: 7, width: 32, height: 32)
        thumb.imageScaling = .scaleProportionallyUpOrDown; thumb.isHidden = true
        thumb.setAccessibilityLabel("붙여넣은 이미지")
        root.addSubview(glass); root.addSubview(field); root.addSubview(thumb)
        contentView = root
    }
    func open() {
        dress()
        if !isVisible { alphaValue = 0 }
        state.typing = true
        window.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.insertionPointColor = NSColor(glow)
        editor.selectedRange = .init(location: (editor.string as NSString).length, length: 0)
    }
    var openAtPress = false
    func toggle() {
        let clicked = NSApp.currentEvent?.type == .leftMouseUp
        if clicked ? openAtPress : isVisible { away() } else { open() }
    }
    func dress() {
        field.textColor = state.bright ? NSColor(white: 0.08, alpha: 1) : .white
        (field.currentEditor() as? NSTextView)?.textColor = field.textColor
    }
    func sit(_ slot: CGRect) {
        setFrameOrigin(.init(x: window.frame.minX + slot.minX, y: window.frame.maxY - slot.maxY))
        alphaValue = 1
    }
    func away() { (field.currentEditor() as? NSTextView)?.unmarkText(); state.typing = false; window.removeChildWindow(self); orderOut(nil) }
    override func resignKey() { super.resignKey(); away() }
    var foreign = false
    var begun: Int?
    var byHand: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown, let made = event.cgEvent else { return false }
        return made.getIntegerValueField(.eventSourceUnixProcessID) == 0
    }
    func attach() -> Bool {
        guard pasteboard.string(forType: .string) == nil, let kind = pasteboard.availableType(from: [.png, .tiff]), let data = pasteboard.data(forType: kind),
              let png = kind == .png ? data : NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return false }
        picture = png
        return true
    }
    func keep(_ png: Data) -> String? {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder + "/" + UUID().uuidString + ".png"
        let file = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard file >= 0 else { return nil }
        do { try FileHandle(fileDescriptor: file, closeOnDealloc: true).write(contentsOf: png) } catch { return nil }
        return path
    }
    func send() {
        let path = picture.flatMap(keep)
        if picture != nil && path == nil {
            state.who = "jarvis"; state.text = "이미지를 저장하지 못했습니다"; state.textAt = Date()
            fade(state.textAt, after: 6)
            return
        }
        let words = field.stringValue.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let word = foreign || !byHand ? "foreign " : "type "
        let ticket = begun ?? state.ticket
        field.stringValue = ""
        foreign = false
        begun = nil
        picture = nil
        if words.isEmpty && path == nil { return }
        say("seen \(ticket)")
        if let path { say("image " + path) }
        say(word + words)
    }
    func controlTextDidChange(_ note: Notification) {
        if field.stringValue.isEmpty { foreign = false; begun = nil; return }
        if begun == nil { begun = state.ticket }
        if !byHand { foreign = true }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { textView.unmarkText(); send(); return true }
        if command == #selector(NSResponder.cancelOperation(_:)) { field.stringValue = ""; foreign = false; begun = nil; picture = nil; away(); return true }
        if command == #selector(NSResponder.deleteBackward(_:)), field.stringValue.isEmpty, picture != nil { picture = nil; return true }
        return false
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let edits: [String: Selector] = ["x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSResponder.selectAll(_:))]
        // as the layout types it with command held: a Korean layout ignoring modifiers gives ㅍ for V
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, let key = event.characters(byApplyingModifiers: .command)?.lowercased(), let edit = edits[key] {
            if key == "v" && attach() { return true }
            return NSApp.sendAction(edit, to: nil, from: self)
        }
        return super.performKeyEquivalent(with: event)
    }
}
let writing = Writing()
NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { writing.openAtPress = writing.isVisible; return $0 }
func hold(_ down: Bool) {
    guard down != state.holding else { return }
    state.holding = down
    say(down ? "talk" : "release")
}
func touched() {
    if writing.isVisible { writing.away(); return }
    switch state.mode {
    case .off, .deaf: writing.open()
    case .standby: say("click"); writing.open()
    default: say("click")
    }
}

func center() -> NSPoint { .init(x: window.frame.midX, y: window.frame.midY) }
func overSphere(_ p: NSPoint) -> Bool {
    state.mode != .unset && hypot(p.x - center().x, p.y - center().y) < ([.standby, .off, .deaf].contains(state.mode) ? 100 : 140)
}
func overCard(_ p: NSPoint) -> Bool {
    !state.card.isEmpty && state.approve.isEmpty && inside(state.cardRect, p)
}
// Only a subtitle too long to show at once takes the pointer, for the wheel.
func overText(_ p: NSPoint) -> Bool { !state.text.isEmpty && state.approve.isEmpty && state.saidFull > state.said + 1 && inside(state.textRect, p) }
func overQuestion(_ p: NSPoint) -> Bool { !state.approve.isEmpty && inside(state.askRect, p) }
func overBar(_ p: NSPoint) -> Bool { state.mode != .unset && !state.barHidden && inside(state.barRect, p) }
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
    if let area = screen?.visibleFrame { state.tight = center().y - area.minY < min(NEAR + 490, area.maxY - center().y) }
    if let area = screen?.visibleFrame { state.barUp = center().y - area.minY < 224 }
    if let area = screen?.visibleFrame { state.room = min(HEIGHT / 2, max(320, state.cardBelow ? center().y - area.minY : area.maxY - center().y)) - FAR - 8 }
}
func shine(_ light: Double) {
    let bright = light > (state.bright ? 0.52 : 0.62)
    guard bright != state.bright else { return }
    state.bright = bright; writing.dress()
}
func glance() {
    guard state.mode != .unset else { return }
    shine(NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? 1 : 0)
}
func putAway(_ stamp: Date, after seconds: Double) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        guard state.cardAt == stamp else { return }
        if overCard(NSEvent.mouseLocation) { putAway(stamp, after: 5) } else { state.card = "" }
    }
}
func fade(_ stamp: Date, after seconds: Double) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        guard state.textAt == stamp else { return }
        if overText(NSEvent.mouseLocation) { fade(stamp, after: 5) } else { state.text = "" }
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
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in glance() }
Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
    if NSEvent.pressedMouseButtons != 0 { return }
    let p = NSEvent.mouseLocation
    state.hover = overSphere(p)
    window.ignoresMouseEvents = !(state.hover || overCard(p) || overText(p) || overQuestion(p) || overBar(p))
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
// Carbon hot keys work in every app and need no Accessibility permission.
if ProcessInfo.processInfo.environment["HOLOGRAM_TEST"] == nil {
    var kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var key = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        if key.id == 1 { hold(down) } else if down { say("mic") }
        return noErr
    }, kinds.count, &kinds, nil, nil)
    for (id, code) in [(1, kVK_ANSI_T), (2, kVK_ANSI_M)] {
        var key: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), EventHotKeyID(signature: OSType(0x4A525653), id: UInt32(id)), GetApplicationEventTarget(), 0, &key)
        if status != noErr { FileHandle.standardError.write("hotkey \(id) is not available: \(status)\n".data(using: .utf8)!) }
    }
}
if ProcessInfo.processInfo.environment["HOLOGRAM_TYPE"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { writing.open(); writing.field.stringValue = "내일 오전 회의를 오후로 옮겨 줘" } }
FileHandle.standardError.write("window \(window.windowNumber)\n".data(using: .utf8)!)

DispatchQueue.global().async {
    while let line = readLine() {
        guard let e = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
        DispatchQueue.main.async {
            if e["flare"] != nil { state.flareAt = Date() }
            if e["pass"] != nil { state.passAt = Date() }
            if let w = e["world"] as? [String: Any] { state.look(at: w) }
            if let m = e["mic"] as? [String: Any] {
                state.micMuted = m["muted"] as? Bool ?? false
                state.ptt = m["input"] as? String == "ptt"
                if state.micMuted || !state.ptt { state.holding = false }
            }
            if let v = e["level"] as? Double { state.level = Float(max(0, min(1, v))) }
            if let quiet = e["muted"] as? Bool { state.muted = quiet }
            if let m = (e["mode"] as? String).flatMap(Mode.init(rawValue:)), m != state.mode {
                state.mode = m
                if m == .hearing, writing.isVisible, writing.field.stringValue.isEmpty, writing.picture == nil { writing.away() }
            }
            if let t = e["text"] as? String {
                state.who = e["who"] as? String ?? "jarvis"
                state.text = t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : t
                state.ko = e["ko"] as? String ?? ""
                let stamp = Date()
                state.textAt = stamp
                fade(stamp, after: 6 + Double(t.count + state.ko.count) / 12)
            }
            if let a = e["approve"] as? String { state.approve = a }
            if let n = e["ticket"] as? Int { state.ticket = n }
            if e["approve"] != nil || e["card"] != nil || e["text"] != nil { glance() }
            if let c = e["card"] as? String {
                state.card = c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : c
                let stamp = Date()
                state.cardAt = stamp
                putAway(stamp, after: 20 + Double(c.count) / 10)
            }
        }
    }
    DispatchQueue.main.async { app.terminate(nil) }
}
app.run()
