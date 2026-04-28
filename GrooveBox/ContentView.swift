import SwiftUI

enum PipelineStage: String, CaseIterable, Identifiable {
    case record  = "Record"
    case cleanup = "Clean"
    case split   = "Split"
    case tag     = "Tag"
    case export  = "Export"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .record:  return "circle.fill"
        case .cleanup: return "wand.and.sparkles"
        case .split:   return "scissors"
        case .tag:     return "tag.fill"
        case .export:  return "square.and.arrow.up"
        }
    }
}

struct ContentView: View {
    @State private var session = RecordingSession()
    @State private var selectedStage: PipelineStage = .record

    var body: some View {
        NavigationSplitView {
            SidebarView(selectedStage: $selectedStage)
                .environment(session)
        } detail: {
            ZStack {
                AmbientBackground(color: session.ambientColor)
                    .ignoresSafeArea()

                Group {
                    switch selectedStage {
                    case .record:  RecordView()
                    case .cleanup: CleanupView()
                    case .split:   SplitView()
                    case .tag:     MetadataView()
                    case .export:  ExportView()
                    }
                }
                .environment(session)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.25), value: selectedStage)
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Binding var selectedStage: PipelineStage
    @Environment(RecordingSession.self) private var session

    var body: some View {
        List(PipelineStage.allCases, selection: $selectedStage) { stage in
            Label(stage.rawValue, systemImage: stage.systemImage)
                .foregroundStyle(
                    selectedStage == stage ? stage.accentColor : .primary
                )
                .badge(badge(for: stage).map { Text(verbatim: "\($0)") })
        }
        .listStyle(.sidebar)
        .navigationTitle("GrooveBox")
        .safeAreaInset(edge: .bottom) {
            sessionSummary
                .padding(12)
        }
    }

    private var sessionSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url = session.recordingURL {
                Label {
                    Text(url.deletingPathExtension().lastPathComponent)
                        .lineLimit(1)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "waveform")
                        .foregroundStyle(.secondary)
                        .imageScale(.small)
                }
            }
            if !session.albumMetadata.albumTitle.isEmpty {
                Label {
                    Text(session.albumMetadata.albumTitle)
                        .lineLimit(1)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                        .imageScale(.small)
                }
            }

            Button(role: .destructive) {
                session.reset()
            } label: {
                Label("New Session", systemImage: "plus.circle")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func badge(for stage: PipelineStage) -> Int? {
        switch stage {
        case .split:  return session.trackSplits.isEmpty ? nil : session.trackSplits.count
        default:      return nil
        }
    }
}

// MARK: - Ambient background

struct AmbientBackground: View {
    let color: Color

    var body: some View {
        ZStack {
            Color.black
            RadialGradient(
                colors: [color.opacity(0.35), color.opacity(0.05), .clear],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 600
            )
            RadialGradient(
                colors: [color.opacity(0.15), .clear],
                center: .bottomLeading,
                startRadius: 0,
                endRadius: 400
            )
        }
        .animation(.easeInOut(duration: 1.8), value: color)
    }
}

#Preview {
    ContentView()
        .frame(width: 1100, height: 720)
}
