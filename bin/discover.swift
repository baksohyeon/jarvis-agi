// {"show": "discover"}: a fair-ground diorama hides an atomic pattern. Hands take it apart one part at a time
// until only the pattern is left, which rises, surrounds the viewer and locks into a new element.
import AppKit
import SceneKit
import SwiftUI

// MARK: - Hands to cursors (no drawing, no camera: everything is passed in)

/// One seen hand: a knuckle that stays still while the fingers close (0..1, mirrored, y up), and thumb-index gap over hand size.
struct PinchHand { var at: SIMD2<Float>; var ratio: Float }

struct Cursor {
    var id: Int, at: SIMD2<Float>, down = false, pressed = false, released = false, velocity = SIMD2<Float>()
}

/// Relative cursors: slow hands move them finely, fast hands far. One-Euro filtered, pinch with two thresholds.
struct Pointing {
    struct Slot {
        var raw = SIMD2<Float>(), smooth = SIMD2<Float>(), slope = SIMD2<Float>(), cursor = SIMD2<Float>()
        var live = false, used = false, down = false, closing = 0, opening = 0, seen = -1e9
        var trail: [(Double, SIMD2<Float>)] = []
    }
    var slots = [Slot(), Slot()], last = -1e9
    static let enter: Float = 0.38, leave: Float = 0.6, slow: Float = 0.55, fast: Float = 2.6

    static func gain(_ speed: Float) -> Float {
        let k = max(0, min(1, (speed - 0.06) / 0.8))
        return slow + (fast - slow) * k * k * (3 - 2 * k)
    }

    mutating func step(_ hands: [PinchHand], _ now: Double, _ screen: SIMD2<Float>) -> [Cursor] {
        let dt = Float(max(1.0 / 120, min(0.2, now - last)))
        last = now
        var taken = [false, false], out: [Cursor] = []
        for hand in hands.prefix(2) {
            var pick = -1, best: Float = 0.35
            for i in 0..<2 where !taken[i] && slots[i].live && simd_distance(slots[i].raw, hand.at) < best { best = simd_distance(slots[i].raw, hand.at); pick = i }
            if pick < 0 { pick = (0..<2).first { !taken[$0] && !slots[$0].live } ?? (0..<2).first { !taken[$0] }! }
            taken[pick] = true
            var s = slots[pick], c = Cursor(id: pick, at: .zero)
            if !s.live || now - s.seen > 0.3 {
                // a hand that comes back keeps its cursor, so lifting the hand out and in works like lifting a mouse
                if !s.used { s.cursor = simd_clamp((hand.at - 0.5) * 1.4 + 0.5, .zero, .one) * screen; s.used = true }
                s.smooth = hand.at; s.slope = .zero; s.live = true; s.trail = []; s.closing = 0; s.opening = 0
            }
            s.raw = hand.at; s.seen = now
            let change = (hand.at - s.smooth) / dt
            s.slope += (change - s.slope) * (1 / (1 + 1 / (2 * .pi * 1.0 * dt)))
            let cut = 1.1 + 9 * simd_length(s.slope)
            let before = s.smooth
            s.smooth += (hand.at - s.smooth) * (1 / (1 + 1 / (2 * .pi * cut * dt)))
            let move = s.smooth - before
            s.cursor = simd_clamp(s.cursor + move * Self.gain(simd_length(move) / dt) * screen, .zero, screen)
            s.closing = hand.ratio < Self.enter ? s.closing + 1 : 0
            s.opening = hand.ratio > Self.leave ? s.opening + 1 : 0
            if !s.down && s.closing >= 2 { s.down = true; c.pressed = true; s.trail = [] }
            // the throw speed is read while still pinched, not while the fingers open
            if s.opening == 0 { s.trail.append((now, s.cursor)); s.trail.removeAll { now - $0.0 > 0.14 } }
            if s.down && s.opening >= 2 {
                s.down = false; c.released = true
                if let a = s.trail.first, let b = s.trail.last, b.0 - a.0 > 0.02 { c.velocity = (b.1 - a.1) / Float(b.0 - a.0) }
            }
            c.at = s.cursor; c.down = s.down
            slots[pick] = s; out.append(c)
        }
        for i in 0..<2 where !taken[i] && slots[i].live {
            // a short dropout holds the grip; a longer one lets go without throwing
            if now - slots[i].seen > 0.3 {
                if slots[i].down { out.append(Cursor(id: i, at: slots[i].cursor, released: true)) }
                slots[i].live = false; slots[i].down = false
            } else { out.append(Cursor(id: i, at: slots[i].cursor, down: slots[i].down)) }
        }
        return out.sorted { $0.id < $1.id }
    }
}

