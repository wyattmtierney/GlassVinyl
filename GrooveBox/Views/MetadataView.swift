import SwiftUI

struct MetadataView: View {
    @Environment(RecordingSession.self) private var session

    @State private var searchArtist = ""
    @State private var searchAlbum  = ""
    @State private var searchResults: [MBRelease] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var selectedRelease: MBRelease?
    @State private var isApplyingMetadata = false
    @State private var showDiscogsPrompt = false

    // Transient editing state for individual track overrides
    @State private var editingIndex: Int?

    var body: some View {
        HStack(spacing: 0) {
            // Left: search + results
            ScrollView {
                VStack(spacing: 20) {
                    pageHeader
                    searchCard
                    if !searchResults.isEmpty { resultsCard }
                    if selectedRelease != nil { bulkMetadataCard }
                }
                .padding(24)
            }
            .frame(maxWidth: .infinity)

            Divider()

            // Right: track list with editable metadata
            trackMetadataPanel
                .frame(width: 300)
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        VStack(spacing: 6) {
            Text("Tag")
                .font(.grooveTitle)
            Text("MusicBrainz · Discogs · Manual Override")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 16)
    }

    // MARK: - Search card

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Lookup")

            HStack(spacing: 10) {
                TextField("Artist", text: $searchArtist)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .glassCard(cornerRadius: 10)

                TextField("Album", text: $searchAlbum)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .glassCard(cornerRadius: 10)
            }

            HStack(spacing: 10) {
                Button {
                    searchMusicBrainz()
                } label: {
                    HStack(spacing: 6) {
                        if isSearching { ProgressView().controlSize(.small) }
                        else { Image(systemName: "magnifyingglass") }
                        Text("MusicBrainz")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .glassEffect()
                .disabled(isSearching || searchArtist.isEmpty)

                Button {
                    showDiscogsPrompt = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                        Text("Discogs")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .glassEffect()
                .disabled(isSearching || searchArtist.isEmpty)
            }

            if let err = searchError {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .glassCard()
        .sheet(isPresented: $showDiscogsPrompt) {
            DiscogsTokenSheet(onSearch: { searchDiscogs() })
        }
    }

    // MARK: - Results card

    private var resultsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Results — tap to select")

            ForEach(searchResults) { release in
                Button {
                    selectRelease(release)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selectedRelease?.id == release.id ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedRelease?.id == release.id ? .green : .secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(release.title)
                                .fontWeight(.medium)
                            Text("\(release.primaryArtist) · \(String((release.date ?? "").prefix(4)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(
                        selectedRelease?.id == release.id
                            ? Color.green.opacity(0.1)
                            : Color.clear
                    )
                    .glassCard(cornerRadius: 10)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Bulk metadata card (after selection)

    private var bulkMetadataCard: some View {
        @Bindable var s = session

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionHeader(title: "Album Metadata")
                Spacer()
                Button("Apply to All Tracks") {
                    session.save()
                }
                .buttonStyle(.plain)
                .liquidGlass(cornerRadius: 8)
                .padding(6)
            }

            // Artwork
            HStack(spacing: 16) {
                Group {
                    if let img = session.albumMetadata.artworkImage {
                        img.resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                            .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                    }
                }
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 6) {
                    MetaField(label: "Album", text: $s.albumMetadata.albumTitle)
                    MetaField(label: "Artist", text: $s.albumMetadata.artist)
                }
                VStack(alignment: .leading, spacing: 6) {
                    MetaField(label: "Year", text: $s.albumMetadata.year)
                    MetaField(label: "Genre", text: $s.albumMetadata.genre)
                }
            }
        }
        .padding(20)
        .glassCard()
    }

    // MARK: - Track overrides panel

    private var trackMetadataPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tracks")
                    .font(.title3.bold())
                Spacer()
                Text("\(session.trackSplits.count)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            Divider()

            if session.trackSplits.isEmpty {
                ContentUnavailableView(
                    "No Tracks",
                    systemImage: "scissors",
                    description: Text("Split your recording first")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(session.trackSplits.indices, id: \.self) { idx in
                        TrackMetaRow(
                            number: session.trackSplits[idx].trackNumber,
                            title: Binding(
                                get: { session.albumMetadata.trackTitles[idx + 1] ?? session.trackSplits[idx].title },
                                set: { session.albumMetadata.trackTitles[idx + 1] = $0 }
                            )
                        )
                    }
                }
                .listStyle(.plain)
            }
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Search logic

    private func searchMusicBrainz() {
        isSearching = true
        searchError = nil
        Task {
            do {
                let results = try await MusicBrainzService.searchReleases(
                    artist: searchArtist,
                    album: searchAlbum
                )
                searchResults = results
            } catch {
                searchError = error.localizedDescription
            }
            isSearching = false
        }
    }

    private func searchDiscogs() {
        isSearching = true
        searchError = nil
        Task {
            do {
                let results = try await DiscogsService.searchReleases(
                    artist: searchArtist,
                    album: searchAlbum
                )
                // Convert to MBRelease-like for unified display – minimal bridge
                searchResults = results.map { dr in
                    MBRelease(
                        id: String(dr.id),
                        title: dr.title,
                        date: dr.year.map(String.init),
                        artistCredit: [MBArtistCredit(artist: MBArtist(name: dr.label?.first ?? ""))],
                        labelInfo: nil
                    )
                }
            } catch {
                searchError = error.localizedDescription
            }
            isSearching = false
        }
    }

    private func selectRelease(_ release: MBRelease) {
        selectedRelease = release
        isApplyingMetadata = true
        Task {
            do {
                let detail = try await MusicBrainzService.fetchRelease(id: release.id)
                var meta = MusicBrainzService.buildMetadata(from: detail)

                // Try to fetch cover art
                if let artData = try? await MusicBrainzService.fetchCoverArt(releaseID: release.id) {
                    meta.artworkData = artData
                }

                session.albumMetadata = meta

                // Sync track titles back to splits
                for (idx, track) in session.trackSplits.enumerated() {
                    let num = idx + 1
                    if let title = meta.trackTitles[num] {
                        session.trackSplits[idx].title = title
                    }
                }
                session.updateAmbientColor()
                session.save()
            } catch {
                searchError = "Failed to load release detail: \(error.localizedDescription)"
            }
            isApplyingMetadata = false
        }
    }
}

// MARK: - Supporting views

private struct MetaField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            TextField(label, text: $text)
                .textFieldStyle(.plain)
                .font(.callout)
        }
    }
}

private struct TrackMetaRow: View {
    let number: Int
    @Binding var title: String

    var body: some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 22)
            TextField("Track title", text: $title)
                .textFieldStyle(.plain)
                .font(.callout)
        }
        .padding(.vertical, 4)
    }
}

private struct DiscogsTokenSheet: View {
    let onSearch: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var token = DiscogsService.Config.personalAccessToken

    var body: some View {
        VStack(spacing: 20) {
            Text("Discogs API Token")
                .font(.title2.bold())
            Text("Get a personal access token from discogs.com/settings/developers")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            SecureField("Paste token here", text: $token)
                .textFieldStyle(.roundedBorder)
                .frame(width: 320)
            HStack(spacing: 12) {
                Button("Cancel") { dismiss() }.buttonStyle(.plain)
                Button("Search") {
                    DiscogsService.Config.personalAccessToken = token
                    dismiss()
                    onSearch()
                }
                .buttonStyle(.borderedProminent)
                .disabled(token.isEmpty)
            }
        }
        .padding(32)
        .frame(width: 420, height: 240)
    }
}

#Preview {
    MetadataView()
        .environment(RecordingSession())
        .frame(width: 900, height: 600)
        .background(.black)
}
