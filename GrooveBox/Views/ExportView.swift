import SwiftUI

struct ExportView: View {
    @Environment(RecordingSession.self) private var session

    @State private var selectedFormat: ExportFormatOption = .alac
    @State private var aacBitrate: AACBitrate = .high
    @State private var outputDirectory: URL?
    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    @State private var exportedURLs: [URL] = []
    @State private var exportError: String?
    @State private var showDirectoryPicker = false

    enum ExportFormatOption: String, CaseIterable, Identifiable {
        case alac = "ALAC"
        case aac  = "AAC"
        var id: String { rawValue }
    }

    enum AACBitrate: Int, CaseIterable, Identifiable {
        case low    = 128_000
        case medium = 192_000
        case high   = 320_000
        var id: Int { rawValue }
        var label: String { "\(rawValue / 1000) kbps" }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                pageHeader
                readinessChecklist
                formatCard
                outputDirectoryCard
                exportButton
                if !exportedURLs.isEmpty { successCard }
            }
            .padding(32)
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        VStack(spacing: 6) {
            Text("Export")
                .font(.grooveTitle)
            Text("Encode · embed metadata · organize files")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 16)
    }

    // MARK: - Readiness checklist

    private var readinessChecklist: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Ready to Export")

            ChecklistRow(label: "Recording captured",
                         done: session.recordingURL != nil)
            ChecklistRow(label: "Tracks split (\(session.trackSplits.count) tracks)",
                         done: !session.trackSplits.isEmpty)
            ChecklistRow(label: "Album metadata set",
                         done: !session.albumMetadata.albumTitle.isEmpty)
            ChecklistRow(label: "Artwork fetched",
                         done: session.albumMetadata.artworkData != nil)
            ChecklistRow(label: "Output folder chosen",
                         done: outputDirectory != nil)
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Format card

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Format")

            GlassEffectContainer(spacing: 0) {
                ForEach(ExportFormatOption.allCases) { option in
                    Button {
                        selectedFormat = option
                    } label: {
                        HStack {
                            Image(systemName: selectedFormat == option ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedFormat == option ? .orange : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.rawValue).fontWeight(.medium)
                                Text(option == .alac ? "Lossless · ~20 MB/track" : "Compressed · configurable quality")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(14)
                    }
                    .buttonStyle(.plain)
                    if option != ExportFormatOption.allCases.last { Divider() }
                }
            }

            if selectedFormat == .aac {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Bitrate").font(.callout).foregroundStyle(.secondary)
                    Picker("", selection: $aacBitrate) {
                        ForEach(AACBitrate.allCases) { br in
                            Text(br.label).tag(br)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Output directory

    private var outputDirectoryCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Output Folder").font(.caption).foregroundStyle(.secondary)
                Text(outputDirectory?.path ?? "Not selected")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.callout)
            }
            Spacer()
            Button("Choose…") {
                chooseDirectory()
            }
            .buttonStyle(.plain)
            .liquidGlass(cornerRadius: 8)
            .padding(8)
        }
        .padding(16)
        .glassCard()
    }

    // MARK: - Export button

    private var exportButton: some View {
        VStack(spacing: 10) {
            Button {
                startExport()
            } label: {
                HStack(spacing: 10) {
                    if isExporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Text(isExporting ? "Exporting…" : "Export \(session.trackSplits.count) Tracks")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.plain)
            .glassEffect()
            .disabled(isExporting || !canExport)

            if isExporting {
                ProgressView(value: exportProgress)
                    .tint(.orange)
                    .animation(.easeInOut, value: exportProgress)
            }

            if let err = exportError {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Success card

    private var successCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Exported Files")

            ForEach(exportedURLs, id: \.path) { url in
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
                    } label: {
                        Image(systemName: "arrow.right.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Logic

    private var canExport: Bool {
        session.recordingURL != nil &&
        !session.trackSplits.isEmpty &&
        outputDirectory != nil
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Output Folder"
        if panel.runModal() == .OK {
            outputDirectory = panel.url
        }
    }

    private func startExport() {
        guard let source = session.processedURL ?? session.recordingURL,
              let outDir = outputDirectory else { return }

        let format: ExportFormat = selectedFormat == .alac ? .alac : .aac(bitrate: aacBitrate.rawValue)

        isExporting = true
        exportProgress = 0
        exportError = nil
        exportedURLs = []

        Task {
            do {
                let urls = try await ExportManager.exportAll(
                    sourceURL: source,
                    tracks: session.trackSplits,
                    metadata: session.albumMetadata,
                    format: format,
                    rootDirectory: outDir,
                    progressHandler: { p in
                        Task { @MainActor in exportProgress = p }
                    }
                )
                exportedURLs = urls
            } catch {
                exportError = error.localizedDescription
            }
            isExporting = false
        }
    }
}

// MARK: - Checklist row

private struct ChecklistRow: View {
    let label: String
    let done: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(done ? .green : .secondary)
                .imageScale(.medium)
            Text(label)
                .foregroundStyle(done ? .primary : .secondary)
        }
    }
}

#Preview {
    ExportView()
        .environment(RecordingSession())
        .frame(width: 700, height: 700)
        .background(.black)
}
