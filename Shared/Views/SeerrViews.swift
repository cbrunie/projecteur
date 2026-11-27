import SwiftUI

/// Découvrir : les tendances et nouveautés de Seerr, à demander d'un geste.
struct DiscoverView: View {
    @Environment(\.seerr) private var seerr
    @State private var shelves: [(title: String, media: [SeerrMedia])] = []
    @State private var error: String?

    private static let sections = [
        ("Tendances", "trending"), ("Films populaires", "movies"), ("Séries populaires", "tv"),
        ("Films à venir", "movies/upcoming"), ("Séries à venir", "tv/upcoming"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2) {
                ForEach(shelves, id: \.title) { shelf in
                    Shelf(title: shelf.title) { ForEach(shelf.media) { SeerrCard(media: $0) } }
                }
                if let error {
                    ContentUnavailableView("Seerr injoignable", systemImage: "wifi.exclamationmark", description: Text(error))
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Découvrir")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard let seerr else { return }
        do {
            var loaded: [(String, [SeerrMedia])] = []
            for (title, path) in Self.sections { loaded.append((title, try await seerr.discover(path))) }
            shelves = loaded
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct SeerrCard: View {
    let media: SeerrMedia
    @Environment(\.openItem) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open(media) } label: {
                Artwork(url: media.poster)
                    .frame(width: Metrics.poster, height: Metrics.poster * 1.5)
                    .overlay(alignment: .topTrailing) {
                        if media.status >= 2 {
                            Image(systemName: media.status == 5 ? "checkmark.circle.fill" : "clock.fill")
                                .symbolRenderingMode(.palette).foregroundStyle(.white, media.status == 5 ? .green : .orange)
                                .padding(8)
                        }
                    }
                    .clipShape(.rect(cornerRadius: Metrics.corner))
            }
            .cardButton()
            Text(media.displayTitle).font(.subheadline.weight(.medium)).lineLimit(1)
            Text(media.year ?? "").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: Metrics.poster, alignment: .leading)
    }
}

/// La fiche Seerr : résumé, état, bouton Demander ; « Regarder » si c'est déjà dans Jellyfin.
struct SeerrDetailView: View {
    let media: SeerrMedia
    @Environment(\.seerr) private var seerr
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open
    @State private var details: SeerrMedia?
    @State private var requested = false
    @State private var chosen: Set<Int> = []
    @State private var error: String?

    private var shown: SeerrMedia { details ?? media }

    var body: some View {
        ScrollView {
            Artwork(url: shown.backdrop)
                .containerRelativeFrame(.vertical) { height, _ in height * 0.8 }
                .overlay {
                    LinearGradient(stops: [.init(color: .clear, location: 0.2), .init(color: .black.opacity(0.9), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(shown.displayTitle).font(.largeTitle.bold())
                        Text([shown.year, shown.kind == "tv" ? "Série" : "Film",
                              shown.voteAverage.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) }]
                            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            if let id = shown.mediaInfo?.jellyfinMediaId, shown.status >= 4 {
                                Button("Regarder", systemImage: "play.fill") {
                                    Task { if let item = try? await jellyfin.item(id) { open(item) } }
                                }
                                .buttonStyle(.glassProminent)
                                .foregroundStyle(Color.brandContent)
                            }
                            if shown.status < 5 {
                                Button(requested ? "Demandé" : shown.statusLabel ?? "Demander",
                                       systemImage: requested || shown.status >= 2 ? "clock" : "plus") { request() }
                                    .buttonStyle(.glassProminent)
                                    .foregroundStyle(Color.brandContent)
                                    .disabled(requested || (2...3).contains(shown.status) || (shown.kind == "tv" && chosen.isEmpty && details != nil
                                        && !shown.requestableSeasons.isEmpty))
                            }
                        }
                        if shown.kind == "tv", shown.status < 5, !requested, shown.requestableSeasons.count > 1 {
                            seasonPicker
                        }
                        if let error { Text(error).foregroundStyle(.red).font(.callout) }
                        if let overview = shown.overview {
                            Text(overview).font(.callout).foregroundStyle(.secondary).lineLimit(6)
                                .frame(maxWidth: 760, alignment: .leading)
                        }
                    }
                    .padding(Metrics.margin)
                }
                .clipped()
        }
        .fullBleed()
        .task {
            details = try? await seerr?.details(media)
            chosen = Set(shown.requestableSeasons.map(\.seasonNumber))
        }
    }

    /// Les saisons à demander, toutes cochées au départ.
    private var seasonPicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(shown.requestableSeasons, id: \.seasonNumber) { season in
                    let on = chosen.contains(season.seasonNumber)
                    Button {
                        if on { chosen.remove(season.seasonNumber) } else { chosen.insert(season.seasonNumber) }
                    } label: {
                        Label(season.name ?? "Saison \(season.seasonNumber)", systemImage: on ? "checkmark.circle.fill" : "circle")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func request() {
        // Toutes cochées : « all », pour que Seerr suive aussi les saisons à venir.
        let all = chosen.count == shown.requestableSeasons.count
        Task {
            do {
                try await seerr?.request(shown, seasons: all ? [] : chosen.sorted())
                requested = true
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
