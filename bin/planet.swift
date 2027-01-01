import AppKit
import SceneKit

struct PlanetFolder { var name = "", bytes = 0.0 }
struct PlanetTest { var name = "", file = "" }

struct PlanetRand {
    var s: UInt64
    init(_ text: String) {
        var h: UInt64 = 1469598103934665603
        for b in text.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        s = h | 1
    }
    mutating func unit() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / 9007199254740992 }
    mutating func spread(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
}

func planetRun(_ root: String, _ args: [String]) -> (Int32, Data) {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["git", "-C", root] + args
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, Data()) }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, data)
}

func planetFolders(_ root: String) -> ([PlanetFolder], Int, Double) {
    let (code, data) = planetRun(root, ["ls-files", "-z"])
    guard code == 0 else { return ([], 0, 0) }
    let fm = FileManager.default
    var sums: [String: Double] = [:], files = 0, total = 0.0
    for raw in String(decoding: data, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: true) {
        let path = String(raw), size = ((try? fm.attributesOfItem(atPath: root + "/" + path))?[.size] as? NSNumber)?.doubleValue ?? 0
        sums[path.contains("/") ? String(path.prefix(while: { $0 != "/" })) : "(root)", default: 0] += size
        files += 1
        total += size
    }
    let folders: [PlanetFolder] = sums.map { PlanetFolder(name: $0.key, bytes: $0.value) }
    let sorted: [PlanetFolder] = folders.sorted { (a: PlanetFolder, b: PlanetFolder) -> Bool in
        a.bytes == b.bytes ? a.name < b.name : a.bytes > b.bytes
    }
    return (Array(sorted.prefix(8)), files, total)
}

final class PlanetReport: NSObject, XMLParserDelegate {
    var tests: [PlanetTest] = [], current: PlanetTest?
    var failing = false
    func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if name == "testcase" { current = PlanetTest(name: a["name"] ?? "", file: a["file"] ?? a["classname"] ?? ""); failing = false }
        else if name == "failure" || name == "error" { failing = true }
    }
    func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "testcase" {
            if failing, let c = current, !c.name.isEmpty || !c.file.isEmpty { tests.append(c) }
            current = nil; failing = false
        }
    }
}

func planetReport(_ path: String, _ root: String) -> (tests: [PlanetTest], found: Bool) {
    let full = path.hasPrefix("/") ? path : root + "/" + path
    guard let data = FileManager.default.contents(atPath: full) else { return ([], false) }
    let sink = PlanetReport(), parser = XMLParser(data: data)
    parser.delegate = sink
    _ = parser.parse()
    var seen = Set<String>()
    return (sink.tests.filter { seen.insert($0.file + "\u{1}" + $0.name).inserted }, true)
}

func planetHome(_ file: String, _ folders: [PlanetFolder]) -> Int? {
    for bit in file.split(whereSeparator: { $0 == "/" || $0 == "." }).map(String.init) {
        if let i = folders.firstIndex(where: { $0.name == bit }) { return i }
    }
    return folders.firstIndex { $0.name == "(root)" }
}

func planetTurn(_ d: SIMD3<Double>) -> [Double] {
    [90 - asin(max(-1, min(1, d.y))) * 180 / Double.pi, atan2(d.x, d.z) * 180 / Double.pi, 0]
}

func planetOn(_ c: SIMD3<Double>, _ u: SIMD3<Double>, _ v: SIMD3<Double>, _ r: Double, _ t: Double) -> SIMD3<Double> {
    simd_normalize(c * cos(r) + (u * cos(t) + v * sin(t)) * sin(r))
}

func planetSpot(_ i: Int) -> (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) {
    let a = ((Double(i) * 0.6180339887).truncatingRemainder(dividingBy: 1) - 0.5) * 2.3
    let lat = ((Double(i) * 0.7548776662 + 0.31).truncatingRemainder(dividingBy: 1) - 0.5) * 1.15
    let c = SIMD3<Double>(cos(lat) * sin(a), sin(lat), cos(lat) * cos(a))
    let u = simd_normalize(simd_cross(c, SIMD3<Double>(0, 1, 0.0001)))
    return (c, u, simd_cross(c, u))
}

func planetGrid() -> [Json] {
    var parts: [Json] = []
    for lat in [-62.0, -31, 0, 31, 62] {
        let p = (0..<64).map { i -> [Double] in
            let a = Double(i) / 64 * 2 * .pi, k = cos(lat * .pi / 180)
            return [k * sin(a), sin(lat * .pi / 180), k * cos(a)]
        }
        parts.append(["name": "Ocean", "shape": "path", "points": p + [p[0]]])
    }
    for lon in stride(from: 0.0, to: 180, by: 30) {
        let p = (0..<64).map { i -> [Double] in
            let a = Double(i) / 64 * 2 * .pi, k = cos(a)
            return [k * sin(lon * .pi / 180), sin(a), k * cos(lon * .pi / 180)]
        }
        parts.append(["name": "Ocean", "shape": "path", "points": p + [p[0]]])
    }
    return parts
}

