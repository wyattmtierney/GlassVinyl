import Foundation

struct MusicBrainzService {

    private static let base = "https://musicbrainz.org/ws/2"
    private static let userAgent = "GrooveBox/1.0 (groovebox.app)"

    // MARK: - Search

    /// Search for releases matching artist + album.
    static func searchReleases(artist: String, album: String) async throws -> [MBRelease] {
        let query = "release:\"\(album)\" AND artist:\"\(artist)\""
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(base)/release/?query=\(encoded)&limit=10&fmt=json") else {
            throw URLError(.badURL)
        }
        let data = try await fetch(url)
        return try JSONDecoder().decode(MBReleaseSearchResult.self, from: data).releases
    }

    // MARK: - Detail fetch (track listing, genres, cover art URL)

    /// Fetch full release detail including track list and relations.
    static func fetchRelease(id: String) async throws -> MBReleaseDetail {
        guard let url = URL(string: "\(base)/release/\(id)?inc=recordings+artist-credits+labels+genres+url-rels&fmt=json") else {
            throw URLError(.badURL)
        }
        let data = try await fetch(url)
        return try JSONDecoder().decode(MBReleaseDetail.self, from: data)
    }

    // MARK: - Cover Art Archive

    /// Fetches front cover art data from the Cover Art Archive (linked to MusicBrainz).
    static func fetchCoverArt(releaseID: String) async throws -> Data {
        let archiveURL = URL(string: "https://coverartarchive.org/release/\(releaseID)/front-500")!
        return try await fetch(archiveURL)
    }

    // MARK: - AlbumMetadata builder

    static func buildMetadata(from detail: MBReleaseDetail) -> AlbumMetadata {
        var meta = AlbumMetadata()
        meta.artist = detail.artistCredit?.first?.artist.name ?? ""
        meta.albumTitle = detail.title
        meta.year = String((detail.date ?? "").prefix(4))
        meta.genre = detail.genres?.first?.name.capitalized ?? ""
        meta.label = detail.labelInfo?.first?.label?.name ?? ""
        meta.musicBrainzReleaseID = detail.id

        if let tracks = detail.media?.first?.tracks {
            for track in tracks {
                let num = Int(track.number) ?? 0
                meta.trackTitles[num] = track.title
            }
        }
        return meta
    }

    // MARK: - Networking

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        // MusicBrainz requires a polite delay between requests (~1 req/sec)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
