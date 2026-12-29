import AppKit
import SceneKit

struct TacticalEvent { let key: String, meeting: Meeting }

struct TacticalPlan {
    enum Phase { case later, soon, near, running, past }
    struct Row { let event: TacticalEvent, phase: Phase, minutes: Int, clock: String }
    var rows: [Row] = [], head = ""
    private var signature = ""

    static func key(_ e: Json, _ day: Double) -> String? {
        func h(_ k: String) -> Double? { let p = (e[k] as? String ?? "").split(separator: ":").compactMap { Double($0) }; return p.count == 2 ? p[0] + p[1] / 60 : nil }
        guard let at = h("at") else { return nil }
        return "\(day)|\(Int((at * 60).rounded()))|\(e["title"] as? String ?? "")"
    }

    static func clock(_ at: Double) -> String { let m = Int((at * 60).rounded()); return String(format: "%d:%02d", m / 60, m % 60) }

    mutating func load(_ list: [Json], _ day: Double, _ now: Double) -> Bool {
        var seen: Set<String> = []
        let found = list.prefix(12).compactMap { e -> TacticalEvent? in
            func h(_ k: String) -> Double? { let p = (e[k] as? String ?? "").split(separator: ":").compactMap { Double($0) }; return p.count == 2 ? p[0] + p[1] / 60 : nil }
            guard let key = Self.key(e, day), let at = h("at") else { return nil }
            guard seen.insert(key).inserted else { return nil }
            return TacticalEvent(key: key, meeting: Meeting(at: at, end: h("end") ?? at + 1, title: e["title"] as? String ?? ""))
        }.sorted { $0.meeting.at < $1.meeting.at }
        let mark = found.map(\.key).joined(separator: "\u{1}")
        guard mark != signature else { return false }
        signature = mark
        rows = found.map { row($0, now) }
        let next = found.first { $0.meeting.end >= now }
        head = found.isEmpty ? "" : "일정 \(found.count)" + (next.map { " · 다음 " + Self.clock($0.meeting.at) } ?? " · 모두 지남")
        return true
    }

    private func row(_ e: TacticalEvent, _ now: Double) -> Row {
        let left = e.meeting.at - now, past = e.meeting.end < now, running = !past && left <= 0
        let phase: Phase = past ? .past : running ? .running : left <= 0.5 ? .soon : left <= 1.0 / 6 ? .near : .later
        return Row(event: e, phase: phase, minutes: max(1, Int((left * 60).rounded())), clock: Self.clock(e.meeting.at))
    }

    func refresh(_ now: Double) -> [Row] { rows.map { row($0.event, now) } }
}

final class Tactical {
    private unowned let host: World
    private let chime = tone(0.72) { t in sin(2 * .pi * (t < 0.24 ? 784 : 1046) * t) * 0.4 }
    private let header = CATextLayer()
    private var plan = TacticalPlan(), lanes: [Int] = [], played: Set<String> = []
    private var pins: [SCNNode] = [], dots: [SCNNode] = [], halos: [SCNNode] = []
    private var labels: [CATextLayer] = [], leads: [CALayer] = []
    private var paint: [(CGRect, Float, String)] = [], wire: [CGRect] = []
    private var headBox = CGRect.null, headShown = "", box = CGSize.zero

    init(_ host: World) {
        self.host = host
        header.fontSize = 12; header.font = NSFont.systemFont(ofSize: 12, weight: .medium); header.contentsScale = 2; header.alignmentMode = .left
        host.face.addSublayer(header)
    }

    func set(_ list: [Json]) {
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard plan.load(list, day, host.hours) else { return }
        (pins + dots + halos).forEach { $0.removeFromParentNode() }
        (labels + leads).forEach { $0.removeFromSuperlayer() }
        pins = []; dots = []; halos = []; labels = []; leads = []; paint = []; wire = []; lanes = []
        played = played.filter { $0.hasPrefix("\(day)|") }
        plan.rows.forEach(build)
        box = .zero; headShown = ""
    }

    private func build(_ r: TacticalPlan.Row) {
        let foot = host.horizon(host.hour(r.event.meeting.at), 0), top = host.horizon(host.hour(r.event.meeting.at), 0.36)
        let pin = SCNNode(geometry: SCNCylinder(radius: 0.008, height: 1))
        pin.geometry!.materials = [light(warm, 0.45)]
        host.stand(pin, foot, top)
        let ball = SCNSphere(radius: 0.034); ball.segmentCount = 8
        let dot = SCNNode(geometry: ball)
        dot.geometry!.materials = [light(warm, 0.95)]
        dot.simdPosition = top
        let ring = SCNTorus(ringRadius: 0.052, pipeRadius: 0.0028); ring.ringSegmentCount = 32; ring.pipeSegmentCount = 4
        let halo = SCNNode(geometry: ring)
        halo.geometry!.materials = [light(warm, 0.75)]
        halo.simdPosition = top
        halo.simdOrientation = simd_quatf(from: [0, 1, 0], to: simd_normalize(host.eye - top))
        halo.isHidden = true
        let label = CATextLayer()
        label.contentsScale = 2; label.alignmentMode = .center; label.isWrapped = false; label.truncationMode = .end
        let lead = CALayer()
        lead.backgroundColor = warm.withAlphaComponent(0.45).cgColor
        [pin, dot, halo].forEach(host.root.addChildNode)
        host.face.addSublayer(lead); host.face.addSublayer(label)
        pins.append(pin); dots.append(dot); halos.append(halo); labels.append(label); leads.append(lead)
        paint.append((.null, .nan, "")); wire.append(.null)
    }

