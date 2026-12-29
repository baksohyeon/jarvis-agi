import AppKit
import SceneKit

final class Ship {
    let root = SCNNode(), hull: SCNNode, wings = SCNNode(), plume: SCNNode, halo: SCNNode, lamp: SCNNode
    let glowMat = light(ice, 0.8), jetMat = light(.white, 0.9), haloMat = light(warm, 0.9)
    var skins: [SCNMaterial] = [], flameSent: Float = .nan, beatSent: Float = .nan, lit = false
    init() {
        let cone = SCNCone(topRadius: 0.026, bottomRadius: 0.072, height: 0.26); cone.radialSegmentCount = 16; cone.heightSegmentCount = 2
        hull = drawn(cone, ice)
        for side in [Float(-1), Float(1)] {
            let w = drawn(SCNBox(width: 0.17, height: 0.009, length: 0.075, chamferRadius: 0), ice)
            w.simdPosition = [side * 0.083, -0.03, 0.004]
            w.simdEulerAngles = [0, side * 0.34, side * 0.14]
            wings.addChildNode(w)
        }
        lamp = SCNNode(geometry: SCNSphere(radius: 0.013)); lamp.geometry!.materials = [light(.white, 0.85)]
        lamp.simdPosition = [0, 0.132, 0]
        [hull, wings, lamp].forEach(root.addChildNode)
        for side in [Float(-1), Float(1)] {
            let c = SCNCylinder(radius: 0.024, height: 0.036); c.radialSegmentCount = 12; c.materials = [jetMat]
            let n = SCNNode(geometry: c); n.simdPosition = [side * 0.03, -0.142, 0]; root.addChildNode(n)
        }
        let p = SCNCone(topRadius: 0.024, bottomRadius: 0.003, height: 1); p.radialSegmentCount = 12; p.heightSegmentCount = 1; p.materials = [glowMat]
        plume = SCNNode(geometry: p); plume.pivot = SCNMatrix4MakeTranslation(0, -0.5, 0); plume.simdPosition = [0, -0.158, 0]; plume.isHidden = true
        let r = SCNTorus(ringRadius: 0.145, pipeRadius: 0.0032); r.ringSegmentCount = 28; r.pipeSegmentCount = 6; r.materials = [haloMat]
        halo = SCNNode(geometry: r); halo.simdEulerAngles = [1.15, 0, 0]; halo.isHidden = true
        root.addChildNode(plume); root.addChildNode(halo)
        root.enumerateHierarchy { n, _ in self.skins += n.geometry?.materials ?? [] }
    }
    func step(_ t: Float, _ glow: Float, _ busy: Bool, _ stuck: Bool, _ down: Float, _ seed: Float) {
        let flick = 0.8 + 0.2 * sin(t * 17 + seed * 2.7)
        let want = stuck ? 0 : busy ? glow * flick : (1 - down) * glow * flick * 0.5
        let flame = (max(0, min(1, want)) * 20).rounded() / 20
        if flame != flameSent {
            flameSent = flame
            plume.isHidden = flame < 0.05
            plume.simdScale = [1, 0.3 + 0.8 * flame, 1]
            glowMat.diffuse.contents = ice.blended(withFraction: CGFloat(1 - flame * 0.8), of: .black)
            jetMat.diffuse.contents = NSColor.white.blended(withFraction: CGFloat(1 - flame), of: .black)
        }
        if stuck != lit { lit = stuck; halo.isHidden = !stuck }
        if stuck {
            let beat = ((0.5 + 0.5 * sin(t * 4.5 + seed)) * 12).rounded() / 12
            if beat != beatSent {
                beatSent = beat
                halo.simdScale = SIMD3(repeating: 1 + 0.4 * beat)
                haloMat.diffuse.contents = warm.blended(withFraction: CGFloat(1 - (0.4 + 0.6 * beat)), of: .black)
            }
        }
    }
}