// MARK: - What the screen shows on top of the 3D

final class DiscoveryState: ObservableObject {
    struct Mark: Identifiable { let id: Int; var at: CGPoint; var down: Bool; var target: CGPoint?; var name: String }
    @Published var on = false
    @Published var marks: [Mark] = []
    @Published var removed = 0
    @Published var needed = 1
    @Published var note = ""
    @Published var reveal = 0.0
    @Published var flash = 0.0
}
let found = DiscoveryState()

struct DiscoveryHUD: View {
    @ObservedObject var d = found
    @ObservedObject var i = info
    let blue = Color(nsColor: ice), gold = Color(nsColor: warm)
    static func resetBox(_ size: CGSize) -> CGRect { CGRect(x: size.width - 250, y: size.height - 120, width: 190, height: 64) }
    var body: some View {
        GeometryReader { g in
            if d.on {
                ZStack(alignment: .topLeading) {
                    Color.white.opacity(d.flash * 0.35)
                    if d.reveal < 0.02 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("새벽 박람회 2031").font(.system(size: 32, weight: .thin)).tracking(8).foregroundStyle(blue)
                            Text("이 도시는 무언가를 감추고 있다").font(.system(size: 17, weight: .light)).foregroundStyle(.white.opacity(0.85))
                            HStack(spacing: 4) { ForEach(0..<d.needed, id: \.self) { i in Rectangle().fill(i < d.removed ? gold : blue.opacity(0.2)).frame(width: 18, height: 4) } }
                            Text(d.note).font(.system(size: 16)).foregroundStyle(gold)
                            Text(i.hands).font(.system(size: 13)).foregroundStyle(blue.opacity(0.7))
                        }.padding(56)
                        Text("꼬집어 끌고 휙 던지기: 그 부분만 버림  ·  빈 곳 꼬집어 끌기: 돌리기  ·  두 손 꼬집어 벌리기/모으기: 펼치기/접기")
                            .font(.system(size: 20)).foregroundStyle(.white.opacity(0.7)).position(x: g.size.width / 2, y: g.size.height - 34)
                    }
                    Text("↺ 처음부터").font(.system(size: 18, weight: .light)).foregroundStyle(blue)
                        .frame(width: 190, height: 64).overlay(Rectangle().stroke(blue.opacity(0.5), lineWidth: 1))
                        .position(x: Self.resetBox(g.size).midX, y: Self.resetBox(g.size).midY)
                    if d.reveal > 0.01 {
                        VStack(spacing: 10) {
                            Text("새 원소").font(.system(size: 18, weight: .light)).tracking(14).foregroundStyle(blue)
                            Text("119").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(gold)
                            Text("Dn").font(.system(size: 120, weight: .ultraLight)).foregroundStyle(.white)
                            Text("새벽원소  DAWNIUM").font(.system(size: 26, weight: .thin)).tracking(10).foregroundStyle(.white)
                            Text("핵 1 · 껍질 6 · 12").font(.system(size: 15)).foregroundStyle(blue.opacity(0.8))
                        }
                        .shadow(color: .black, radius: 14).shadow(color: .black, radius: 30)
                        .opacity(d.reveal).position(x: g.size.width * 0.17, y: g.size.height * 0.5)
                    }
                    ForEach(d.marks) { m in
                        let at = CGPoint(x: m.at.x, y: g.size.height - m.at.y), c = m.down ? gold : m.target != nil ? Color.white : blue
                        if let t = m.target, !m.down {
                            Path { p in p.move(to: at); p.addLine(to: CGPoint(x: t.x, y: g.size.height - t.y)) }.stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                            Circle().fill(.white).frame(width: 8).position(x: t.x, y: g.size.height - t.y)
                        }
                        ZStack {
                            Circle().stroke(.black.opacity(0.6), lineWidth: 6).frame(width: m.down ? 26 : 48)
                            Circle().stroke(c, lineWidth: m.down ? 5 : 2.5).frame(width: m.down ? 26 : 48)
                            Circle().fill(c).frame(width: 6)
                        }.position(at)
                        if !m.name.isEmpty { Text(m.name).font(.system(size: 18, weight: .medium)).foregroundStyle(c).padding(6).background(.black.opacity(0.6)).position(x: at.x, y: at.y - 48) }
                    }
                }
            }
        }.allowsHitTesting(false)
    }
}