    private func layout(_ view: SCNView) -> [Int] {
        var last: [CGFloat] = []
        let base = host.root.simdPosition
        return plan.rows.map { r in
            let x = CGFloat(view.projectPoint(SCNVector3(base + host.horizon(host.hour(r.event.meeting.at), 0.36))).x)
            for i in last.indices where abs(x - last[i]) >= 144 { last[i] = x; return i }
            last.append(x)
            return last.count - 1
        }
    }

    private func ink(_ r: TacticalPlan.Row) -> NSAttributedString {
        let past = r.phase == .past, hot = r.phase == .soon || r.phase == .near || r.phase == .running
        let hue = past ? NSColor(white: 0.52, alpha: 1) : hot ? warm : soft
        let note = past ? "지남" : r.phase == .running ? "진행 중" : hot ? "\(r.minutes)분 뒤" : ""
        let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineSpacing = 1
        let out = NSMutableAttributedString(string: r.clock, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: past ? hue : warm, .kern: 0.7, .paragraphStyle: style])
        if !note.isEmpty { out.append(NSAttributedString(string: "  ·  " + note, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: hue.withAlphaComponent(0.85), .paragraphStyle: style])) }
        out.append(NSAttributedString(string: "\n" + r.event.meeting.title, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: past ? .regular : .medium), .foregroundColor: hue, .paragraphStyle: style]))
        return out
    }

    func step(_ t: Float, _ h: Double, _ view: SCNView, _ shown: Float) {
        let size = view.bounds.size
        if size != box { box = size; lanes = [] }
        if lanes.count != plan.rows.count { lanes = layout(view) }
        let rows = plan.refresh(h), base = host.root.simdPosition, w: CGFloat = 206, hh: CGFloat = 36
        var fresh = false
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for i in rows.indices {
            let r = rows[i], q = view.projectPoint(SCNVector3(base + host.horizon(host.hour(r.event.meeting.at), 0.36)))
            let hot = r.phase == .soon || r.phase == .near, row = 16 + CGFloat(lanes[i]) * 38
            let rect = CGRect(x: q.x - w / 2, y: q.y + row, width: w, height: hh)
            let fade = Float((r.phase == .past ? 0.3 : hot ? 1 : 0.88) * shown)
            let mark = "\(r.phase)\(r.minutes)"
            if paint[i].2 != mark { paint[i].2 = mark; labels[i].string = ink(r) }
            if rect != paint[i].0 { labels[i].frame = rect; paint[i].0 = rect }
            if fade != paint[i].1 { labels[i].opacity = fade; paint[i].1 = fade }
            let line = CGRect(x: q.x - 0.5, y: q.y + 2, width: 1, height: row - 4)
            if line != wire[i] { leads[i].frame = line; wire[i] = line }
            leads[i].opacity = fade * 0.7
            let beat = Float(0.5 + 0.5 * sin(t * 5.4)), phase = (t * 0.75).truncatingRemainder(dividingBy: 1)
            let scale = SIMD3<Float>(repeating: r.phase == .near ? 1 + 0.5 * beat : hot ? 1.2 : 1)
            if dots[i].simdScale != scale { dots[i].simdScale = scale }
            if halos[i].isHidden != !hot { halos[i].isHidden = !hot }
            if hot {
                let grow = SIMD3<Float>(repeating: 0.7 + 1.8 * phase)
                if halos[i].simdScale != grow { halos[i].simdScale = grow }
                halos[i].opacity = CGFloat(0.6 * (1 - phase)) * CGFloat(shown)
            }
            if r.phase == .near && played.insert(r.event.key).inserted { fresh = true }
        }
        if plan.head != headShown { headShown = plan.head; header.string = plan.head }
        let head = CGRect(x: 60, y: size.height - 236, width: 460, height: 18)
        if head != headBox { headBox = head; header.frame = head }
        header.foregroundColor = NSColor(white: 0.86, alpha: 1).cgColor
        header.opacity = shown * 0.85
        CATransaction.commit()
        if fresh && !testing { chime?.stop(); chime?.volume = 0.3; chime?.play() }
    }
}
