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
        if item.type == "Person" { PersonView(person: item) } else { page }
    }

    private var directors: [Person] { (shown.people ?? []).filter { $0.type == "Director" } }

    /// « Un film de Cristian Mungiu », « Une série de … » : le réalisateur en vue, sous le titre.
    private var credit: String? {
        let names = directors.prefix(2).compactMap(\.name)
        guard !names.isEmpty else { return nil }
        let what = shown.type == "Series" ? "Une série de" : shown.type == "Episode" ? "Réalisé par" : "Un film de"
        return "\(what) \(names.joined(separator: " et "))"
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2.5) {
                hero
                if isSeries { seasonSection }
                if !children.isEmpty { PosterGrid(items: children) }
                trailers
                ItemShelf(title: "Similaires", items: similar)
                cast
                crewShelf
                if shown.type == "Movie" || isSeries || shown.type == "Episode" {
                    AboutShelf(title: shown.title, genres: shown.genres ?? [], overview: shown.overview, score: score)
                }
                TagChips(tags: shown.tags ?? [])
                InfoList(rows: info)
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed()
        #if !os(tvOS)
        // Retour et partage en blanc sur l'image, comme JellyTV ; la couleur de marque y changerait avec elle.
        .tint(.white)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbar {
            if let link = URL(string: jellyfin.server.absoluteString + "/web/#/details?id=" + shown.id) {
                ShareLink(item: link, subject: Text(shown.title))
            }
        }
        #endif
        .diskFirstTask(id: item.id) { await load() }
        .reloadOnPlayback { await load() }
    }

    // MARK: En-tête

    private var hero: some View {
        DetailHero(poster: jellyfin.poster(shown), backdrop: jellyfin.backdrop(shown), logo: jellyfin.logo(shown),
                   title: shown.type == "Episode" ? shown.seriesName ?? shown.title : shown.title,
                   genres: shown.genres ?? [], certification: shown.officialRating,
                   overview: shown.overview, facts: facts, score: score, credit: credit,
                   openCredit: directors.first.map { director in { open(Item(id: director.id, name: director.name, type: "Person")) } },
                   creditPhoto: directors.first.flatMap { jellyfin.image($0.id, width: 300) }) {
            if !shown.isFolder || isSeries { PlayButton(item: shown, prominent: false) }
            ItemMenuButton(item: shown)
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

    /// La note de la communauté, celle de TMDB, sur 100.
    private var score: Int? { shown.communityRating.flatMap { $0 > 0 ? Int(($0 * 10).rounded()) : nil } }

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
                    Text(seasons.first { $0.id == season }?.title ?? "Épisodes").font(.display(Metrics.shelfTitle, relativeTo: .title3))
                    if seasons.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.subheadline.weight(.semibold)) }
                }
                #if !os(tvOS)
                .foregroundStyle(.white)
                #endif
            }
            .disabled(seasons.count < 2)
            .padding(.horizontal, Metrics.margin)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) {
                    ForEach(episodes) { EpisodeCard(item: $0) }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .scrollIndicators(.never)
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
        // Les acteurs seulement ; l'équipe technique est dans les informations, le réalisateur sous le titre.
        if let people = shown.people?.filter({ $0.type == "Actor" || $0.type == "GuestStar" }), !people.isEmpty {
            Shelf(title: "Distribution") {
                ForEach(people.prefix(25)) { person in
                    CastCard(name: person.name ?? "", role: person.role.flatMap { $0.isEmpty ? nil : $0 } ?? Self.job(person.type),
                             photo: jellyfin.image(person.id, width: 300)) {
                        open(Item(id: person.id, name: person.name, type: "Person"))
                    }
                }
            }
        }
    }

    /// Réalisation et scénario, comme la distribution : la photo, le nom, et un toucher ouvre sa page.
    @ViewBuilder private var crewShelf: some View {
        let crew = Self.merged((shown.people ?? []).filter { $0.type == "Director" || $0.type == "Writer" },
                               id: \.id, role: { Self.job($0.type) ?? "" })
        if !crew.isEmpty {
            Shelf(title: "Derrière la caméra") {
                ForEach(crew.prefix(12), id: \.member.id) { entry in
                    let person = entry.member
                    CastCard(name: person.name ?? "", role: entry.roles,
                             photo: jellyfin.image(person.id, width: 300)) {
                        open(Item(id: person.id, name: person.name, type: "Person"))
                    }
                }
            }
        }
    }

    /// Une personne une seule fois, avec ses rôles réunis : « Réalisation et scénario ».
    static func merged<Member>(_ members: [Member], id: (Member) -> some Hashable, role: (Member) -> String) -> [(member: Member, roles: String)] {
        var order: [AnyHashable] = []
        var found: [AnyHashable: (member: Member, roles: [String])] = [:]
        for member in members {
            let key = AnyHashable(id(member))
            if found[key] == nil { order.append(key); found[key] = (member, []) }
            let job = role(member)
            if !job.isEmpty, found[key]?.roles.contains(job) == false { found[key]?.roles.append(job) }
        }
        return order.compactMap { key in
            found[key].map { ($0.member, ListFormatter.localizedString(byJoining: $0.roles).capitalizedFirst) }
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
            studios.isEmpty ? nil : ("Studio", studios.prefix(3).joined(separator: ", ")),
            shown.premiereDate?.longDate.map { (shown.type == "Series" ? "Première diffusion" : "Date de sortie", $0) },
            shown.officialRating.map { ("Évaluation de l'âge", $0) },
            shown.runtime > 0 && !isSeries ? ("Durée", shown.runtime.duration) : nil,
            shown.originalTitle.flatMap { $0 != shown.title ? ("Titre original", $0) : nil },
            crew("Producer", "Production"),
            crew("Composer", "Musique"),
        ].compactMap(\.self)
    }

    private func crew(_ type: String, _ label: String) -> (label: String, value: String)? {
        let names = (shown.people ?? []).filter { $0.type == type }.compactMap(\.name)
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0).inserted }
        return unique.isEmpty ? nil : (label, unique.prefix(4).joined(separator: ", "))
    }

    // MARK: Données

    /// Tout en parallèle, chaque partie posée dès qu'elle arrive ; une réponse manquante n'efface rien.
    private func load() async {
        let id = item.id, type = item.type, series = item.seriesId
        async let full = try? jellyfin.item(id)
        async let similar = type == "Movie" || isSeries ? try? jellyfin.similar(id) : nil
        async let children: [Item]? = {
            switch type {
            case "Season": try? await jellyfin.episodes(series ?? "", season: id)
            case _ where item.isFolder && !isSeries:
                try? await jellyfin.items(["parentId": id, "recursive": "false", "sortBy": "ProductionYear,SortName"])
            default: nil
            }
        }()
        if isSeries {
            async let seasons = try? jellyfin.seasons(id)
            async let next = try? jellyfin.nextUp(series: id).first
            if let found = await seasons { self.seasons = found }
            if season == nil { season = await next?.seasonId ?? self.seasons.first?.id }
            if let season, let found = try? await jellyfin.episodes(id, season: season) { episodes = found }
        }
        if let found = await full { self.full = found }
        if let found = await children { self.children = found }
        if let found = await similar { self.similar = found }
    }
}

extension String {
    /// « réalisation et scénario » → « Réalisation et scénario ».
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst().lowercased() }
}
