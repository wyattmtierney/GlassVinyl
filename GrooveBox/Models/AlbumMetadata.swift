import Foundation
import SwiftUI

struct AlbumMetadata: Codable, Equatable {
    var artist: String = ""
    var albumTitle: String = ""
    var year: String = ""
    var genre: String = ""
    var label: String = ""
    var trackTitles: [Int: String] = [:]  // trackNumber -> title
    var artworkURL: URL?
    var artworkData: Data?
    var musicBrainzReleaseID: String?
    var discogsReleaseID: String?

    var artworkImage: Image? {
        guard let data = artworkData,
              let nsImage = NSImage(data: data) else { return nil }
        return Image(nsImage: nsImage)
    }

    var dominantColor: Color {
        guard let data = artworkData,
              let nsImage = NSImage(data: data),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .purple
        }
        return dominantColorFrom(cgImage) ?? .purple
    }

    private func dominantColorFrom(_ image: CGImage) -> Color? {
        let size = CGSize(width: 40, height: 40)
        guard let ctx = CGContext(
            data: nil, width: 40, height: 40,
            bitsPerComponent: 8, bytesPerRow: 40 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        guard let data = ctx.data else { return nil }

        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        let pixels = data.bindMemory(to: UInt8.self, capacity: 40 * 40 * 4)
        let count = 40 * 40
        for i in 0..<count {
            let base = i * 4
            r += CGFloat(pixels[base])
            g += CGFloat(pixels[base + 1])
            b += CGFloat(pixels[base + 2])
        }
        let f = CGFloat(count) * 255
        return Color(red: r / f, green: g / f, blue: b / f)
    }
}

// MARK: - MusicBrainz API response models

struct MBReleaseSearchResult: Decodable {
    let releases: [MBRelease]
}

struct MBRelease: Decodable, Identifiable {
    let id: String
    let title: String
    let date: String?
    let artistCredit: [MBArtistCredit]?
    let labelInfo: [MBLabelInfo]?

    enum CodingKeys: String, CodingKey {
        case id, title, date
        case artistCredit = "artist-credit"
        case labelInfo = "label-info"
    }

    var primaryArtist: String {
        artistCredit?.first?.artist.name ?? "Unknown Artist"
    }
    var primaryLabel: String {
        labelInfo?.first?.label?.name ?? ""
    }
}

struct MBArtistCredit: Decodable {
    let artist: MBArtist
}

struct MBArtist: Decodable {
    let name: String
}

struct MBLabelInfo: Decodable {
    let label: MBLabel?
}

struct MBLabel: Decodable {
    let name: String
}

struct MBRecording: Decodable, Identifiable {
    let id: String
    let title: String
    let length: Int?
}

struct MBReleaseDetail: Decodable {
    let id: String
    let title: String
    let date: String?
    let genres: [MBGenre]?
    let media: [MBMedium]?
    let artistCredit: [MBArtistCredit]?
    let labelInfo: [MBLabelInfo]?
    let relations: [MBRelation]?

    enum CodingKeys: String, CodingKey {
        case id, title, date, genres, media, relations
        case artistCredit = "artist-credit"
        case labelInfo = "label-info"
    }
}

struct MBGenre: Decodable {
    let name: String
}

struct MBMedium: Decodable {
    let tracks: [MBTrack]?
}

struct MBTrack: Decodable {
    let number: String
    let title: String
    let recording: MBRecording?
}

struct MBRelation: Decodable {
    let type: String?
    let url: MBUrl?
}

struct MBUrl: Decodable {
    let resource: String
}