// MARK: - The diorama and the element

final class Discovery {
    enum State { case here, held, flying, gone }
    final class Bit {
        let name: String, node = SCNNode(), samples: [SIMD3<Float>], solid: Bool, rise: Float
        var offset = SIMD3<Float>(), velocity = SIMD3<Float>(), state = State.here, glow: Float = 1, fadeAt: Double?
        var sent: (Float, Bool) = (-1, false)
        init(_ name: String, _ rise: Float, _ samples: [SIMD3<Float>], solid: Bool) { self.name = name; self.rise = rise; self.samples = samples; self.solid = solid }
        lazy var skins: [SCNMaterial] = { var all: [SCNMaterial] = []; node.enumerateHierarchy { n, _ in all += n.geometry?.materials ?? [] }; return all }()
    }
    struct Grip { var bit: Bit?; var last: SIMD2<Float> }

    let root = SCNNode(), city = SCNNode(), atom = SCNNode(), wave = SCNNode(), cloud = SCNNode()
    var bits: [Bit] = [], nodes: [SCNNode] = [], flat: [SIMD3<Float>] = [], shell: [SIMD3<Float>] = []
    var bonds: [(Int, Int, SCNNode)] = []
    var pointing = Pointing(), grips: [Int: Grip] = [:], hover: [Int: Bit] = [:], cursors: [Int: Cursor] = [:]
    var yaw: Float = 0.3, pitch: Float = 0.5, scale: Float = 1, wantScale: Float = 1, spread: (Float, Float)?
    var clock = 0.0, revealAt: Double?, locked = false, noteUntil = 0.0, undo: [Bit] = []
    var screen = SIMD2<Float>(1920, 1080)
    /// enough clutter gone and the rest lets go by itself
    let needed = 12
    private var sounds: [String: NSSound] = [:]

    init() {
        root.addChildNode(city); root.addChildNode(atom); root.addChildNode(wave); root.addChildNode(cloud)
        // motes that end up all around whoever is looking, some nearer than the structure and some behind it
        for (tint, count) in [(ice, 520), (warm, 160)] {
            let points = (0..<count).map { i -> SCNVector3 in
                let y = 1 - 2 * (Float(i) + 0.5) / Float(count), a = Float(i) * 2.39996, r = (1 - y * y).squareRoot(), far = 2.6 + 2.2 * Float((i * 37) % 101) / 101
                return SCNVector3(cos(a) * r * far * 1.7, y * far * 0.8, sin(a) * r * far)
            }
            cloud.addChildNode(SCNNode(geometry: dust(points, tint, 0.022, 0.8)))
        }
        build()
        sounds["rise"] = tone(3.6) { t in (sin(2 * .pi * (55 + 22 * t) * t) * 0.5 + sin(2 * .pi * (110 + 44 * t) * t) * 0.2) * min(1, t / 2) }
        sounds["lock"] = tone(6) { t in [130.81, 196.0, 261.63, 329.63, 493.88].enumerated().reduce(0) { $0 + sin(2 * .pi * $1.element * t) * (t > Double($1.offset) * 0.09 ? 0.17 : 0) } }
        reset()
    }
    private func sound(_ name: String) {
        if testing { return }
        if let s = sounds[name] { s.stop(); s.volume = 0.5; s.play() } else { play(name) }
    }
    func silence() { sounds.values.forEach { $0.stop() } }

    private func add(_ name: String, rise: Float, solid: Bool, _ shapes: [(Json, SIMD3<Float>, NSColor)], samples: [SIMD3<Float>]) {
        let bit = Bit(name, rise, samples, solid: solid)
        for (spec, at, tint) in shapes {
            guard let g = geometry(spec) else { continue }
            let n = drawn(g, tint); n.simdPosition = at
            if let t = spec["turn"] { let v = numbers(t); n.simdEulerAngles = SIMD3(Float(v[0]), Float(v[1]), Float(v[2])) * (.pi / 180) }
            bit.node.addChildNode(n)
        }
        city.addChildNode(bit.node); bits.append(bit)
    }
    private func ring(_ r: Float, _ y: Float, _ n: Int = 72) -> [SIMD3<Float>] { (0..<n).map { let a = Float($0) / Float(n) * 2 * .pi; return [cos(a) * r, y, sin(a) * r] } }

