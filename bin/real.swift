// {"show": {"file": ..., "real": true}}: a model keeps its own materials and is lit and filmed, not turned into a hologram.
// A .json beside the model gives lights, sky, motion and the opening view; without one a plain default is used.
// Material names may ask for more: __e6 emission strength, __add additive light, __flat unlit, __bill faces the camera.
import AppKit
import SceneKit

struct Real {
    let folder: URL, view: Json
    var spins: Json { view["spin"] as? Json ?? [:] }
    var apart: Json { view["apart"] as? Json ?? [:] }
    var sway: Float { Float(number(view["sway"]) ?? 0.03) }
    var size: Float { Float(number(view["size"]) ?? 1) }
    var at: SIMD3<Float> { let v = numbers(view["at"]) + [0, 0, 0]; return SIMD3(Float(v[0]), Float(v[1]), Float(v[2])) }
    var turn: simd_quatf {
        simd_quatf(angle: Float(number(view["roll"]) ?? 0), axis: [0, 0, 1]) * simd_quatf(angle: Float(number(view["pitch"]) ?? 0.35), axis: [1, 0, 0])
            * simd_quatf(angle: Float(number(view["yaw"]) ?? 0), axis: [0, 1, 0])
    }

    init(_ url: URL) {
        folder = url.deletingLastPathComponent()
        let side = url.deletingPathExtension().appendingPathExtension("json")
        view = (try? JSONSerialization.jsonObject(with: Data(contentsOf: side)) as? Json) ?? [:]
    }

    /// The model's named objects, one holder and spinner each, with materials of their own.
    func parts(_ scene: SCNScene) -> [(String, SCNNode, SCNNode, Double)] {
        var top = scene.rootNode
        while top.geometry == nil && top.childNodes.count == 1 { top = top.childNodes[0] }
        let join = view["join"] as? [String: String] ?? [:]
        var made: [(String, SCNNode, SCNNode, Double)] = [], index: [String: Int] = [:]
        for child in top.childNodes.isEmpty ? [top] : top.childNodes where !child.childNodes(passingTest: { n, _ in n.geometry != nil }).isEmpty || child.geometry != nil {
            let own = (child.name ?? "Part \(made.count + 1)").replacingOccurrences(of: "_", with: " ")
            let name = join[own] ?? own
            let one = child.clone()
            one.transform = child.worldTransform
            one.enumerateHierarchy { n, _ in dress(n) }
            if let i = index[name] { made[i].2.addChildNode(one); continue }
            let holder = SCNNode(), spinner = SCNNode()
            holder.addChildNode(spinner)
            spinner.addChildNode(one)
            if view["selfspin"] as? Bool == true {
                // each object turns about its own middle, not the model's
                let (lo, hi) = spinner.boundingBox, c = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
                spinner.position = c
                one.position = SCNVector3(one.position.x - c.x, one.position.y - c.y, one.position.z - c.z)
            }
            index[name] = made.count
            made.append((name, holder, spinner, number(spins[name]) ?? 0))
        }
        return made
    }

    private func dress(_ n: SCNNode) {
        guard let g = n.geometry?.copy() as? SCNGeometry else { return }
        g.materials = g.materials.map { original in
            let m = original.copy() as! SCNMaterial
            let flags = (m.name ?? "").components(separatedBy: "__").dropFirst()
            for slot in [m.diffuse, m.roughness, m.metalness, m.normal, m.emission] { slot.mipFilter = .linear; slot.maxAnisotropy = 8; slot.wrapS = .repeat; slot.wrapT = .repeat }
            let strength = flags.first { $0.hasPrefix("e") }.flatMap { Double($0.dropFirst()) }
            if let strength { m.emission.intensity = CGFloat(strength) }
            if flags.contains("add") {
                m.lightingModel = .constant
                m.diffuse.contents = m.emission.contents
                m.diffuse.intensity = CGFloat(strength ?? 1)
                m.emission.contents = NSColor.black
                m.blendMode = .add
                m.writesToDepthBuffer = false
                m.isDoubleSided = true
                n.castsShadow = false
                n.categoryBitMask = 2
                n.renderingOrder = 10
            }
            if flags.contains("flat") {
                m.lightingModel = .constant
                m.diffuse.contents = m.emission.contents
                m.diffuse.intensity = CGFloat(strength ?? 1)
                m.emission.contents = NSColor.black
            }
            if flags.contains("bill") { n.constraints = [SCNBillboardConstraint()] }
            return m
        }
        n.geometry = g
    }

