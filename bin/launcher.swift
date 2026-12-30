import Foundation
let restartLimit = 5, restartWindow = 600.0, restartPause: UInt32 = 3
let home = NSHomeDirectory(), log = home + "/Library/Logs/jarvis.log"
var environment = ProcessInfo.processInfo.environment
environment["PATH"] = [home + "/.local/bin", "/opt/homebrew/bin", home + "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
environment["LANG"] = "ko_KR.UTF-8"
if !FileManager.default.fileExists(atPath: log) { FileManager.default.createFile(atPath: log, contents: nil) }

func jarvis() -> Process {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    child.arguments = [Bundle.main.object(forInfoDictionaryKey: "JarvisProgram") as? String ?? home + "/jarvis-agi/bin/jarvis", "--alone"]
    child.environment = environment
    if let file = FileHandle(forWritingAtPath: log) { file.seekToEndOfFile(); child.standardError = file; child.standardOutput = file }
    child.standardInput = FileHandle.nullDevice
    return child
}
func note(_ text: String) {
    guard let file = FileHandle(forWritingAtPath: log) else { return }
    file.seekToEndOfFile()
    file.write("\(Date().formatted(.iso8601)) launcher: \(text)\n".data(using: .utf8)!)
    try? file.close()
}

let lock = NSLock()
var asked = false, child = jarvis(), crashes: [Date] = []
signal(SIGTERM, SIG_IGN)
let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
stop.setEventHandler { lock.withLock { asked = true; if child.isRunning { child.terminate() } } }
stop.resume()
while true {
    try lock.withLock { if !asked { try child.run() } }
    if asked && child.processIdentifier == 0 { exit(0) }
    child.waitUntilExit()
    let crashed = child.terminationReason == .uncaughtSignal || child.terminationStatus != 0
    if asked || !crashed { exit(child.terminationStatus) }
    crashes = crashes.filter { Date().timeIntervalSince($0) < restartWindow } + [Date()]
    note("Jarvis ended by \(child.terminationReason == .uncaughtSignal ? "signal" : "exit code") \(child.terminationStatus), \(crashes.count) in the last ten minutes")
    if crashes.count > restartLimit {
        note("gave up")
        let told = Process()
        told.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        told.arguments = ["-e", "display notification \"계속 꺼져서 다시 켜지 않습니다. ~/Library/Logs/jarvis.log 를 확인해 주세요\" with title \"자비스가 꺼졌습니다\""]
        try? told.run()
        told.waitUntilExit()
        exit(1)
    }
    sleep(restartPause)
    lock.withLock { child = jarvis() }
}