    private func build() {
        let floor: Float = -0.55
        // the hidden pattern: one centre, six inner, twelve outer, lying on the ground under the buildings
        var spots: [SIMD3<Float>] = [[0, floor + 0.05, 0]]
        for i in 0..<6 { let a = Float(i) / 6 * 2 * .pi; spots.append([cos(a) * 0.75, floor + 0.05, sin(a) * 0.75]) }
        for i in 0..<12 { let a = (Float(i) + 0.5) / 12 * 2 * .pi; spots.append([cos(a) * 1.45, floor + 0.05, sin(a) * 1.45]) }
        flat = spots
        func box(_ c: SIMD3<Float>, _ x: Float, _ h: Float) -> [SIMD3<Float>] {
            var all: [SIMD3<Float>] = []
            for k in 0..<8 {
                let sx: Float = k & 1 == 0 ? -x : x, sz: Float = k & 2 == 0 ? -x : x, y: Float = k & 4 == 0 ? 0 : h
                all.append(c + SIMD3<Float>(sx, y, sz))
            }
            return all
        }
        let names = ["물의 전시관", "바람의 전시관", "빛의 전시관", "소리의 전시관", "시간의 전시관", "씨앗의 전시관"]
        for i in 0..<6 {
            let p = spots[1 + i], h = 0.34 + 0.09 * Float(i % 3), top = p + [0, h, 0]
            let body: Json = i % 3 == 0 ? ["shape": "box", "size": [0.3, h, 0.3]] : i % 3 == 1 ? ["shape": "cylinder", "size": [0.16, h]] : ["shape": "tube", "size": [0.09, 0.17, h]]
            let roof: Json = i % 2 == 0 ? ["shape": "cone", "size": [0, 0.18, 0.16]] : ["shape": "torus", "size": [0.14, 0.012]]
            add(names[i], rise: 0.35, solid: true, [(body, p + [0, h / 2, 0], ice), (roof, top + [0, 0.08, 0], ice)], samples: box(p, 0.17, h + 0.16))
        }
        let towers = ["북문 타워", "유리 온실", "천문 돔", "동쪽 시장", "공중 정원", "남문 타워"]
        for i in 0..<6 {
            let p = spots[7 + i * 2], h: Float = i % 3 == 0 ? 0.55 : 0.24
            let shapes: [(Json, SIMD3<Float>, NSColor)] = i % 3 == 0 ? [(["shape": "cone", "size": [0.03, 0.12, h]], p + [0, h / 2, 0], ice), (["shape": "torus", "size": [0.1, 0.008]], p + [0, h * 0.7, 0], ice)]
                : i % 3 == 1 ? [(["shape": "sphere", "size": [0.16]], p + [0, 0.1, 0], ice)] : [(["shape": "box", "size": [0.34, h, 0.22]], p + [0, h / 2, 0], ice), (["shape": "box", "size": [0.2, 0.08, 0.14]], p + [0, h + 0.05, 0], ice)]
            add(towers[i], rise: 0.2, solid: true, shapes, samples: box(p, 0.16, max(h, 0.26)))
        }
        for q in 0..<3 {
            var shapes: [(Json, SIMD3<Float>, NSColor)] = [], samples: [SIMD3<Float>] = []
            for k in 0..<9 {
                let a = (Float(q) + Float(k) / 14) / 3 * 2 * .pi + 0.2, r: Float = 1.78 + 0.1 * Float(k % 2), p = SIMD3<Float>(cos(a) * r, floor + 0.08, sin(a) * r)
                shapes.append((["shape": "cone", "size": [0, 0.055, 0.16]], p, ice)); samples.append(p)
            }
            add("가로수 \(q + 1)", rise: 0.05, solid: false, shapes, samples: samples)
        }
        var rail: [(Json, SIMD3<Float>, NSColor)] = [(["shape": "torus", "size": [1.1, 0.014]], [0, floor + 0.5, 0], ice)]
        for i in 0..<5 { let a = Float(i) / 5 * 2 * .pi; rail.append((["shape": "capsule", "size": [0.04, 0.2], "turn": [0, -Double(a) * 57.3, 90]], [cos(a) * 1.1, floor + 0.53, sin(a) * 1.1], ice)) }
        add("공중 열차", rise: 0.85, solid: false, rail, samples: ring(1.1, floor + 0.5))
        add("하늘 고리", rise: 1.3, solid: false, [(["shape": "torus", "size": [1.6, 0.012]], [0, floor + 0.85, 0], ice), (["shape": "torus", "size": [1.52, 0.004]], [0, floor + 0.85, 0], ice)], samples: ring(1.6, floor + 0.85))
        add("중앙 첨탑", rise: 1.0, solid: true, [(["shape": "cone", "size": [0.02, 0.2, 1.1]], [0, floor + 0.55, 0], ice), (["shape": "sphere", "size": [0.13]], [0, floor + 1.18, 0], warm), (["shape": "torus", "size": [0.24, 0.006], "turn": [20, 0, 15]], [0, floor + 1.18, 0], ice)],
            samples: box([0, floor, 0], 0.14, 1.3))
        var roads: [(Json, SIMD3<Float>, NSColor)] = []
        for i in 0..<12 { let a = (Float(i) + 0.5) / 12 * 2 * .pi; roads.append((["shape": "path", "points": [[Double(cos(a)) * 0.3, 0, Double(sin(a)) * 0.3], [Double(cos(a)) * 1.9, 0, Double(sin(a)) * 1.9]]], [0, floor, 0], ice)) }
        add("도로망", rise: -0.25, solid: false, roads, samples: (0..<12).flatMap { i -> [SIMD3<Float>] in let a = (Float(i) + 0.5) / 12 * 2 * .pi; return stride(from: Float(0.4), through: 1.9, by: 0.25).map { [cos(a) * $0, floor, sin(a) * $0] } })
        add("지반", rise: -0.6, solid: false, [(["shape": "tube", "size": [1.98, 2.08, 0.07]], [0, floor - 0.06, 0], ice)], samples: ring(2.03, floor - 0.06))

        // the nodes and, around the centre, the structure they become
        let golden: Float = 1.618034
        shell = [[0, 0, 0]]
        for v: SIMD3<Float> in [[1, 0, 0], [0, 0, 1], [0, 1, 0], [-1, 0, 0], [0, 0, -1], [0, -1, 0]] { shell.append(v * 0.55) }
        for a: Float in [-1, 1] { for b: Float in [-golden, golden] { for v: SIMD3<Float> in [[0, a, b], [a, b, 0], [b, 0, a]] { shell.append(simd_normalize(v)) } } }
        for i in 0..<19 {
            let n = SCNNode(), r: CGFloat = i == 0 ? 0.075 : i < 7 ? 0.045 : 0.035, tint = i == 0 || i < 7 ? warm : ice
            let core = SCNSphere(radius: r); core.segmentCount = 20
            core.materials = [light(tint, 0.95)]
            let halo = SCNSphere(radius: r * 2.2); halo.segmentCount = 20
            n.geometry = core
            n.addChildNode(SCNNode(geometry: { halo.materials = [skin(tint)]; return halo }()))
            atom.addChildNode(n); nodes.append(n)
        }
        var pairs: [(Int, Int)] = (1..<7).map { (0, $0) }
        for i in 7..<19 {
            for j in 1..<7 where simd_distance(simd_normalize(shell[i]), simd_normalize(shell[j])) < 0.8 { pairs.append((j, i)) }
            for j in (i + 1)..<19 where j < 19 && simd_distance(shell[i], shell[j]) < 1.1 { pairs.append((i, j)) }
        }
        for (a, b) in pairs {
            let n = SCNNode(geometry: strokes([SCNVector3(0, 0, 0), SCNVector3(0, 1, 0)], [0, 1], a == 0 ? warm : ice, 0.8))
            atom.addChildNode(n); bonds.append((a, b, n))
        }
        for r: CGFloat in [1.0, 1.015] {
            let t = SCNTorus(ringRadius: r, pipeRadius: 0.004); t.materials = [light(warm, 0.9)]
            let n = SCNNode(geometry: t); n.simdEulerAngles.x = .pi / 2; wave.addChildNode(n)
        }
    }

