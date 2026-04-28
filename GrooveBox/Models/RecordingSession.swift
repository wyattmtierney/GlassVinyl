import Foundation
import SwiftUI
import Observation

@Observable
final class RecordingSession {

    // MARK: - Recording
    var recordingURL: URL?
    var processedURL: URL?   // post-cleanup copy
    var recordingDuration: TimeInterval = 0

    // MARK: - Track splitting
    var trackSplits: [TrackSplit] = []

    // MARK: - Metadata
    var albumMetadata: AlbumMetadata = AlbumMetadata()

    // MARK: - Ambient UI color derived from album art
    var ambientColor: Color = .purple

    // MARK: - Persistence
    private static let saveURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("GrooveBox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("session.json")
    }()

    init() {
        load()
    }

    func updateAmbientColor() {
        let derived = albumMetadata.dominantColor
        withAnimation(.easeInOut(duration: 1.5)) {
            ambientColor = derived
        }
    }

    // MARK: - Persistence

    func save() {
        let snapshot = SessionSnapshot(
            recordingURLPath: recordingURL?.path,
            processedURLPath: processedURL?.path,
            recordingDuration: recordingDuration,
            trackSplits: trackSplits,
            albumMetadata: albumMetadata
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: Self.saveURL)
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.saveURL),
              let snapshot = try? JSONDecoder().decode(SessionSnapshot.self, from: data) else { return }
        if let path = snapshot.recordingURLPath { recordingURL = URL(fileURLWithPath: path) }
        if let path = snapshot.processedURLPath { processedURL = URL(fileURLWithPath: path) }
        recordingDuration = snapshot.recordingDuration
        trackSplits = snapshot.trackSplits
        albumMetadata = snapshot.albumMetadata
        updateAmbientColor()
    }

    func reset() {
        recordingURL = nil
        processedURL = nil
        recordingDuration = 0
        trackSplits = []
        albumMetadata = AlbumMetadata()
        ambientColor = .purple
        try? FileManager.default.removeItem(at: Self.saveURL)
    }
}

private struct SessionSnapshot: Codable {
    var recordingURLPath: String?
    var processedURLPath: String?
    var recordingDuration: TimeInterval
    var trackSplits: [TrackSplit]
    var albumMetadata: AlbumMetadata
}
