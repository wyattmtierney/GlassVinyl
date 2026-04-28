import SwiftUI
import AVFoundation

struct RecordView: View {
    @Environment(RecordingSession.self) private var session
    @StateObject private var engine = AudioEngine()

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                pageHeader

                waveformCard

                HStack(spacing: 16) {
                    durationDisplay
                    Spacer()
                    levelMeters
                }
                .padding(.horizontal, 4)

                deviceCard

                controlsRow
            }
            .padding(32)
        }
        .onDisappear {
            if engine.state != .idle { engine.stopRecording() }
        }
    }

    // MARK: - Subviews

    private var pageHeader: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if engine.state == .recording {
                    PulsingDot(color: .red)
                }
                Text("Record")
                    .font(.grooveTitle)
            }
            Text("24-bit · 96 kHz · WAV")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 16)
    }

    private var waveformCard: some View {
        WaveformRenderer(
            samples: engine.waveformSamples,
            isActive: engine.state == .recording,
            accentColor: session.ambientColor
        )
        .frame(height: 180)
        .padding(20)
        .glassCard()
        .animation(.easeInOut(duration: 0.3), value: engine.state)
    }

    private var durationDisplay: some View {
        Text(formatDuration(engine.duration))
            .font(.grooveMono)
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(.linear(duration: 0.1), value: engine.duration)
    }

    private var levelMeters: some View {
        VStack(alignment: .trailing, spacing: 6) {
            LevelMeterBar(level: engine.inputLevels.first ?? 0, label: "L")
            LevelMeterBar(level: engine.inputLevels.count > 1 ? engine.inputLevels[1] : 0, label: "R")
        }
        .frame(width: 200)
    }

    private var deviceCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "hifi.speaker.fill")
                .font(.title3)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Input Device")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if engine.devices.isEmpty {
                    Text("No input devices detected")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("", selection: $engine.selectedDevice) {
                        ForEach(engine.devices) { device in
                            Text(device.name).tag(Optional(device))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
            }

            Spacer()

            Button {
                engine.enumerateDevices()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .glassCard()
    }

    private var controlsRow: some View {
        GlassEffectContainer(spacing: 12) {
            switch engine.state {
            case .idle:
                ControlButton(label: "Record", icon: "circle.fill", tint: .red) {
                    Task {
                        do {
                            try await engine.startRecording()
                            session.recordingURL = engine.recordingURL
                        } catch {
                            print("Recording start error: \(error)")
                        }
                    }
                }

            case .recording:
                ControlButton(label: "Pause", icon: "pause.fill", tint: .yellow) {
                    engine.pauseRecording()
                }
                ControlButton(label: "Stop", icon: "stop.fill", tint: .primary) {
                    engine.stopRecording()
                    session.recordingURL = engine.recordingURL
                    session.recordingDuration = engine.duration
                    session.save()
                }

            case .paused:
                ControlButton(label: "Resume", icon: "record.circle", tint: .red) {
                    engine.resumeRecording()
                }
                ControlButton(label: "Stop", icon: "stop.fill", tint: .primary) {
                    engine.stopRecording()
                    session.recordingURL = engine.recordingURL
                    session.recordingDuration = engine.duration
                    session.save()
                }
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: - Helpers

    private func formatDuration(_ t: TimeInterval) -> String {
        let h = Int(t) / 3600
        let m = (Int(t) % 3600) / 60
        let s = Int(t) % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Level meter

private struct LevelMeterBar: View {
    let level: Float    // 0–1 linear
    let label: String

    private let segments = 24

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 10)

            ForEach(0..<segments, id: \.self) { i in
                let threshold = Float(i) / Float(segments)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(segmentColor(i).opacity(level > threshold ? 1.0 : 0.12))
                    .frame(width: 6, height: 14)
                    .animation(.easeOut(duration: 0.04), value: level)
            }
        }
    }

    private func segmentColor(_ seg: Int) -> Color {
        let r = Double(seg) / Double(segments)
        if r < 0.65 { return .green }
        if r < 0.85 { return .yellow }
        return .red
    }
}

// MARK: - Glass control button

private struct ControlButton: View {
    let label: String
    let icon: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                Text(label)
                    .fontWeight(.medium)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
        .glassEffect()
    }
}

#Preview {
    RecordView()
        .environment(RecordingSession())
        .frame(width: 800, height: 600)
        .background(.black)
}