    func reset() {
        pointing = Pointing(); grips = [:]; hover = [:]; cursors = [:]; undo = []; spread = nil
        yaw = 0.3; pitch = 0.5; wantScale = 1; scale = 1; revealAt = nil; locked = false; noteUntil = 0
        for b in bits { b.offset = .zero; b.velocity = .zero; b.state = .here; b.glow = 1; b.fadeAt = nil; b.node.isHidden = false; b.sent = (-1, false) }
        silence()
        found.on = true; found.marks = []; found.removed = 0; found.needed = needed; found.note = ""; found.reveal = 0; found.flash = 0
        step(0)
    }
    func restoreLast() {
        guard revealAt == nil, let b = undo.popLast() else { return }
        b.offset = .zero; b.velocity = .zero; b.state = .here; b.glow = 0; b.node.isHidden = false
        found.removed = undo.count; sound("pick")
    }

    // MARK: where things are on screen

    private var focal: Float { screen.y / 2 / tan(22.5 * .pi / 180) }
    /// The camera sits at z 5.2 looking down -z.
    func project(_ world: SIMD3<Float>) -> SIMD2<Float> { screen / 2 + SIMD2(world.x, world.y) * focal / max(0.3, 5.2 - world.z) }
    private func place(_ b: Bit) -> SIMD3<Float> { b.offset + [0, b.rise * max(0, scale - 1) * 0.7, 0] }
    private func points(_ b: Bit) -> [SIMD2<Float>] {
        let p = place(b)
        return b.samples.map { project(city.simdConvertPosition($0 + p, to: nil)) }
    }
    func centre(_ b: Bit) -> SIMD2<Float> { let p = points(b); return p.reduce(.zero, +) / Float(max(1, p.count)) }
    /// How far the cursor is from a part: 0 inside a building, else to the nearest point of its outline.
    private func distance(_ b: Bit, _ at: SIMD2<Float>) -> (Float, Float) {
        let p = points(b)
        var lo = p[0], hi = p[0]
        for q in p { lo = simd_min(lo, q); hi = simd_max(hi, q) }
        if b.solid {
            let out = simd_max(simd_max(lo - at, at - hi), .zero)
            return (simd_length(out), (hi.x - lo.x) * (hi.y - lo.y))
        }
        return (p.map { simd_distance($0, at) }.min()!, Float.greatestFiniteMagnitude)
    }
    /// The part under or near the cursor. The one already lit keeps a head start, so it does not flicker between neighbours.
    func nearest(_ at: SIMD2<Float>, _ current: Bit?) -> Bit? {
        let reach = screen.y * 0.06
        var best: Bit?, bestScore = Float.greatestFiniteMagnitude
        for b in bits where b.state == .here && b.fadeAt == nil {
            let (d, area) = distance(b, at)
            // among overlapping buildings the smaller one wins; a thin line under the cursor beats a building's box
            let score = d + (b.solid ? min(reach * 0.5, area.squareRoot() * 0.08) : 4) - (b === current ? reach * 0.15 : 0)
            if d < reach && score < bestScore { best = b; bestScore = score }
        }
        return best
    }

