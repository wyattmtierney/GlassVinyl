import AVFoundation
import Accelerate
import AudioToolbox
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

// MARK: - Errors

enum RecordingError: LocalizedError {
    case permissionDenied
    case noInputDevice

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Microphone access denied. Enable it in System Settings › Privacy & Security › Microphone."
        case .noInputDevice:
            return "No audio input device available."
        }
    }
}

// MARK: - Engine

@MainActor
final class AudioEngine: ObservableObject {

    @Published var devices: [AudioDevice] = []
    @Published var selectedDevice: AudioDevice?
    @Published var state: RecordingState = .idle
    @Published var duration: TimeInterval = 0
    @Published var inputLevels: [Float] = [0, 0]
    @Published var waveformSamples: [Float] = Array(repeating: 0, count: 1024)
    @Published var recordingURL: URL?

    private var avEngine = AVAudioEngine()
    nonisolated(unsafe) private var audioFile: AVAudioFile?
    private var startTime: Date?
    private var accumulatedDuration: TimeInterval = 0
    private var durationTimer: Timer?
    nonisolated(unsafe) private let ringBuffer = RingBuffer<Float>(capacity: 8192)

    // Serial queue for disk I/O — keeps writes off the real-time render thread
    nonisolated(unsafe) private let diskWriteQueue = DispatchQueue(
        label: "com.groovebox.diskwrite", qos: .utility
    )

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

    func startRecording() async throws {
        // Request microphone permission if not yet determined
        let permission = AVAudioApplication.shared.recordPermission
        if permission == .undetermined {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard granted else { throw RecordingError.permissionDenied }
        } else {
            guard permission == .granted else { throw RecordingError.permissionDenied }
        }

        avEngine = AVAudioEngine()
        let inputNode = avEngine.inputNode

        // Wire the selected device before querying formats
        if let device = selectedDevice {
            applyInputDevice(device, to: inputNode)
        }

        let hwFormat = inputNode.outputFormat(forBus: 0)
        let outputURL = makeOutputURL()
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
        diskWriteQueue.sync { self.audioFile = nil }  // drain pending writes first
        accumulatedDuration = 0
        startTime = nil
        state = .idle
    }

    // MARK: Tap handler (runs on the real-time render thread)

    nonisolated private func handleTap(_ buffer: AVAudioPCMBuffer) {
        // Copy buffer and write to disk on a utility queue — never block the render thread
        if let file = audioFile, let copy = buffer.copy() as? AVAudioPCMBuffer {
            diskWriteQueue.async {
                try? file.write(from: copy)
            }
        }

        guard let data = buffer.floatChannelData else { return }
        let frameCount  = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)

        var levels = [Float](repeating: 0, count: channelCount)
        for ch in 0..<channelCount {
            var peak: Float = 0
            vDSP_maxmgv(data[ch], 1, &peak, vDSP_Length(frameCount))
            levels[ch] = peak
        }

        let leftChannel = UnsafeBufferPointer(start: data[0], count: frameCount)
        ringBuffer.writeContentsOf(leftChannel)
        let snapshot = ringBuffer.read(count: 1024)

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.inputLevels = levels.count >= 2 ? [levels[0], levels[1]] : [levels[0], levels[0]]
            self.waveformSamples = snapshot
        }
    }

    // MARK: Device switching

    private func applyInputDevice(_ device: AudioDevice, to inputNode: AVAudioInputNode) {
        guard let audioUnit = inputNode.audioUnit else { return }
        var deviceID = device.id
        AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
    }

    // MARK: Duration timer

    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let start = self.startTime else { return }
            Task { @MainActor [weak self] in
                self?.duration = (self?.accumulatedDuration ?? 0) + Date().timeIntervalSince(start)
            }
        }
    }

    // MARK: Helpers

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
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size > 0 else { return false }

        let ptr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { ptr.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, ptr) == noErr else {
            return false
        }
        return ptr.load(as: AudioBufferList.self).mNumberBuffers > 0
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
