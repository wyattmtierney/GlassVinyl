import AVFoundation
import SwiftUI

struct CleanupView: View {
    @Environment(RecordingSession.self) private var session

    @State private var clickThreshold: Double = 0.15
    @State private var noiseStrength: Double = 1.0
    @State private var applyHumFilter = true
    @State private var isProcessing = false
    @State private var processingProgress: Double = 0
    @State private var noiseProfileSelected = false
    @State private var noiseProfileStart: Double = 0
    @State private var noiseProfileDuration: Double = 2.0
    @State private var showBeforeAfter = false
    @State private var useAfterWaveform = false
    @State private var errorMessage: String?

    // Mock waveforms for before/after display until real processing populates them
    @State private var originalSamples: [Float] = []
    @State private var processedSamples: [Float] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                pageHeader
                sourceFileCard

                if session.recordingURL != nil {
                    waveformComparisonCard
                    clickPopCard
                    noiseReductionCard
                    humFilterCard
                    applyButton
                }
            }
            .padding(32)
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        VStack(spacing: 6) {
            Text("Clean")
                .font(.grooveTitle)
            Text("Non-destructive — original WAV is always preserved")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 16)
    }

    // MARK: - Source file

    private var sourceFileCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Source Recording")
                    .font(.caption).foregroundStyle(.secondary)
                Text(session.recordingURL?.lastPathComponent ?? "No recording yet")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if session.recordingURL == nil {
                Text("Record a side first →")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .glassCard()
    }

    // MARK: - Before / after waveforms

    private var waveformComparisonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Waveform Comparison")
                Spacer()
                Toggle("Show processed", isOn: $useAfterWaveform)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(.purple)
            }

            WaveformRenderer(
                samples: useAfterWaveform && !processedSamples.isEmpty ? processedSamples : originalSamples,
                isActive: false,
                accentColor: useAfterWaveform ? .green : .purple
            )
            .frame(height: 120)
            .animation(.easeInOut(duration: 0.4), value: useAfterWaveform)
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Click & pop

    private var clickPopCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Click & Pop Removal")

            HStack {
                Text("Threshold")
                Spacer()
                Text(String(format: "%.2f", clickThreshold))
                    .foregroundStyle(.secondary)
                    .font(.caption.monospacedDigit())
            }
            Slider(value: $clickThreshold, in: 0.01...0.5, step: 0.01)
                .tint(.purple)

            Text("Lower threshold removes more clicks but may affect transients.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Noise reduction

    private var noiseReductionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Noise Reduction")

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Noise Profile")
                        .font(.callout)
                    Text(noiseProfileSelected
                         ? String(format: "%.1fs – %.1fs", noiseProfileStart, noiseProfileStart + noiseProfileDuration)
                         : "Select a quiet region as noise sample")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(noiseProfileSelected ? "Re-select" : "Select Region") {
                    // TODO: open region picker overlay on the waveform
                    noiseProfileSelected = true
                }
                .buttonStyle(.plain)
                .liquidGlass(cornerRadius: 8)
                .padding(6)
            }

            if noiseProfileSelected {
                HStack {
                    Text("Strength")
                    Spacer()
                    Text(String(format: "%.1f×", noiseStrength))
                        .foregroundStyle(.secondary)
                        .font(.caption.monospacedDigit())
                }
                Slider(value: $noiseStrength, in: 0.1...2.0, step: 0.1)
                    .tint(.purple)
            }
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Hum filter

    private var humFilterCard: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hum / Rumble Filter")
                    .font(.callout)
                Text("High-pass at 20 Hz — removes motor rumble and sub-sonic noise")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: $applyHumFilter)
                .toggleStyle(.switch)
                .tint(.purple)
                .labelsHidden()
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Apply button

    private var applyButton: some View {
        Button {
            applyProcessing()
        } label: {
            HStack(spacing: 10) {
                if isProcessing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "wand.and.sparkles")
                }
                Text(isProcessing ? "Processing…" : "Apply Cleanup")
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .buttonStyle(.plain)
        .glassEffect()
        .disabled(isProcessing || session.recordingURL == nil)

        .overlay(alignment: .bottom) {
            if isProcessing {
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.purple.opacity(0.6))
                        .frame(width: g.size.width * processingProgress)
                        .frame(height: 3, alignment: .bottom)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    // MARK: - Processing

    private func applyProcessing() {
        guard let sourceURL = session.recordingURL else { return }
        isProcessing = true
        processingProgress = 0

        Task.detached(priority: .userInitiated) {
            // Load samples from the source WAV
            guard let samples = loadSamples(from: sourceURL) else {
                await MainActor.run { isProcessing = false }
                return
            }
            await MainActor.run { processingProgress = 0.2 }

            var result = samples

            if await MainActor.run(body: { applyHumFilter }) {
                result = DSPProcessor.applyHighPassFilter(to: result)
            }
            await MainActor.run { processingProgress = 0.5 }

            let threshold = await MainActor.run { Float(clickThreshold) }
            result = DSPProcessor.removeClicks(from: result, threshold: threshold)
            await MainActor.run { processingProgress = 0.8 }

            let processedURL = makeProcessedURL(from: sourceURL)
            writeSamples(result, to: processedURL, referenceURL: sourceURL)
            await MainActor.run { processingProgress = 1.0 }

            await MainActor.run {
                session.processedURL = processedURL
                processedSamples = downsample(result, to: 1024)
                originalSamples  = downsample(samples, to: 1024)
                isProcessing = false
                session.save()
            }
        }
    }

    // MARK: - File helpers

    nonisolated private func loadSamples(from url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: file.fileFormat.sampleRate,
                                         channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil,
              let data = buffer.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    }

    nonisolated private func writeSamples(_ samples: [Float], to url: URL, referenceURL: URL) {
        guard let refFile = try? AVAudioFile(forReading: referenceURL) else { return }
        let format = refFile.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                             frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buffer.floatChannelData else { return }
        for i in 0..<samples.count { data[0][i] = samples[i] }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        guard let outFile = try? AVAudioFile(forWriting: url, settings: format.settings) else { return }
        try? outFile.write(from: buffer)
    }

    nonisolated private func makeProcessedURL(from url: URL) -> URL {
        let base = url.deletingPathExtension()
        return base.appendingPathExtension("cleaned.wav")
    }

    private func downsample(_ samples: [Float], to count: Int) -> [Float] {
        guard samples.count > count else { return samples }
        let stride = samples.count / count
        return (0..<count).map { samples[$0 * stride] }
    }
}

#Preview {
    CleanupView()
        .environment(RecordingSession())
        .frame(width: 800, height: 700)
        .background(.black)
}