    // MARK: input

    func see(_ hands: [PinchHand], _ now: Double, _ size: SIMD2<Float>) {
        screen = size
        let seen = pointing.step(hands, now, size)
        if !seen.isEmpty && cursors[2]?.down != true { cursors[2] = nil; hover[2] = nil }
        for id in [0, 1] where !seen.contains(where: { $0.id == id }) { if let g = grips[id] { let_go(g, .zero) }; grips[id] = nil; hover[id] = nil; cursors[id] = nil }
        apply(seen)
    }

    /// Mouse and hands end here.
    func apply(_ seen: [Cursor]) {
        for c in seen {
            cursors[c.id] = c
            if c.pressed {
                let box = DiscoveryHUD.resetBox(CGSize(width: CGFloat(screen.x), height: CGFloat(screen.y)))
                if box.contains(CGPoint(x: CGFloat(c.at.x), y: CGFloat(screen.y - c.at.y))) { sound("open"); reset(); return }
                let target = revealAt == nil ? nearest(c.at, hover[c.id]) : nil
                target?.state = .held
                grips[c.id] = Grip(bit: target, last: c.at)
                sound(target == nil ? "tick" : "pick")
            }
        }
        let gripping = cursors.values.filter { $0.down && grips[$0.id] != nil }.sorted { $0.id < $1.id }
        if gripping.count == 2 {
            // two hands: only size. whatever one of them held goes back.
            for c in gripping { grips[c.id]?.bit?.state = .here; grips[c.id]?.bit = nil; grips[c.id]?.last = c.at }
            let d = max(screen.y * 0.08, simd_distance(gripping[0].at, gripping[1].at))
            if let (d0, s0) = spread { wantScale = max(0.55, min(2.2, s0 * d / d0)) } else { spread = (d, wantScale) }
        } else {
            spread = nil
            if let c = gripping.first, var g = grips[c.id] {
                let move = c.at - g.last
                if let b = g.bit {
                    let depth = max(0.5, 5.2 - city.simdConvertPosition(b.samples[0] + place(b), to: nil).z)
                    b.offset += city.simdConvertVector(SIMD3(move.x, move.y, 0) * depth / focal, from: nil)
                } else {
                    yaw += move.x / screen.y * 3.2
                    pitch = max(-0.2, min(1.25, pitch - move.y / screen.y * 2.4))
                }
                g.last = c.at; grips[c.id] = g
            }
        }
        for c in seen {
            if c.released, let g = grips[c.id] { let_go(g, c.velocity); grips[c.id] = nil }
            if !c.down { hover[c.id] = revealAt == nil ? nearest(c.at, hover[c.id]) : nil }
        }
    }

