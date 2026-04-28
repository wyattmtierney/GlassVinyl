import AVFoundation
import SwiftUI

struct SplitView: View {
    @Environment(RecordingSession.self) private var session

    @State private var silenceThreshold: Double = 0.002
    @State private var minimumGapSeconds: Double = 2.0
    @State private var isDetecting = false
    @State private var selectedSplitID: UUID?
    @State private var waveformSamples: [Float] = []
    @State private var totalDuration: TimeInterval = 0
    @State private var editingTrack: TrackSplit?

    var body: some View {
        HStack(spacing: 0) {
            // Main waveform editor
            VStack(spacing: 16) {
                pageHeader
                waveformEditor
                detectionControls
            }
            .padding(24)
            .frame(maxWidth: .infinity)

            Divider()

            // Track list
            trackListPanel
                .frame(width: 260)
        }
        .onAppear { loadWaveform() }
    }

    // MARK: - Header

    private var pageHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Split Tracks")
                    .font(.grooveTitle)
                Text("Drag markers to adjust • Click + to add • Swipe to remove")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                detectSilences()
            } label: {
                Label("Auto-Detect", systemImage: "wand.and.stars")
                    .fontWeight(.medium)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .glassEffect()
            .disabled(isDetecting || waveformSamples.isEmpty)
        }
    }

    // MARK: - Interactive waveform

    private var waveformEditor: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // Background waveform
                WaveformRenderer(
                    samples: waveformSamples,
                    isActive: false,
                    accentColor: .blue
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)

                // Split markers
                ForEach(session.trackSplits) { split in
                    let x = xPosition(for: split.startTime, width: geo.size.width)
                    SplitMarker(
                        isSelected: selectedSplitID == split.id,
                        color: .blue
                    )
                    .position(x: x, y: geo.size.height / 2)
                    .gesture(
                        DragGesture()
                            .onChanged { val in
                                let newTime = timePosition(for: val.location.x, width: geo.size.width)
                                updateSplit(id: split.id, startTime: newTime)
                            }
                    )
                    .onTapGesture { selectedSplitID = split.id }
                }

                // Add split tap target (invisible, full width)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        let t = timePosition(for: loc.x, width: geo.size.width)
                        addSplit(at: t)
                    }
            }
        }
        .frame(height: 180)
        .glassCard()
    }

    // MARK: - Detection controls

    private var detectionControls: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Silence Threshold")
                    .font(.caption).foregroundStyle(.secondary)
                Slider(value: $silenceThreshold, in: 0.0001...0.02, step: 0.0001)
                    .tint(.blue)
                    .frame(width: 160)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Minimum Gap")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Slider(value: $minimumGapSeconds, in: 0.5...10.0, step: 0.5)
                        .tint(.blue)
                        .frame(width: 120)
                    Text("\(minimumGapSeconds, specifier: "%.1f")s")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isDetecting {
                ProgressView().controlSize(.small)
            }
        }
        .padding(16)
        .glassCard()
    }

    // MARK: - Track list panel

    private var trackListPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tracks")
                    .font(.title3.bold())
                Spacer()
                Text("\(session.trackSplits.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)

            Divider()

            if session.trackSplits.isEmpty {
                ContentUnavailableView(
                    "No Splits Yet",
                    systemImage: "scissors",
                    description: Text("Tap the waveform or use Auto-Detect")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedSplitID) {
                    ForEach(session.trackSplits) { split in
                        TrackSplitRow(split: split, onRename: { newTitle in
                            renameSplit(id: split.id, title: newTitle)
                        })
                        .tag(split.id)
                    }
                    .onDelete { indices in
                        session.trackSplits.remove(atOffsets: indices)
                        session.save()
                    }
                    .onMove { from, to in
                        session.trackSplits.move(fromOffsets: from, toOffset: to)
                        renumberTracks()
                        session.save()
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Track split row

    private struct TrackSplitRow: View {
        let split: TrackSplit
        let onRename: (String) -> Void
        @State private var isEditing = false
        @State private var editTitle = ""

        var body: some View {
            HStack(spacing: 10) {
                Text("\(split.trackNumber)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                if isEditing {
                    TextField("Title", text: $editTitle, onCommit: {
                        onRename(editTitle)
                        isEditing = false
                    })
                    .textFieldStyle(.plain)
                    .font(.callout)
                } else {
                    Text(split.title)
                        .font(.callout)
                        .lineLimit(1)
                }

                Spacer()
                Text(formatDuration(split.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                editTitle = split.title
                isEditing = true
            }
        }

        private func formatDuration(_ t: TimeInterval) -> String {
            let m = Int(t) / 60
            let s = Int(t) % 60
            return String(format: "%d:%02d", m, s)
        }
    }

    // MARK: - Logic

    private func detectSilences() {
        guard let url = session.processedURL ?? session.recordingURL else { return }
        isDetecting = true
        let capturedThreshold = silenceThreshold
        let capturedGap = minimumGapSeconds

        Task.detached(priority: .userInitiated) {
            guard let samples = loadSamples(from: url) else {
                await MainActor.run { isDetecting = false }
                return
            }
            let sr: Float = 44_100
            let minDuration = Int(Float(capturedGap) * sr)
            let regions = DSPProcessor.detectSilenceRegions(
                in: samples,
                threshold: Float(capturedThreshold),
                minimumDurationSamples: minDuration
            )

            // Each silence mid-point becomes a split boundary
            var splits: [TrackSplit] = []
            var prevEnd: TimeInterval = 0
            for (idx, region) in regions.enumerated() {
                let splitTime = Double(region.start + (region.end - region.start) / 2) / Double(sr)
                let end = Double(region.start) / Double(sr)
                splits.append(TrackSplit.placeholder(index: idx + 1, startTime: prevEnd, endTime: end))
                prevEnd = Double(region.end) / Double(sr)
            }
            // Final track to end of file
            let totalSec = Double(samples.count) / Double(sr)
            splits.append(TrackSplit.placeholder(index: splits.count + 1, startTime: prevEnd, endTime: totalSec))

            await MainActor.run {
                session.trackSplits = splits
                totalDuration = totalSec
                isDetecting = false
                session.save()
            }
        }
    }

    private func addSplit(at time: TimeInterval) {
        let clamped = max(0, min(time, totalDuration))
        // Find which existing track this falls into and split it
        guard let idx = session.trackSplits.firstIndex(where: { $0.startTime < clamped && $0.endTime > clamped }) else {
            return
        }
        let existing = session.trackSplits[idx]
        let first  = TrackSplit(startTime: existing.startTime, endTime: clamped,
                                title: existing.title, trackNumber: existing.trackNumber)
        let second = TrackSplit(startTime: clamped, endTime: existing.endTime,
                                title: "Track \(existing.trackNumber + 1)", trackNumber: existing.trackNumber + 1)
        session.trackSplits.remove(at: idx)
        session.trackSplits.insert(second, at: idx)
        session.trackSplits.insert(first, at: idx)
        renumberTracks()
        session.save()
    }

    private func updateSplit(id: UUID, startTime: TimeInterval) {
        guard let idx = session.trackSplits.firstIndex(where: { $0.id == id }) else { return }
        session.trackSplits[idx].startTime = max(0, min(startTime, totalDuration))
        session.save()
    }

    private func renameSplit(id: UUID, title: String) {
        guard let idx = session.trackSplits.firstIndex(where: { $0.id == id }) else { return }
        session.trackSplits[idx].title = title
        session.save()
    }

    private func renumberTracks() {
        for i in session.trackSplits.indices {
            session.trackSplits[i].trackNumber = i + 1
        }
    }

    // MARK: - Coordinate conversion

    private func xPosition(for time: TimeInterval, width: CGFloat) -> CGFloat {
        guard totalDuration > 0 else { return 0 }
        return CGFloat(time / totalDuration) * width
    }

    private func timePosition(for x: CGFloat, width: CGFloat) -> TimeInterval {
        guard width > 0 else { return 0 }
        return TimeInterval(x / width) * totalDuration
    }

    // MARK: - File loading

    private func loadWaveform() {
        guard let url = session.processedURL ?? session.recordingURL else { return }
        Task.detached(priority: .userInitiated) {
            guard let samples = loadSamples(from: url) else { return }
            let sr = 44_100.0
            let downsampled = stride(from: 0, to: samples.count, by: max(1, samples.count / 1024)).map { samples[$0] }
            await MainActor.run {
                waveformSamples = downsampled
                totalDuration = Double(samples.count) / sr
            }
        }
    }

    nonisolated private func loadSamples(from url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                      sampleRate: file.fileFormat.sampleRate,
                                      channels: 1, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil,
              let data = buf.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buf.frameLength)))
    }
}

// MARK: - Split marker view

private struct SplitMarker: View {
    let isSelected: Bool
    let color: Color

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2)
                .fill(isSelected ? color : color.opacity(0.7))
                .frame(width: isSelected ? 3 : 2, height: 160)

            Circle()
                .fill(isSelected ? color : color.opacity(0.7))
                .frame(width: 10, height: 10)
        }
        .shadow(color: color.opacity(0.5), radius: isSelected ? 6 : 2)
        .animation(.spring(duration: 0.2), value: isSelected)
    }
}

#Preview {
    SplitView()
        .environment(RecordingSession())
        .frame(width: 900, height: 600)
        .background(.black)
}
