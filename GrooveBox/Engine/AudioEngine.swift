import AVFoundation
import CoreAudio
import Combine

// MARK: - AudioDevice model

struct AudioDevice: Identifiable, Equatable, Hashable {
    let id: AudioDeviceID
    let name: String
    let uid: String
}

// MARK: - Recording state

enum RecordingState: Equatable {
    case idle
    case recording
    case paused
}

// MARK: - Engine

@MainActor
final class AudioEngine: ObservableObject {

    @Published var devices: [AudioDevice] = []
    @Published var selectedDevice: AudioDevice?
    @Published var state: RecordingState = .idle
    @Published var duration: TimeInterval = 0
    @Published var inputLevels: [Float] = [0, 0]   // L / R, 0-1 linear
    @Published var waveformSamples: [Float] = Array(repeating: 0, count: 1024)
    @Published var recordingURL: URL?

    private var avEngine = AVAudioEngine()
    private var audioFile: AVAudioFile?
    private var startTime: Date?
    private var accumulatedDuration: TimeInterval = 0
    private var durationTimer: Timer?
    private let ringBuffer = RingBuffer<Float>(capacity: 8192)

    // Desired capture format (if device supports it)
    private let targetSampleRate: Double = 96_000
    private let targetChannels: AVAudioChannelCount = 2

    init() {
        Task { enumerateDevices() }
    }

    // MARK: Device enumeration

    func enumerateDevices() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size
        ) == noErr else { return }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids
        ) == noErr else { return }

        let found: [AudioDevice] = ids.compactMap { id in
            guard deviceHasInputs(id) else { return nil }
            let name = deviceName(id) ?? "Unknown Device"
            let uid  = deviceUID(id)  ?? UUID().uuidString
            return AudioDevice(id: id, name: name, uid: uid)
        }

        devices = found
        if selectedDevice == nil { selectedDevice = found.first }
    }

    // MARK: Recording lifecycle

    func startRecording() throws {
        avEngine = AVAudioEngine()
        let inputNode = avEngine.inputNode
        let hwFormat  = inputNode.outputFormat(forBus: 0)

        let outputURL = makeOutputURL()
        // Write at native hw format; export manager will transcode to target quality
        audioFile = try AVAudioFile(forWriting: outputURL, settings: hwFormat.settings)

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: hwFormat) { [weak self] buffer, _ in
            self?.handleTap(buffer)
        }

        try avEngine.start()
        startTime = Date()
        recordingURL = outputURL
        state = .recording
        startDurationTimer()
    }

    func pauseRecording() {
        guard state == .recording else { return }
        avEngine.pause()
        accumulatedDuration += Date().timeIntervalSince(startTime ?? Date())
        startTime = nil
        durationTimer?.invalidate()
        state = .paused
    }

    func resumeRecording() {
        guard state == .paused else { return }
        do {
            try avEngine.start()
            startTime = Date()
            state = .recording
            startDurationTimer()
        } catch {
            print("AudioEngine resume error: \(error)")
        }
    }

    func stopRecording() {
        avEngine.inputNode.removeTap(onBus: 0)
        avEngine.stop()
        durationTimer?.invalidate()
        if let start = startTime {
            accumulatedDuration += Date().timeIntervalSince(start)
        }
        duration = accumulatedDuration
        audioFile = nil
        accumulatedDuration = 0
        startTime = nil
        state = .idle
    }

    // MARK: Private helpers

    nonisolated private func handleTap(_ buffer: AVAudioPCMBuffer) {
        // Write to disk
        try? audioFile?.write(from: buffer)

        guard let data = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)

        // Compute peak levels per channel
        var levels = [Float](repeating: 0, count: channelCount)
        for ch in 0..<channelCount {
            var peak: Float = 0
            vDSP_maxmgv(data[ch], 1, &peak, vDSP_Length(frameCount))
            levels[ch] = peak
        }

        // Push left-channel samples into ring buffer for waveform
        let leftChannel = UnsafeBufferPointer(start: data[0], count: frameCount)
        ringBuffer.writeContentsOf(leftChannel)

        let snapshot = ringBuffer.read(count: 1024)

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.inputLevels = levels.count >= 2 ? [levels[0], levels[1]] : [levels[0], levels[0]]
            self.waveformSamples = snapshot
        }
    }

    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let start = self.startTime else { return }
            Task { @MainActor [weak self] in
                self?.duration = (self?.accumulatedDuration ?? 0) + Date().timeIntervalSince(start)
            }
        }
    }

    private func makeOutputURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("GrooveBox/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        let stamp = fmt.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent("Recording-\(stamp).wav")
    }

    // MARK: CoreAudio helpers

    private func deviceHasInputs(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > MemoryLayout<AudioBufferList>.size
    }

    private func deviceName(_ id: AudioDeviceID) -> String? {
        cfStringProperty(id, selector: kAudioDevicePropertyDeviceNameCFString)
    }

    private func deviceUID(_ id: AudioDeviceID) -> String? {
        cfStringProperty(id, selector: kAudioDevicePropertyDeviceUID)
    }

    private func cfStringProperty(_ id: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value as String
    }
}
