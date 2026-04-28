import AVFoundation
import Foundation

enum ExportFormat {
    case alac
    case aac(bitrate: Int)   // e.g. 128_000, 192_000, 320_000

    var fileExtension: String {
        switch self {
        case .alac:  return "m4a"
        case .aac:   return "m4a"
        }
    }

    var formatID: AudioFormatID {
        switch self {
        case .alac: return kAudioFormatAppleLossless
        case .aac:  return kAudioFormatMPEG4AAC
        }
    }
}

struct ExportJob {
    let sourceURL: URL
    let track: TrackSplit
    let metadata: AlbumMetadata
    let format: ExportFormat
    let outputDirectory: URL
}

actor ExportManager {

    // MARK: - Public API

    /// Export all tracks for a session, placing output into /Artist/Album/.
    static func exportAll(
        sourceURL: URL,
        tracks: [TrackSplit],
        metadata: AlbumMetadata,
        format: ExportFormat,
        rootDirectory: URL,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> [URL] {
        let safeArtist = sanitize(metadata.artist.isEmpty ? "Unknown Artist" : metadata.artist)
        let safeAlbum  = sanitize(metadata.albumTitle.isEmpty ? "Untitled Album" : metadata.albumTitle)
        let outputDir  = rootDirectory.appendingPathComponent("\(safeArtist)/\(safeAlbum)", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        var results: [URL] = []
        for (i, track) in tracks.enumerated() {
            let url = try await exportTrack(
                sourceURL: sourceURL,
                track: track,
                metadata: metadata,
                format: format,
                outputDirectory: outputDir
            )
            results.append(url)
            await MainActor.run { progressHandler(Double(i + 1) / Double(tracks.count)) }
        }
        return results
    }

    // MARK: - Single track export

    static func exportTrack(
        sourceURL: URL,
        track: TrackSplit,
        metadata: AlbumMetadata,
        format: ExportFormat,
        outputDirectory: URL
    ) async throws -> URL {
        let safeTitle = sanitize(track.title.isEmpty ? "Track \(track.trackNumber)" : track.title)
        let filename  = String(format: "%02d %@.%@", track.trackNumber, safeTitle, format.fileExtension)
        let outputURL = outputDirectory.appendingPathComponent(filename)

        // Load source asset
        let asset = AVURLAsset(url: sourceURL)
        guard let assetTrack = try await asset.loadTracks(withMediaType: .audio).first else {
            throw ExportError.noAudioTrack
        }

        // Time range for this track
        let timeRange = CMTimeRange(
            start: CMTime(seconds: track.startTime, preferredTimescale: 44_100),
            duration: CMTime(seconds: track.duration, preferredTimescale: 44_100)
        )

        // Configure writer
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let audioSettings = buildOutputSettings(format: format)
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        writerInput.expectsMediaDataInRealTime = false
        writer.add(writerInput)

        // Configure reader
        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(
            track: assetTrack,
            outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM]
        )
        reader.add(readerOutput)
        reader.timeRange = timeRange

        // Pump samples
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        reader.startReading()

        await withCheckedContinuation { continuation in
            writerInput.requestMediaDataWhenReady(on: .global(qos: .userInitiated)) {
                while writerInput.isReadyForMoreMediaData {
                    if let sample = readerOutput.copyNextSampleBuffer() {
                        writerInput.append(sample)
                    } else {
                        writerInput.markAsFinished()
                        writer.finishWriting { continuation.resume() }
                        return
                    }
                }
            }
        }

        guard writer.status == .completed else {
            throw writer.error ?? ExportError.writeFailed
        }

        // Embed metadata
        try await embedMetadata(in: outputURL, track: track, metadata: metadata)
        return outputURL
    }

    // MARK: - Metadata embedding

    private static func embedMetadata(in fileURL: URL, track: TrackSplit, metadata: AlbumMetadata) async throws {
        let asset = AVURLAsset(url: fileURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            return
        }

        let tmpURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("tmp_\(fileURL.lastPathComponent)")
        exporter.outputURL = tmpURL
        exporter.outputFileType = .m4a

        var items: [AVMutableMetadataItem] = []

        func item(_ key: AVMetadataKey, _ value: String) -> AVMutableMetadataItem {
            let it = AVMutableMetadataItem()
            it.keySpace = .iTunes
            it.key = key as NSString
            it.value = value as NSString
            return it
        }

        if !metadata.albumTitle.isEmpty { items.append(item(.commonKeyAlbumName, metadata.albumTitle)) }
        if !metadata.artist.isEmpty     { items.append(item(.commonKeyArtist, metadata.artist)) }
        if !metadata.year.isEmpty       { items.append(item(.commonKeyCreationDate, metadata.year)) }
        if !metadata.genre.isEmpty      { items.append(item(.iTunesMetadataKeyUserGenre, metadata.genre)) }
        items.append(item(.commonKeyTitle, track.title))
        items.append(item(.iTunesMetadataKeyTrackNumber, "\(track.trackNumber)"))

        if let artData = metadata.artworkData {
            let artItem = AVMutableMetadataItem()
            artItem.keySpace = .iTunes
            artItem.key = AVMetadataKey.commonKeyArtwork as NSString
            artItem.value = artData as NSData
            items.append(artItem)
        }

        exporter.metadata = items

        await exporter.export()
        guard exporter.status == .completed else { return }
        try? FileManager.default.removeItem(at: fileURL)
        try FileManager.default.moveItem(at: tmpURL, to: fileURL)
    }

    // MARK: - Audio settings builder

    private static func buildOutputSettings(format: ExportFormat) -> [String: Any] {
        switch format {
        case .alac:
            return [
                AVFormatIDKey:              kAudioFormatAppleLossless,
                AVSampleRateKey:            44_100,
                AVNumberOfChannelsKey:      2,
                AVLinearPCMBitDepthKey:     16,
            ]
        case .aac(let bitrate):
            return [
                AVFormatIDKey:              kAudioFormatMPEG4AAC,
                AVSampleRateKey:            44_100,
                AVNumberOfChannelsKey:      2,
                AVEncoderBitRateKey:        bitrate,
                AVEncoderAudioQualityKey:   AVAudioQuality.high.rawValue,
            ]
        }
    }

    private static func sanitize(_ string: String) -> String {
        string
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
    }
}

enum ExportError: LocalizedError {
    case noAudioTrack
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .noAudioTrack: return "No audio track found in source file."
        case .writeFailed:  return "Export write failed."
        }
    }
}