    func lights() -> [SCNNode] {
        (view["lights"] as? [Json] ?? [["type": "directional", "toward": [-0.4, -0.6, -0.7], "intensity": 1000, "shadow": true], ["type": "ambient", "intensity": 200]]).map { spec in
            let node = SCNNode(), light = SCNLight(), c = numbers(spec["color"]) + [1, 1, 1]
            let kind = spec["type"] as? String ?? "omni"
            light.type = kind == "ambient" ? .ambient : kind == "directional" ? .directional : .omni
            light.color = NSColor(red: c[0], green: c[1], blue: c[2], alpha: 1)
            light.intensity = CGFloat(number(spec["intensity"]) ?? 1000)
            if spec["shadow"] as? Bool == true {
                light.castsShadow = true; light.shadowMapSize = CGSize(width: 2048, height: 2048); light.shadowSampleCount = 8; light.shadowRadius = 2
                light.shadowMode = .deferred; light.shadowColor = NSColor(white: 0, alpha: 0.85); light.maximumShadowDistance = 20; light.shadowCascadeCount = 1
            }
            node.light = light
            node.position = vector(spec["at"])
            if let d = spec["toward"] { let v = numbers(d) + [0, 0, 0]; node.simdOrientation = simd_quatf(from: [0, 0, -1], to: simd_normalize(SIMD3(Float(v[0]), Float(v[1]), Float(v[2])))) }
            return node
        }
    }

    private func picture(_ key: String) -> NSImage? { (view[key] as? String).flatMap { NSImage(contentsOf: folder.appendingPathComponent($0)) } }

    private func starfield(_ count: Int) -> SCNNode {
        let node = SCNNode()
        var seed: UInt64 = 2026
        func r() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        for (share, size, bright) in [(0.86, 1.2, Float(0.55)), (0.12, 2.2, 0.9), (0.02, 3.4, 2.2)] {
            var points: [SCNVector3] = [], colors: [SIMD3<Float>] = []
            for _ in 0..<Int(Double(count) * share) {
                let z = r() * 2 - 1, a = r() * 2 * .pi, q = (1 - z * z).squareRoot()
                points.append(SCNVector3(q * cos(a) * 90, z * 90, q * sin(a) * 90))
                let warmth = r(), level = bright * (0.25 + 0.75 * r() * r())
                colors.append(SIMD3(0.75 + 0.25 * warmth, 0.85, 1.05 - 0.3 * warmth) * level)
            }
            let data = colors.withUnsafeBufferPointer { Data(buffer: $0) }
            let tint = SCNGeometrySource(data: data, semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
            let element = SCNGeometryElement(indices: (0..<Int32(points.count)).map { $0 }, primitiveType: .point)
            element.pointSize = size; element.minimumPointScreenSpaceRadius = size / 2; element.maximumPointScreenSpaceRadius = size
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: points), tint], elements: [element])
            let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = NSColor.white; m.writesToDepthBuffer = false
            g.materials = [m]
            let layer = SCNNode(geometry: g); layer.categoryBitMask = 2; layer.renderingOrder = -10
            node.addChildNode(layer)
        }
        return node
    }

    private static var stars: SCNNode?

    /// Turns the stage into a film set, or with nil back into the hologram room.
    static func stage(_ real: Real?, _ scene: SCNScene, _ camera: SCNCamera) {
        stars?.removeFromParentNode(); stars = nil
        let on = real != nil, view = real?.view ?? [:]
        scene.background.contents = on ? real?.picture("sky") ?? NSColor.black as Any : nil
        scene.lightingEnvironment.contents = real?.picture("environment")
        scene.lightingEnvironment.intensity = CGFloat(number(view["environment_intensity"]) ?? 1)
        camera.wantsHDR = on
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = CGFloat(number(view["exposure"]) ?? 0)
        camera.bloomIntensity = on ? CGFloat(number(view["bloom"]) ?? 0.8) : 0
        camera.bloomThreshold = CGFloat(number(view["bloom_threshold"]) ?? 0.9)
        camera.bloomBlurRadius = 18
        camera.vignettingIntensity = on ? 0.6 : 0
        camera.vignettingPower = on ? 0.8 : 0
        camera.screenSpaceAmbientOcclusionIntensity = on ? 1.3 : 0
        camera.screenSpaceAmbientOcclusionRadius = 0.08
        if let real {
            let field = real.starfield(Int(number(view["stars"]) ?? 6000))
            scene.rootNode.addChildNode(field)
            stars = field
        }
    }
}
