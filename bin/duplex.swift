import AVFoundation
import CoreAudio
import IOKit
signal(SIGPIPE, SIG_DFL)

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
func fail(_ s: String) -> Never { log("error " + s); exit(1) }

func get<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ zero: T,
            _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var value = zero, size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
}
let system = AudioObjectID(kAudioObjectSystemObject)
func deviceName(_ id: AudioDeviceID) -> String {
    let name: Unmanaged<CFString>?? = get(id, kAudioObjectPropertyName, nil as Unmanaged<CFString>?)
    return (name ?? nil)?.takeRetainedValue() as String? ?? ""
}
func inputs() -> [AudioDeviceID] {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids)
    return ids.filter {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var n: UInt32 = 0
        return AudioObjectGetPropertyDataSize($0, &a, 0, nil, &n) == noErr && n > 0
    }
}

func kind(_ id: AudioDeviceID) -> UInt32 { get(id, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }
func lidClosed() -> Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    defer { IOObjectRelease(root) }
    return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0)?.takeRetainedValue() as? Bool ?? false
}
var wanted = CommandLine.arguments.dropFirst().first ?? "default"
let skipUSB = ProcessInfo.processInfo.environment["JARVIS_SKIP_USB"] == "1"
if wanted == "default", !skipUSB, var desk = inputs().first(where: { kind($0) == kAudioDeviceTransportTypeUSB }) {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &desk)
    wanted = deviceName(desk)
}
let usual: AudioDeviceID = get(system, kAudioHardwarePropertyDefaultInputDevice, 0) ?? 0
if wanted == "default", (kind(usual) == kAudioDeviceTransportTypeBuiltIn && lidClosed()) || (skipUSB && kind(usual) == kAudioDeviceTransportTypeUSB) {
    let others = inputs().filter { (kind($0) != kAudioDeviceTransportTypeBuiltIn || !lidClosed()) && !(skipUSB && kind($0) == kAudioDeviceTransportTypeUSB) && kind($0) != kAudioDeviceTransportTypeVirtual }
    guard let best = others.first(where: { kind($0) == kAudioDeviceTransportTypeBluetooth }) ?? others.first
    else { fail("맥북 덮개가 닫혀 있고 다른 마이크가 없습니다") }
    wanted = deviceName(best)
}
let output: AudioDeviceID = get(system, kAudioHardwarePropertyDefaultOutputDevice, 0) ?? 0
let transport: UInt32 = get(output, kAudioDevicePropertyTransportType, 0) ?? 0
let source: UInt32 = get(output, kAudioDevicePropertyDataSource, 0, kAudioObjectPropertyScopeOutput) ?? 0
let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
let headphones = bluetooth || source == 0x6864706e
let cancelEcho = ProcessInfo.processInfo.environment["JARVIS_AEC"].map { $0 == "1" } ?? !headphones

let deaf = ProcessInfo.processInfo.environment["JARVIS_DEAF"] == "1"
final class Playing {
    private let lock = NSLock()
    private var waiting = 0, ended = Date.distantPast
    func begin() { lock.withLock { waiting += 1 } }
    func end() { lock.withLock { waiting -= 1; ended = Date() } }
    var now: Bool { lock.withLock { waiting > 0 || Date().timeIntervalSince(ended) < 0.35 } }
}
let playing = Playing()
func withoutCanceller(_ why: String) -> Never {
    log("canceller \(why.prefix(90))")
    exit(4)
}
let engine = AVAudioEngine()
let speaker = cancelEcho ? engine : AVAudioEngine()
let player = AVAudioPlayerNode()
let mic = engine.inputNode
do {
    if cancelEcho {
        try mic.setVoiceProcessingEnabled(true)
        mic.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
    }
    if wanted != "default" {
        guard var id = inputs().first(where: { deviceName($0) == wanted }) else { fail("no microphone named \(wanted)") }
        let status = AudioUnitSetProperty(mic.audioUnit!, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                          cancelEcho ? 1 : 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        if status != noErr { fail("cannot use microphone \(wanted): \(status)") }
    }
} catch { withoutCanceller("\(error)") }

let voice = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
speaker.attach(player)
speaker.connect(player, to: speaker.mainMixerNode, format: voice)
if cancelEcho {
    let rate: Float64 = get(output, kAudioDevicePropertyNominalSampleRate, 0) ?? 48000
    speaker.connect(speaker.mainMixerNode, to: speaker.outputNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!)
}

let wire = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
var converter: AVAudioConverter?
mic.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
    let one = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1)!
    guard let from = buffer.floatChannelData,
          let mono = AVAudioPCMBuffer(pcmFormat: one, frameCapacity: buffer.frameLength) else { return }
    mono.frameLength = buffer.frameLength
    for i in 0..<Int(buffer.frameLength) { mono.floatChannelData![0][i] = from[0][i * buffer.stride] }
    if converter?.inputFormat != one { converter = AVAudioConverter(from: one, to: wire) }
    let room = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / one.sampleRate) + 32
    guard let converter, let out = AVAudioPCMBuffer(pcmFormat: wire, frameCapacity: room) else { return }
    var given = false
    converter.convert(to: out, error: nil) { _, status in
        status.pointee = given ? .noDataNow : .haveData
        given = true
        return mono
    }
    let sound = Data(bytes: out.int16ChannelData![0], count: Int(out.frameLength) * 2)
    FileHandle.standardOutput.write(deaf && playing.now ? Data(count: sound.count) : sound)
}
func start() {
    do {
        try engine.start()
        if speaker !== engine { try speaker.start() }
        player.play()
    } catch { cancelEcho ? withoutCanceller("\(error)") : fail("audio did not start: \(error)") }
}
start()
for e in [engine, speaker] {
    NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { _ in
        if !engine.isRunning || !speaker.isRunning { log("changed"); exit(3) }
    }
}
log("ready mic=\(wanted == "default" ? deviceName(usual) : wanted) echo=\(cancelEcho) deaf=\(deaf) out=\(deviceName(output)) rate=\(mic.outputFormat(forBus: 0).sampleRate)")

DispatchQueue.global().async {
    var turn = 0
    while let line = readLine() {
        if line == "stop" { turn += 1; player.stop(); player.play(); continue }
        if line == "pause" { player.pause(); continue }
        if line == "resume" { player.play(); continue }
        if line == "end" {
            let mine = turn, last = AVAudioPCMBuffer(pcmFormat: voice, frameCapacity: 240)!
            last.frameLength = 240
            player.scheduleBuffer(last, completionCallbackType: .dataPlayedBack) { _ in if mine == turn { log("done") } }
            continue
        }
        guard line.hasPrefix("play ") else { continue }
        do {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: String(line.dropFirst(5))))
            let raw = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: raw)
            var buffer = raw
            if raw.format.sampleRate != voice.sampleRate, let c = AVAudioConverter(from: raw.format, to: voice) {
                buffer = AVAudioPCMBuffer(pcmFormat: voice, frameCapacity: AVAudioFrameCount(Double(raw.frameLength) * voice.sampleRate / raw.format.sampleRate) + 64)!
                var given = false
                c.convert(to: buffer, error: nil) { _, s in s.pointee = given ? .endOfStream : .haveData; given = true; return raw }
            }
            playing.begin()
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in playing.end() }
        } catch { log("cannot play: \(error)") }
    }
    exit(0)
}
RunLoop.main.run()
