import SwiftUI

/// La fiche d'un film, d'une série, d'un épisode ou d'une collection : l'affiche en grand, Lire et
/// les actions, le résumé ; puis les saisons, les bandes-annonces, les titres similaires, la
/// distribution, « À propos », les mots-clés et les informations.
struct DetailView: View {
    let item: Item
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open
    @State private var full: Item?
    @State private var seasons: [Item] = []
    @State private var season: String?
    @State private var episodes: [Item] = []
    @State private var children: [Item] = []
    @State private var similar: [Item] = []

    private var shown: Item { full ?? item }
    private var isSeries: Bool { item.type == "Series" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2.5) {
                hero
                if isSeries { seasonSection }
                if !children.isEmpty { PosterGrid(items: children) }
                trailers
                ItemShelf(title: "Similaires", items: similar)
                cast
                if shown.type == "Movie" || isSeries || shown.type == "Episode" {
                    AboutShelf(title: shown.title, genres: shown.genres ?? [], overview: shown.overview, ratings: ratings)
                }
                TagChips(tags: shown.tags ?? [])
                InfoList(rows: info)
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed()
        #if !os(tvOS)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbar {
            if let link = URL(string: jellyfin.server.absoluteString + "/web/#/details?id=" + shown.id) {
                ShareLink(item: link, subject: Text(shown.title))
            }
        }
        #endif
        .task(id: item.id) { await load() }
        .reloadOnPlayback { await load() }
    }

    // MARK: En-tête

    private var hero: some View {
        DetailHero(poster: jellyfin.poster(shown), backdrop: jellyfin.backdrop(shown), logo: jellyfin.logo(shown),
                   title: shown.type == "Episode" ? shown.seriesName ?? shown.title : shown.title,
                   genres: shown.genres ?? [], certification: shown.officialRating,
                   overview: shown.overview, facts: facts, ratings: ratings) {
            if !shown.isFolder || isSeries {
                PlayButton(item: shown, prominent: false)
                RoundButton(symbol: shown.played ? "checkmark.circle.fill" : "checkmark", label: shown.played ? "Marquer non vu" : "Marquer vu") {
                    toggle(played: true)
                }
            }
            RoundButton(symbol: shown.userData?.isFavorite == true ? "heart.fill" : "heart",
                        label: shown.userData?.isFavorite == true ? "Retirer des favoris" : "Ajouter aux favoris") {
                toggle(played: false)
            }
            #if !os(tvOS)
            if !shown.isFolder {
                DownloadButton(item: shown)
                    .font(.headline)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
            }
            #endif
        }
    }

    /// « S1 · É2 • 2024 • 1 h 52 • 4K • Dolby Vision »
    private var facts: [String] {
        let video = shown.video
        let range = video?.videoRangeType.flatMap { $0 == "SDR" ? nil : $0.hasPrefix("DOVI") ? "Dolby Vision" : "HDR" }
        return [
            shown.type == "Episode" ? [shown.episodeLabel, shown.title].compactMap(\.self).joined(separator: " · ") : nil,
            shown.productionYear.map(String.init),
            shown.runtime > 0 && !isSeries ? shown.runtime.duration : nil,
            (video?.width ?? 0) >= 3800 ? "4K" : nil,
            range,
        ].compactMap(\.self).filter { !$0.isEmpty }
    }

    private var ratings: [Rating] {
        [
            shown.communityRating.map { Rating(source: "★", value: $0.formatted(.number.precision(.fractionLength(1))), color: .yellow) },
            shown.criticRating.map { Rating(source: "Critiques", value: "\(Int($0)) %", color: Color(hex: 0xFA6E59)) },
        ].compactMap(\.self)
    }

    // MARK: Saisons

    @ViewBuilder private var seasonSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // « Saison 1 ⌃⌄ » : un menu pour changer de saison.
            Menu {
                Picker("Saison", selection: $season) {
                    ForEach(seasons) { Text($0.title).tag(Optional($0.id)) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(seasons.first { $0.id == season }?.title ?? "Épisodes").font(.display(20, relativeTo: .title3))
                    if seasons.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.subheadline.weight(.semibold)) }
                }
                .foregroundStyle(.white)
            }
            .disabled(seasons.count < 2)
            .padding(.horizontal, Metrics.margin)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(episodes) { EpisodeCard(item: $0) }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        #if os(tvOS)
        .focusSection()
        #endif
        .task(id: season) {
            guard let season else { return }
            episodes = (try? await jellyfin.episodes(item.id, season: season)) ?? episodes
        }
    }

    // MARK: Sections

    @ViewBuilder private var trailers: some View {
        let videos = (shown.remoteTrailers ?? []).compactMap { trailer -> (name: String, key: String)? in
            guard let url = trailer.url.flatMap({ URLComponents(string: $0) }) else { return nil }
            let key = url.queryItems?.first { $0.name == "v" }?.value
                ?? (url.host?.contains("youtu.be") == true ? String(url.path.dropFirst()) : nil)
            return key.map { (trailer.name ?? "Bande-annonce", $0) }
        }
        if !videos.isEmpty {
            Shelf(title: "Bandes-annonces") {
                ForEach(videos, id: \.key) { video in
                    if let watch = URL(string: "https://www.youtube.com/watch?v=" + video.key) {
                        TrailerCard(name: video.name, thumbnail: URL(string: "https://img.youtube.com/vi/\(video.key)/hqdefault.jpg"), url: watch)
                    }
                }
            }
        }
    }

    @ViewBuilder private var cast: some View {
        if let people = shown.people, !people.isEmpty {
            Shelf(title: "Distribution et équipe technique") {
                ForEach(people.prefix(25)) { person in
                    CastCard(name: person.name ?? "", role: person.role.flatMap { $0.isEmpty ? nil : $0 } ?? Self.job(person.type),
                             photo: jellyfin.image(person.id, width: 300)) {
                        open(Item(id: person.id, name: person.name, type: "Person"))
                    }
                }
            }
        }
    }

    private static func job(_ type: String?) -> String? {
        switch type {
        case "Director": "Réalisation"
        case "Writer": "Scénario"
        case "Producer": "Production"
        case "Composer": "Musique"
        default: nil
        }
    }

    private var info: [(label: String, value: String)] {
        let studios = (shown.studios ?? []).compactMap(\.name)
        return [
            studios.isEmpty ? nil : ("Studio", studios.joined(separator: ", ")),
            shown.premiereDate?.longDate.map { (shown.type == "Series" ? "Première diffusion" : "Date de sortie", $0) },
            shown.officialRating.map { ("Évaluation de l'âge", $0) },
            shown.runtime > 0 && !isSeries ? ("Durée", shown.runtime.duration) : nil,
            shown.originalTitle.flatMap { $0 != shown.title ? ("Titre original", $0) : nil },
        ].compactMap(\.self)
    }

    // MARK: Données

    private func load() async {
        full = try? await jellyfin.item(item.id)
        if isSeries {
            seasons = (try? await jellyfin.seasons(item.id)) ?? []
            let next = try? await jellyfin.nextUp(series: item.id).first
            if season == nil { season = next?.seasonId ?? seasons.first?.id }
            if let season { episodes = (try? await jellyfin.episodes(item.id, season: season)) ?? episodes }
        } else if item.type == "Season" {
            children = (try? await jellyfin.episodes(item.seriesId ?? "", season: item.id)) ?? []
        } else if item.type == "Person" {
            children = (try? await jellyfin.items(["personIds": item.id, "includeItemTypes": "Movie,Series",
                                                    "sortBy": "ProductionYear", "sortOrder": "Descending"])) ?? []
        } else if item.isFolder {
            children = (try? await jellyfin.items(["parentId": item.id, "recursive": "false", "sortBy": "ProductionYear,SortName"])) ?? []
        }
        if item.type == "Movie" || isSeries { similar = (try? await jellyfin.similar(item.id)) ?? [] }
    }

    private func toggle(played: Bool) {
        let target = shown
        Task {
            if played { try? await jellyfin.setPlayed(target.id, !target.played) }
            else { try? await jellyfin.setFavorite(target.id, target.userData?.isFavorite != true) }
            await load()
        }
    }
}