    private func let_go(_ g: Grip, _ speed: SIMD2<Float>) {
        guard let b = g.bit, b.state == .held else { return }
        let world = city.simdConvertVector(b.offset, to: nil), flicked = simd_length(speed) > screen.y * 0.8
        // flicked, or carried well away from where it belongs; anything less springs home
        guard flicked || simd_length(world) > 1.3 else { b.state = .here; return }
        b.state = .flying
        let dir = flicked ? SIMD3(speed.x, speed.y, 0) / focal * 5 : simd_normalize(world) * 3
        b.velocity = city.simdConvertVector(dir, from: nil)
        undo.append(b); found.removed = min(needed, undo.count)
        found.note = "\(b.name) 분리"; noteUntil = clock + 2
        sound("whoosh")
        if undo.count >= needed { finish() }
    }

    private func finish() {
        var at = clock + 0.7
        for b in bits where b.state == .here || b.state == .held { b.state = .here; b.fadeAt = at; at += 0.12 }
        hover = [:]; grips = [:]
        revealAt = at + 0.6
        found.note = "패턴이 드러납니다"; noteUntil = at + 2
    }

    // MARK: time

    func step(_ dt: Float) {
        let before = clock
        clock += Double(dt)
        func ease(_ v: inout Float, _ to: Float, _ rate: Float) { v += (to - v) * (1 - exp(-rate * dt)) }
        ease(&scale, wantScale, 12)
        let t = revealAt.map { Float(max(0, clock - $0)) } ?? 0
        func smooth(_ a: Float, _ b: Float) -> Float { let k = max(0, min(1, (t - a) / (b - a))); return k * k * (3 - 2 * k) }
        let lift = smooth(0, 2.6), grow = smooth(3.0, 6.2), lock = smooth(6.4, 7.6)
        if let r = revealAt {
            if before < r && clock >= r { sound("rise") }
            if !locked && t >= 6.4 { locked = true; silence(); sound("lock") }
            yaw += dt * 0.16 * lift
            pitch += (0.28 - pitch) * (1 - exp(-0.7 * dt)) * (1 - lock)
        }
        root.simdOrientation = simd_quatf(angle: 0, axis: [0, 0, 1])
        let turn = simd_quatf(angle: pitch, axis: [1, 0, 0]) * simd_quatf(angle: yaw, axis: [0, 1, 0])
        city.simdOrientation = turn; city.simdScale = SIMD3(repeating: scale * 0.92); city.simdPosition = [0, 0.14, 0]
        let held = Set(hover.values.map { ObjectIdentifier($0) } + grips.values.compactMap { $0.bit.map { ObjectIdentifier($0) } })
        for b in bits {
            if let f = b.fadeAt, clock >= f { ease(&b.glow, 0, 3) }
            else if b.state == .flying { b.offset += b.velocity * dt; b.velocity *= exp(-0.6 * dt); ease(&b.glow, 0, 4); if b.glow < 0.02 { b.state = .gone } }
            else if b.state == .gone { b.glow = 0 }
            else {
                if b.state == .here { b.offset *= exp(-9 * dt) }
                ease(&b.glow, held.contains(ObjectIdentifier(b)) ? 2.6 : 1, 14)
            }
            b.node.simdPosition = place(b)
            let lit = held.contains(ObjectIdentifier(b)) && b.state != .flying
            b.node.isHidden = b.glow < 0.02
            if b.sent != (b.glow, lit) {
                b.sent = (b.glow, lit)
                for m in b.skins {
                    if m.shaderModifiers == nil { m.multiply.contents = NSColor(white: CGFloat(min(1, b.glow)), alpha: 1); continue }
                    m.setValue(b.glow, forKey: "glow")
                    let c = (lit ? warm : ice).usingColorSpace(.deviceRGB)!
                    m.setValue(SCNVector3(c.redComponent, c.greenComponent, c.blueComponent), forKey: "tint")
                }
            }
        }

        // nodes: on the ground, then a small crystal, then around the viewer
        let spin = simd_quatf(angle: pitch, axis: [1, 0, 0]) * simd_quatf(angle: yaw, axis: [0, 1, 0])
        let wide = max(1.5, min(2.6, screen.x / screen.y * 1.05))
        var at: [SIMD3<Float>] = []
        for i in 0..<nodes.count {
            let ground = city.simdConvertPosition(flat[i], to: nil)
            let small = spin.act(shell[i] * 1.15) * scale
            let big = spin.act(shell[i]) * SIMD3(wide * 1.3, 1.8, 2.7) * scale
            var p = simd_mix(ground, small, SIMD3(repeating: lift))
            p = simd_mix(p, big, SIMD3(repeating: grow))
            at.append(p)
            nodes[i].simdPosition = p
            let pulse = 1 + 0.12 * sin(Float(clock) * 2.4 + Float(i))
            // hidden under the city until the clutter goes
            nodes[i].opacity = CGFloat(revealAt == nil ? 0.35 : 0.35 + 0.65 * lift)
            nodes[i].simdScale = SIMD3(repeating: (1 + grow * 1.1) * pulse * (revealAt == nil ? 0.45 : 0.45 + 0.55 * lift))
        }
        for (k, (a, b, n)) in bonds.enumerated() {
            let d = at[b] - at[a], length = simd_length(d)
            let drawnSoFar = max(0, min(1, (t - 6.0 - Float(k) * 0.012) * 3))
            n.isHidden = revealAt == nil || drawnSoFar <= 0 || length < 0.001
            if n.isHidden { continue }
            n.simdPosition = at[a]
            n.simdOrientation = simd_quatf(from: [0, 1, 0], to: d / length)
            n.simdScale = [1, length * drawnSoFar, 1]
        }
        cloud.isHidden = grow <= 0
        cloud.opacity = CGFloat(grow)
        cloud.simdScale = SIMD3(repeating: (0.25 + 0.75 * grow) * scale)
        cloud.simdOrientation = simd_quatf(angle: yaw * 0.5, axis: [0, 1, 0])
        for n in cloud.childNodes { n.geometry?.firstMaterial?.multiply.contents = NSColor(white: CGFloat(grow), alpha: 1) }
        let burst = max(0, t - 6.4)
        wave.isHidden = !locked || burst > 2.2
        wave.simdScale = SIMD3(repeating: 0.2 + burst * 3.4)
        wave.opacity = CGFloat(max(0, 1 - burst / 2.2))
        found.reveal = Double(smooth(7.0, 8.6))
        found.flash = locked ? Double(max(0, 1 - burst / 0.7)) : 0
        if found.note != "" && clock > noteUntil { found.note = "" }
        let marks = cursors.values.sorted { $0.id < $1.id }.map { c -> DiscoveryState.Mark in
            let held = grips[c.id]?.bit, near = c.down ? nil : hover[c.id]
            let target = near.map { centre($0) }
            return .init(id: c.id, at: CGPoint(x: CGFloat(c.at.x), y: CGFloat(c.at.y)), down: c.down, target: target.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }, name: held?.name ?? near?.name ?? "")
        }
        found.marks = marks
    }

    var status: String {
        "discover: \(undo.count)/\(needed) removed" + (locked ? ", locked" : revealAt != nil ? ", revealing" : "") + String(format: ", scale %.2f, yaw %.2f, pitch %.2f", wantScale, yaw, pitch)
    }
    /// For scripted checks: cursors and where every remaining part is, in pixels from the bottom left.
    var probe: Json {
        ["cursors": cursors.values.map { ["id": $0.id, "at": [$0.at.x, $0.at.y], "down": $0.down] as Json },
         "parts": bits.filter { $0.state == .here && $0.fadeAt == nil }.map { b -> Json in
             // a point of the part that the cursor resolves to this part and no other
             let spots = (b.solid ? [centre(b)] : []) + points(b)
             let p = spots.first { nearest($0, nil) === b } ?? centre(b)
             return ["name": b.name, "at": [p.x, p.y]]
         },
         "hover": hover.values.map(\.name), "status": status]
    }
}
