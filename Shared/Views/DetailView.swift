import SwiftUI

/// La fiche d'un film, d'une série, d'un épisode ou d'une collection : image plein cadre,
/// lecture, pistes audio et sous-titres, saisons et épisodes, distribution, titres similaires.
struct DetailView: View {
    let item: Item
    @Environment(\.jellyfin) private var jellyfin
    @State private var full: Item?
    @State private var seasons: [Item] = []
    @State private var season: String?
    @State private var episodes: [Item] = []
    @State private var children: [Item] = []
    @State private var similar: [Item] = []
    @State private var audio: Int?
    @State private var subtitle: Int?

    private var shown: Item { full ?? item }
    private var isSeries: Bool { item.type == "Series" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2) {
                header
                if isSeries { seasonSection }
                if !children.isEmpty { PosterGrid(items: children) }
                if let people = shown.people?.filter({ $0.type == "Actor" || $0.type == "Director" }), !people.isEmpty {
                    Shelf(title: "Distribution") { ForEach(people.prefix(20)) { PersonCard(person: $0) } }
                }
                ItemShelf(title: "Dans le même genre", items: similar)
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed()
        #if !os(tvOS)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        #endif
        .task(id: item.id) { await load() }
        .reloadOnPlayback { await load() }
    }

    // MARK: En-tête

    private var header: some View {
        Artwork(url: jellyfin.backdrop(shown))
            .containerRelativeFrame(.vertical) { height, _ in height * 0.8 }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.2), .init(color: .black.opacity(0.9), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 14) {
                    TitleLogo(item: shown, height: Metrics.landscape * 0.45)
                    if shown.type == "Episode" {
                        Text([shown.episodeLabel, shown.title].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")).font(.title3.bold())
                    }
                    facts
                    HStack(spacing: 12) {
                        if !shown.isFolder || isSeries {
                            PlayButton(item: shown, audio: audio, subtitle: subtitle)
                            Button { toggle(played: true) } label: {
                                Image(systemName: shown.played ? "checkmark.circle.fill" : "checkmark.circle")
                            }
                            .buttonStyle(.glass)
                        }
                        Button { toggle(played: false) } label: {
                            Image(systemName: shown.userData?.isFavorite == true ? "heart.fill" : "heart")
                        }
                        .buttonStyle(.glass)
                        if !shown.isFolder {
                            trackMenus
                            #if !os(tvOS)
                            DownloadButton(item: shown)
                            #endif
                        }
                    }
                    if let tagline = shown.taglines?.first { Text(tagline).font(.headline) }
                    if let overview = shown.overview {
                        Text(overview).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(4).frame(maxWidth: 760, alignment: .leading)
                    }
                }
                .padding(Metrics.margin)
            }
            .clipped()
            #if os(tvOS)
            .focusSection()
            #endif
    }

    /// 2024 · 16+ · 1 h 52 · ★ 7,4 · 4K · Dolby Vision
    private var facts: some View {
        let video = shown.video
        let range = video?.videoRangeType.flatMap { $0 == "SDR" ? nil : $0.hasPrefix("DOVI") ? "Dolby Vision" : "HDR" }
        let parts = [
            shown.productionYear.map(String.init),
            shown.officialRating,
            shown.runtime > 0 ? shown.runtime.duration : nil,
            shown.communityRating.map { "★ " + $0.formatted(.number.precision(.fractionLength(1))) },
            (video?.width ?? 0) >= 3800 ? "4K" : nil,
            range,
            shown.genres?.prefix(3).joined(separator: ", "),
        ]
        return Text(parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
    }

    /// Le choix des pistes avant la lecture ; les sous-titres se changent aussi dans le lecteur.
    @ViewBuilder private var trackMenus: some View {
        if shown.audioStreams.count > 1 {
            Menu {
                Picker("Audio", selection: $audio) {
                    Text("Par défaut").tag(Int?.none)
                    ForEach(shown.audioStreams, id: \.index) { Text($0.displayTitle ?? "Piste \($0.index)").tag(Int?.some($0.index)) }
                }
            } label: { Image(systemName: "waveform") }
            .buttonStyle(.glass)
        }
        if !shown.subtitleStreams.isEmpty {
            Menu {
                Picker("Sous-titres", selection: $subtitle) {
                    Text("Par défaut").tag(Int?.none)
                    Text("Aucun").tag(Int?.some(-1))
                    ForEach(shown.subtitleStreams, id: \.index) { stream in
                        // Les sous-titres image (PGS, VobSub) sont incrustés par le serveur.
                        Text((stream.displayTitle ?? "Piste \(stream.index)") + (stream.isTextSubtitleStream == true ? "" : " (incrustés)"))
                            .tag(Int?.some(stream.index))
                    }
                }
            } label: { Image(systemName: "captions.bubble") }
            .buttonStyle(.glass)
        }
    }

    // MARK: Saisons

    @ViewBuilder private var seasonSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if seasons.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(seasons) { candidate in
                            Button(candidate.title) { season = candidate.id }
                                .buttonStyle(.glass)
                                .tint(candidate.id == season ? Color.brand : nil)
                                .foregroundStyle(candidate.id == season ? Color.brandContent : .primary)
                                .fontWeight(candidate.id == season ? .bold : .regular)
                        }
                    }
                    .padding(.horizontal, Metrics.margin)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
            ItemShelf(title: seasons.first { $0.id == season }?.title ?? "Épisodes", items: episodes, style: .landscape, play: true)
        }
        #if os(tvOS)
        .focusSection()
        #endif
        .task(id: season) {
            guard let season else { return }
            episodes = (try? await jellyfin.episodes(item.id, season: season)) ?? episodes
        }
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

struct PersonCard: View {
    let person: Person
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    var body: some View {
        VStack(spacing: 6) {
            Button { open(Item(id: person.id, name: person.name, type: "Person")) } label: {
                Artwork(url: jellyfin.image(person.id, width: 300))
                    .frame(width: Metrics.poster * 0.8, height: Metrics.poster * 0.8)
                    .clipShape(.circle)
            }
            .cardButton()
            Text(person.name ?? "").font(.caption.weight(.medium)).lineLimit(1)
            Text(person.role ?? (person.type == "Director" ? "Réalisation" : "")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: Metrics.poster * 0.9)
    }
}
