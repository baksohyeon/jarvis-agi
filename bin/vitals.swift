import Darwin
import Foundation
import IOKit.ps
import SceneKit

final class Vitals {
    private(set) var load: Float = 0
    private(set) var battery: Float?
    private(set) var charging = false
    private(set) var plugged = false
    private var ticks: [UInt32]?
    private var timer: Timer?

    func read() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) } }
        if ok == KERN_SUCCESS {
            let now = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3], was = ticks
            ticks = now
            var busy = 0.0, total = 0.0
            for i in 0..<4 {
                let d = Double(now[i] &- (was?[i] ?? 0))
                total += d
                if i != 2 { busy += d }
            }
            if total > 0 { load = Float(min(1, max(0, busy / total))) }
        }
        battery = nil; charging = false; plugged = false
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for one in list {
            guard let d = IOPSGetPowerSourceDescription(blob, one)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType as String else { continue }
            let have = d[kIOPSCurrentCapacityKey] as? Int ?? 0, most = d[kIOPSMaxCapacityKey] as? Int ?? 0
            battery = most > 0 ? Float(have) / Float(most) : nil
            charging = d[kIOPSIsChargingKey] as? Bool ?? false
            plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue as String
            return
        }
    }

    func watch(_ on: Bool) {
        guard on != (timer != nil) else { return }
        timer?.invalidate(); timer = nil
        guard on else { return }
        read()
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.read() }
        t.tolerance = 0.6
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

final class VitalsStar {
    let root = SCNNode(), vitals = Vitals()
    private let alarm = NSColor(red: 1, green: 0.34, blue: 0.30, alpha: 1)
    private let face: SCNMaterial, edge: SCNMaterial
    private var shown: Float = 0, sentHeat: Float = .nan, sentLow: Float = .nan, sentGlow: Float = .nan

    init(_ at: SIMD3<Float>) {
        face = light(ice, 0.20); edge = light(ice, 0.92)
        face.isDoubleSided = true
        var rim: [SCNVector3] = []
        for i in 0..<10 {
            let a: Float = Float.pi / 2 + Float(i) * (Float.pi / 5)
            let r: Float = i % 2 == 0 ? 0.44 : 0.185
            rim.append(SCNVector3(cos(a) * r, sin(a) * r, 0))
        }
        var faces: [Int32] = [], edges: [Int32] = []
        for i in 0..<10 {
            let k = Int32(i)
            faces.append(0); faces.append(k + 1); faces.append((k + 1) % 10 + 1)
            edges.append(k); edges.append(k + 1)
        }
        var corners: [SCNVector3] = [SCNVector3(0, 0, 0)]
        corners.append(contentsOf: rim)
        let fill = SCNGeometry(sources: [SCNGeometrySource(vertices: corners)], elements: [SCNGeometryElement(indices: faces, primitiveType: .triangles)])
        fill.materials = [face]
        var loop = rim
        loop.append(rim[0])
        let line = strokes(loop, edges, ice, 0.92)
        line.materials = [edge]
        root.addChildNode(SCNNode(geometry: fill))
        root.addChildNode(SCNNode(geometry: line))
        root.simdPosition = at
    }

    func watch(_ on: Bool) { vitals.watch(on) }

    func step(_ dt: Float, _ t: Float) {
        shown += (vitals.load - shown) * (1 - exp(-2.2 * dt))
        let low = max(0, min(1, (0.25 - (vitals.battery ?? 1)) / 0.25))
        let heat = (shown * 48).rounded(), drain = (low * 48).rounded()
        if heat != sentHeat || drain != sentLow {
            sentHeat = heat; sentLow = drain
            let tint = ice.blended(withFraction: CGFloat(shown), of: warm)!.blended(withFraction: CGFloat(low * 0.8), of: alarm)
            face.multiply.contents = tint; edge.multiply.contents = tint
        }
        let rate = 0.4 + 2.4 * shown + 1.4 * low
        let amp = (0.12 + 0.26 * shown + 0.18 * low) * (vitals.charging ? 0.55 : 1)
        let pulse = 1 - amp + amp * (0.5 + 0.5 * sin(t * 2 * Float.pi * rate))
        let glow = 0.35 + 0.65 * pulse
        if abs(glow - sentGlow) > 0.005 {
            sentGlow = glow
            face.transparency = CGFloat(glow)
            edge.transparency = CGFloat(min(1, 0.30 + 0.70 * pulse))
        }
        root.simdScale = SIMD3(repeating: 0.93 + 0.09 * pulse)
    }
}