func planetParts(_ folders: [PlanetFolder], _ total: Double, _ tests: [PlanetTest]) -> [Json] {
    var parts = planetGrid(), bases: [(c: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>, rho: Double)] = []
    let n = Double(max(1, folders.count))
    for (i, f) in folders.enumerated() {
        let (c, u, v) = planetSpot(i)
        let share = total > 0 ? max(0.0005, f.bytes / total) : 1 / n, rho = 0.10 + 0.30 * share.squareRoot()
        bases.append((c, u, v, rho))
        let count = max(4, Int((150 * share).rounded())), tile = (Double.pi * rho * rho / Double(count)).squareRoot() * 0.92
        var rand = PlanetRand(f.name)
        let phase = rand.spread(0, 2 * Double.pi)
        for k in 0..<count {
            let d = planetOn(c, u, v, rho * ((Double(k) + 0.5) / Double(count)).squareRoot() * rand.spread(0.86, 1.04), Double(k) * 2.39996 + phase + rand.spread(-0.3, 0.3))
            let w = tile * rand.spread(0.7, 1.15), h = tile * rand.spread(0.35, 1.1)
            parts.append(["name": f.name, "shape": "box", "size": [w, h, w], "at": [d.x * (1 + h * 0.5), d.y * (1 + h * 0.5), d.z * (1 + h * 0.5)], "turn": planetTurn(d)])
        }
    }
    var tally: [Int: Int] = [:], placed: [(Int, PlanetTest)] = []
    for t in tests { if let i = planetHome(t.file, folders) { tally[i, default: 0] += 1; placed.append((i, t)) } }
    var rand = PlanetRand("volcanoes")
    for (j, pair) in placed.prefix(16).enumerated() {
        let (i, t) = pair
        guard i < bases.count else { continue }
        let b = bases[i], d = planetOn(b.c, b.u, b.v, b.rho * rand.spread(0.1, 0.7), Double(j) * 2.39996 + rand.spread(0, 1))
        let hgt = 0.05 + 0.022 * Double(min(6, tally[i] ?? 1)), r = hgt * 0.62, lift = 1 + hgt * 0.5
        let name = String(t.name.prefix(60))
        parts.append(["name": name.isEmpty ? "Volcano" : name, "shape": "cone", "size": [0, r, hgt], "at": [d.x * lift, d.y * lift, d.z * lift], "turn": planetTurn(d), "color": "warm"])
    }
    return parts
}

func planetText(_ folders: [PlanetFolder], _ files: Int, _ total: Double, _ report: String, _ tests: [PlanetTest], _ found: Bool, _ parts: [Json]) -> String {
    let fmt = ByteCountFormatter()
    fmt.countStyle = .file
    var lines = ["\(files) files · \(fmt.string(fromByteCount: Int64(total)))"]
    for f in folders { lines.append("\(f.name) — \(fmt.string(fromByteCount: Int64(f.bytes))) · \(Int((f.bytes / max(1, total) * 100).rounded()))%") }
    if report.isEmpty { lines.append("no test report: no volcanoes") }
    else if !found { lines.append("no report file at \(report)") }
    else if tests.isEmpty { lines.append("no failing tests in \(report)") }
    else {
        lines.append("\(tests.count) failing tests · \(parts.filter { ($0["shape"] as? String) == "cone" }.count) volcanoes")
        for t in tests.prefix(6) { lines.append("· " + t.name) }
    }
    return lines.joined(separator: "\n")
}

var planetGeneration = 0

func planetSay(_ title: String, _ text: String) {
    if let at = info.panels.firstIndex(where: { $0.title == title && $0.text == text }) {
        let one = info.panels.remove(at: at)
        info.panels.append(one)
    } else {
        info.panels = Array((info.panels + [(id: nextPanel, title: title, text: text)]).suffix(4))
        nextPanel += 1
    }
}

func planetShow(_ o: Json) -> [String] {
    guard let raw = o["repo"] as? String, !raw.isEmpty else { return ["planet needs a repo path"] }
    let repo = (raw as NSString).expandingTildeInPath
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: repo, isDirectory: &isDir), isDir.boolValue else { return ["no folder at \(raw)"] }
    let report = (o["report"] as? String).map { ($0 as NSString).expandingTildeInPath } ?? ""
    planetGeneration += 1
    let token = planetGeneration
    DispatchQueue.global(qos: .userInitiated).async {
        let (code, data) = planetRun(repo, ["rev-parse", "--show-toplevel"])
        let root = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard code == 0, !root.isEmpty else {
            DispatchQueue.main.async { if token == planetGeneration { planetSay("Planet", "\(raw) is not a git repository") } }
            return
        }
        let (folders, files, total) = planetFolders(root)
        let (tests, found) = report.isEmpty ? ([], false) : planetReport(report, root)
        let parts = planetParts(folders, total, tests), text = planetText(folders, files, total, report, tests, found, parts)
        let key = "planet|\(root)|\(files)|\(Int(total))|\(report)|\(tests.count)|" + folders.map { $0.name + ":" + String(Int($0.bytes)) }.joined(separator: ",")
        let title = (root as NSString).lastPathComponent
        DispatchQueue.main.async {
            guard token == planetGeneration else { return }
            guard !folders.isEmpty else { planetSay("Planet", "no tracked files in \(root)"); return }
            do { stage.show(try Model(["title": title, "parts": parts], key)) } catch { planetSay("Planet", "could not draw it: \(error.localizedDescription)"); return }
            planetSay("Planet", text)
        }
    }
    return []
}
