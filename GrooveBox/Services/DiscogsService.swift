import Foundation

/// Discogs API client.
/// Discogs uses OAuth 1.0a for authenticated requests (needed for database search).
/// Drop your personal access token (from discogs.com/settings/developers) into DiscogsConfig.
struct DiscogsService {

    // MARK: - Configuration

    struct Config {
        /// Paste your Discogs Personal Access Token here, or wire up full OAuth.
        nonisolated(unsafe) static var personalAccessToken: String = "vRgJCCiNrFauQdPixIYwEdFEDoDbJdDOQYiOJNkr"   // ← user fills this in
        static let base = "https://api.discogs.com"
        static let userAgent = "GrooveBox/1.0 +https://groovebox.app"
    }

    // MARK: - Search

    struct SearchResult: Decodable {
        let results: [DiscogsRelease]
        let pagination: Pagination

        struct Pagination: Decodable {
            let items: Int
            let pages: Int
        }
    }

    struct DiscogsRelease: Decodable, Identifiable {
        let id: Int
        let title: String
        let year: Int?
        let country: String?
        let format: [String]?
        let label: [String]?
        let genre: [String]?
        let style: [String]?
        let thumb: String?
        let coverImage: String?
        let masterId: Int?
        let masterUrl: String?

        enum CodingKeys: String, CodingKey {
            case id, title, year, country, format, label, genre, style, thumb
            case coverImage = "cover_image"
            case masterId = "master_id"
            case masterUrl = "master_url"
        }
    }

    struct DiscogsReleaseDetail: Decodable {
        let id: Int
        let title: String
        let artists: [DiscogsArtist]?
        let labels: [DiscogsLabel]?
        let genres: [String]?
        let styles: [String]?
        let year: Int?
        let tracklist: [DiscogsTrack]?
        let images: [DiscogsImage]?
    }

    struct DiscogsArtist: Decodable {
        let name: String
    }

    struct DiscogsLabel: Decodable {
        let name: String
    }

    struct DiscogsTrack: Decodable {
        let position: String
        let title: String
        let duration: String
    }

    struct DiscogsImage: Decodable {
        let type: String
        let uri: String
        let uri150: String
    }

    // MARK: - Search releases

    static func searchReleases(artist: String, album: String) async throws -> [DiscogsRelease] {
        guard !Config.personalAccessToken.isEmpty else {
            throw DiscogsError.notConfigured
        }
        var components = URLComponents(string: "\(Config.base)/database/search")!
        components.queryItems = [
            URLQueryItem(name: "type", value: "release"),
            URLQueryItem(name: "release_title", value: album),
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "per_page", value: "10"),
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        let data = try await fetch(url)
        return try JSONDecoder().decode(SearchResult.self, from: data).results
    }

    // MARK: - Fetch release detail

    static func fetchRelease(id: Int) async throws -> DiscogsReleaseDetail {
        guard let url = URL(string: "\(Config.base)/releases/\(id)") else { throw URLError(.badURL) }
        let data = try await fetch(url)
        return try JSONDecoder().decode(DiscogsReleaseDetail.self, from: data)
    }

    // MARK: - Fetch cover art

    static func fetchCoverArt(from urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        return try await fetch(url)
    }

    // MARK: - Build AlbumMetadata

    static func buildMetadata(from detail: DiscogsReleaseDetail) -> AlbumMetadata {
        var meta = AlbumMetadata()
        meta.artist = detail.artists?.first?.name ?? ""
        meta.albumTitle = detail.title
        meta.year = detail.year.map(String.init) ?? ""
        meta.genre = detail.genres?.first ?? detail.styles?.first ?? ""
        meta.label = detail.labels?.first?.name ?? ""
        meta.discogsReleaseID = String(detail.id)

        if let tracks = detail.tracklist {
            for (idx, track) in tracks.enumerated() {
                let num = Int(track.position) ?? (idx + 1)
                meta.trackTitles[num] = track.title
            }
        }
        return meta
    }

    // MARK: - Networking

    private static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(Config.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("Discogs token=\(Config.personalAccessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

enum DiscogsError: LocalizedError {
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Discogs personal access token not set. Add your token in DiscogsService.Config."
        }
    }
}
