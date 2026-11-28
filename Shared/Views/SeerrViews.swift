import SwiftUI

/// Un rayon de Seerr ouvert en grand : une grille qui se charge page après page.
struct SeerrList: Hashable {
    let title: String
    let path: String
    var query: [String: String] = [:]
}

/// Découvrir : un carrousel des tendances, puis des rayons par thème, genre, chaîne et studio,
/// chacun ouvrable en grand. Tout se demande d'un geste depuis la fiche.
struct DiscoverView: View {
    @Environment(\.seerr) private var seerr
    @State private var trending: [SeerrMedia] = []
    @State private var rows: [String: [SeerrMedia]] = [:]
    @State private var movieGenres: [SeerrGenre] = []
    @State private var tvGenres: [SeerrGenre] = []
    @State private var networks: [SeerrCompany] = []
    @State private var studios: [SeerrCompany] = []
    @State private var error: String?
    @State private var loaded = false

    private struct Row {
        let list: SeerrList
        let subtitle: String
    }

    private static let movies = [
        Row(list: SeerrList(title: "Films populaires", path: "movies"), subtitle: "Ce que tout le monde regarde"),
        Row(list: SeerrList(title: "Films à venir", path: "movies/upcoming"), subtitle: "Les prochaines sorties en salle"),
        Row(list: SeerrList(title: "Films acclamés par la critique", path: "movies",
                            query: ["sortBy": "vote_average.desc", "voteCountGte": "3000"]),
            subtitle: "Les mieux notés de tous les temps"),
    ]
    private static let series = [
        Row(list: SeerrList(title: "Séries populaires", path: "tv"), subtitle: "Les séries dont tout le monde parle"),
        Row(list: SeerrList(title: "Séries à venir", path: "tv/upcoming"), subtitle: "Bientôt à l'antenne"),
        Row(list: SeerrList(title: "Séries acclamées par la critique", path: "tv",
                            query: ["sortBy": "vote_average.desc", "voteCountGte": "400"]),
            subtitle: "Les mieux notées de tous les temps"),
    ]
    private static let trendingList = SeerrList(title: "Tendances", path: "trending")
    /// Netflix, Disney+, Prime Video, Apple TV+, HBO, Paramount+, Hulu (identifiants TMDB).
    private static let networkIDs = [213, 2739, 1024, 2552, 49, 4330, 453]
    /// Walt Disney Pictures, Pixar, Marvel Studios, Warner Bros., Universal, Paramount, A24.
    private static let studioIDs = [2, 3, 420, 174, 33, 4, 41077]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2.5) {
                if !trending.isEmpty {
                    SeerrHero(items: Array(trending.prefix(10)), genres: genreNames)
                } else if !loaded, error == nil {
                    SkeletonHero()
                    SkeletonShelf()
                    SkeletonShelf()
                }
                row(Row(list: Self.trendingList, subtitle: "Films et séries du moment"), media: Array(trending.dropFirst(10)))
                if !networks.isEmpty {
                    Shelf(title: "Parcourir par chaîne", subtitle: "Les séries de chaque plateforme") {
                        ForEach(networks) { CompanyCard(company: $0, list: SeerrList(title: $0.name, path: "tv/network/\($0.id)")) }
                    }
                }
                ForEach(Self.movies, id: \.list.title) { row($0) }
                genreShelf("Films par genre", movieGenres, kind: "movies")
                if !studios.isEmpty {
                    Shelf(title: "Parcourir par studio", subtitle: "Les films des grands studios") {
                        ForEach(studios) { CompanyCard(company: $0, list: SeerrList(title: $0.name, path: "movies/studio/\($0.id)")) }
                    }
                }
                ForEach(Self.series, id: \.list.title) { row($0) }
                genreShelf("Séries par genre", tvGenres, kind: "tv")
                if let error {
                    EmptyState("Seerr injoignable", systemImage: "wifi.exclamationmark", description: Text(error))
                }
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed(!trending.isEmpty)
        #if !os(tvOS)
        // Le titre n'apparaît dans la barre qu'une fois l'en-tête dépassé ; sur Apple TV, il s'écrirait
        // en grand sur l'en-tête, comme nulle part sur l'accueil.
        .titleAfterHeader("Découvrir")
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        // Mes demandes, en haut à droite.
        .toolbar {
            // Sur iPad et Mac, « Mes demandes » est dans la barre latérale.
            if !Metrics.wide {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: RequestsRoute()) { Image(systemName: "tray.and.arrow.down") }
                        .accessibilityLabel("Mes demandes")
                }
            }
        }
        #endif
        .navigationDestination(for: SeerrList.self) { SeerrGridView(list: $0).pageBackground().compactTitle(pushed: true) }
        .diskFirstTask { await load() }
        .refreshable { await load() }
    }

    /// Les noms de genres, films et séries confondus (TMDB leur donne des identifiants distincts).
    private var genreNames: [Int: String] {
        Dictionary((movieGenres + tvGenres).map { ($0.id, $0.name) }) { first, _ in first }
    }

    @ViewBuilder
    private func row(_ row: Row, media: [SeerrMedia]? = nil) -> some View {
        let shown = media ?? rows[row.list.title] ?? []
        if !shown.isEmpty {
            Shelf(title: row.list.title, subtitle: row.subtitle, more: row.list) {
                ForEach(shown) { SeerrCard(media: $0) }
            }
        }
    }

    @ViewBuilder
    private func genreShelf(_ title: String, _ genres: [SeerrGenre], kind: String) -> some View {
        if !genres.isEmpty {
            Shelf(title: title) {
                ForEach(Array(genres.enumerated()), id: \.element.id) { index, genre in
                    GenreCard(genre: genre, index: index, list: SeerrList(title: genre.name, path: "\(kind)/genre/\(genre.id)"))
                }
            }
        }
    }

    /// Tout en parallèle : chaque rayon s'affiche dès qu'il arrive, un rayon en panne ne bloque pas les autres.
    /// Tout en parallèle : chaque rayon s'affiche dès qu'il arrive, un rayon en panne ne bloque pas les autres.
    private func load() async {
        guard let seerr else { return }
        let fromDisk = Jellyfin.fromDisk
        async let trending = seerr.discover("trending").media
        async let movieGenres = try? seerr.genres("movie")
        async let tvGenres = try? seerr.genres("tv")
        async let networks = Self.companies(Self.networkIDs, network: true, in: seerr)
        async let studios = Self.companies(Self.studioIDs, network: false, in: seerr)
        do {
            self.trending = try await trending
            error = nil
        } catch is CancellationError {
            return
        } catch {
            if !fromDisk, self.trending.isEmpty { self.error = error.localizedDescription }
        }
        await withTaskGroup(of: (String, [SeerrMedia]?).self) { group in
            for row in Self.movies + Self.series {
                group.addTask { (row.list.title, try? await seerr.discover(row.list.path, row.list.query).media) }
            }
            for await (title, found) in group { if let found { rows[title] = found } }
        }
        if let found = await movieGenres { self.movieGenres = found }
        if let found = await tvGenres { self.tvGenres = found }
        let companies = await (networks, studios)
        if !companies.0.isEmpty { self.networks = companies.0 }
        if !companies.1.isEmpty { self.studios = companies.1 }
        loaded = !fromDisk || !self.trending.isEmpty
    }

    /// Dans l'ordre de la liste ; ceux que Seerr ne connaît pas sont laissés de côté.
    @concurrent
    private static func companies(_ ids: [Int], network: Bool, in seerr: Seerr) async -> [SeerrCompany] {
        await withTaskGroup(of: (Int, SeerrCompany?).self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask { (index, try? await network ? seerr.network(id) : seerr.studio(id)) }
            }
            var found: [(Int, SeerrCompany)] = []
            for await (index, company) in group { if let company { found.append((index, company)) } }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}

/// L'en-tête de Découvrir : le même composant que l'accueil, avec le titre et « En savoir plus ».
struct SeerrHero: View {
    let items: [SeerrMedia]
    let genres: [Int: String]

    var body: some View {
        Carousel(items: items) { media, inset in SeerrHeroPage(media: media, genres: genres, inset: inset) }
    }
}

struct SeerrHeroPage: View {
    let media: SeerrMedia
    let genres: [Int: String]
    var inset: CGFloat = 0
    @Environment(\.openItem) private var open
    @Environment(\.seerr) private var seerr
    @State private var requested = false

    var body: some View {
        HeroLayout(image: media.backdrop ?? media.posterLarge,
                   info: [media.kind == "movie" ? "Film" : "Série"] + (media.genreIds ?? []).prefix(2).compactMap { genres[$0] },
                   score: media.voteAverage.flatMap { $0 > 0 ? Int(($0 * 10).rounded()) : nil },
                   overview: media.overview, inset: inset, open: { open(media) }) {
            // À la taille du titre de l'accueil quand le film n'a pas de logo.
            Text(media.displayTitle).font(.display(Metrics.heroTitle, relativeTo: .largeTitle))
                .multilineTextAlignment(Metrics.wide ? .leading : .center).lineLimit(2)
                .shadow(color: .black.opacity(0.6), radius: 8)
        } actions: {
            DetailButton(title: "En savoir plus", symbol: "info.circle.fill") { open(media) }
            SeerrMenuButton(media: media, trailer: nil, request: canRequest ? { request() } : nil)
        }
    }

    /// Un film qu'on n'a pas et pas encore demandé ; une série se demande saison par saison, depuis sa fiche.
    private var canRequest: Bool { !requested && media.status < 2 && media.kind == "movie" }

    private func request() {
        Task { if (try? await seerr?.request(media)) != nil { requested = true } }
    }
}

/// Un genre : son image teintée et son nom, comme une pochette de rayon.
struct GenreCard: View {
    let genre: SeerrGenre
    let index: Int
    let list: SeerrList

    /// Des teintes sourdes qui tournent d'une carte à l'autre.
    private static let tints: [Color] = [Color(hex: 0x7A5C3E), Color(hex: 0x4E5F7A), Color(hex: 0x6B4A6E),
                                         Color(hex: 0x3F6B5C), Color(hex: 0x7A4A4A), Color(hex: 0x5A5A8A)]

    var body: some View {
        NavigationLink(value: list) {
            Artwork(url: genre.backdrop)
                .saturation(0.15)
                .overlay {
                    LinearGradient(colors: [Self.tints[index % Self.tints.count].opacity(0.45), Self.tints[index % Self.tints.count].opacity(0.9)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    Text(genre.name).font(.headline).multilineTextAlignment(.leading).padding(12)
                }
                .frame(width: Metrics.poster, height: Metrics.poster * 1.5)
                .clipShape(.rect(cornerRadius: Metrics.corner))
        }
        .cardButton()
    }
}

/// Une chaîne ou un studio : son logo en blanc sur l'indigo de l'app.
struct CompanyCard: View {
    let company: SeerrCompany
    let list: SeerrList

    var body: some View {
        NavigationLink(value: list) {
            ZStack {
                Color.base300
                LogoImage(url: company.logo, maxPixels: 600) { Text(company.name).font(.headline) }
                .padding(Metrics.landscape * 0.12)
            }
            .frame(width: Metrics.landscape * 0.8, height: Metrics.landscape * 0.42)
            .clipShape(.rect(cornerRadius: Metrics.corner))
            .overlay(RoundedRectangle(cornerRadius: Metrics.corner).strokeBorder(.white.opacity(0.08)))
        }
        .cardButton()
        .accessibilityLabel(company.name)
    }
}

/// Un rayon de Seerr en entier, page après page : la suivante se charge en arrivant au bout.
struct SeerrGridView: View {
    let list: SeerrList
    @Environment(\.seerr) private var seerr
    @Environment(\.openItem) private var open
    @State private var media: [SeerrMedia] = []
    @State private var page = 0
    @State private var pages = 1
    @State private var loading = false

    var body: some View {
        #if os(tvOS)
        tv
        #else
        grid
        #endif
    }

    #if os(tvOS)
    @State private var kind: String?
    @State private var genre: Int?
    @State private var genreNames: [Int: String] = [:]

    private static let poster: CGFloat = 186

    private var shown: [SeerrMedia] {
        media.filter { (kind == nil || $0.kind == kind) && (genre == nil || $0.genreIds?.contains(genre!) == true) }
    }

    /// Comme Films et Séries : les filtres à gauche (films ou séries quand la liste mêle les deux, puis
    /// les genres présents), la grille à droite, qui charge la page suivante en arrivant au bout.
    private var tv: some View {
        HStack(alignment: .top, spacing: 0) {
            List {
                let kinds = Set(media.map(\.kind))
                Button { kind = nil; genre = nil } label: {
                    FilterRow(title: "Tout", symbol: "square.grid.2x2") { check(kind == nil && genre == nil) }
                }
                if kinds.count > 1 {
                    Button { kind = "movie"; genre = nil } label: { FilterRow(title: "Films", symbol: "film") { check(kind == "movie") } }
                    Button { kind = "tv"; genre = nil } label: { FilterRow(title: "Séries", symbol: "tv") { check(kind == "tv") } }
                }
                let genres = Array(Set(media.flatMap { $0.genreIds ?? [] })).compactMap { id in genreNames[id].map { (id, $0) } }
                    .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
                if !genres.isEmpty {
                    Section {
                        ForEach(genres, id: \.0) { id, name in
                            Button { genre = id } label: {
                                FilterRow(title: name, symbol: LibraryView.symbol(genre: name)) { check(genre == id) }
                            }
                        }
                    } header: {
                        SectionTitle("Genres").padding(.top, 20).padding(.bottom, 18).padding(.leading, -11)
                    }
                }
            }
            .filterList()
            Group {
                if media.isEmpty {
                    ScrollView { SkeletonGrid(count: 24).padding(.vertical) }
                } else {
                    PosterGridTV(sections: [(nil, shown)], size: Self.poster, prefetch: { $0.poster },
                                 reachedEnd: { Task { await more() } }, select: { open($0) }) { item, focused in
                        SeerrCard(media: item, size: Self.poster, focused: focused)
                    }
                    .padding(.top, -PosterGridStrip.height)
                }
            }
            .padding(.leading, -20)
        }
        .padding(.leading, Metrics.margin)
        .task { if media.isEmpty { await more() } }
        .task {
            guard let seerr else { return }
            async let movies = try? seerr.genres("movie")
            async let series = try? seerr.genres("tv")
            for found in (await movies ?? []) + (await series ?? []) { genreNames[found.id] = found.name }
        }
    }

    @ViewBuilder private func check(_ on: Bool) -> some View {
        if on { Image(systemName: "checkmark").font(.caption).foregroundStyle(.secondary) }
    }
    #endif

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: PosterGrid.columns, spacing: Metrics.spacing * 1.5) {
                ForEach(media) { item in
                    SeerrCard(media: item).onAppear { if item.id == media.last?.id { Task { await more() } } }
                }
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.vertical)
            if loading { ProgressView().frame(maxWidth: .infinity).padding() }
        }
        .navigationTitle(list.title)
        .task { if media.isEmpty { await more() } }
    }

    private func more() async {
        guard let seerr, !loading, page < pages else { return }
        loading = true
        defer { loading = false }
        guard let next = try? await seerr.discover(list.path, list.query, page: page + 1) else { return }
        let known = Set(media.map(\.id))
        media += next.media.filter { !known.contains($0.id) }
        page += 1
        pages = next.pages
    }
}

struct SeerrCard: View {
    let media: SeerrMedia
    var size = Metrics.poster
    /// Dans une grille UIKit (Apple TV), la case a le focus et reçoit le clic : comme `ItemCard`.
    var focused: Bool? = nil
    @Environment(\.openItem) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let focused {
                artwork
                    .scaleEffect(focused ? 1.08 : 1)
                    .shadow(color: .black.opacity(focused ? 0.55 : 0), radius: focused ? 24 : 0, y: focused ? 16 : 0)
                    .animation(.easeOut(duration: 0.18), value: focused)
                    .padding(.bottom, Metrics.cardLift)
            } else {
                Button { open(media) } label: { artwork }
                    .cardButton()
                    .padding(.bottom, Metrics.cardLift)
            }
            Text(media.displayTitle).font(.subheadline.weight(.medium)).lineLimit(1)
            Text(media.year ?? "").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: size, alignment: .leading)
        .padding(.top, Metrics.cardLift)
    }

    private var artwork: some View {
                Artwork(url: media.poster)
                    .frame(width: size, height: size * 1.5)
                    .overlay(alignment: .topTrailing) {
                        if media.status >= 2 {
                            Image(systemName: media.status == 5 ? "checkmark.circle.fill" : "clock.fill")
                                .symbolRenderingMode(.palette).foregroundStyle(.white, media.status == 5 ? .green : .orange)
                                .padding(8)
                        }
                    }
                    // La note TMDB en grand, en bas de l'affiche.
                    .overlay(alignment: .bottomLeading) {
                        if let vote = media.voteAverage, vote > 0 {
                            Text(vote.formatted(.number.precision(.fractionLength(1))))
                                .font(.display(24, relativeTo: .title2))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.8), radius: 6)
                                .padding(8)
                        }
                    }
                    .clipShape(.rect(cornerRadius: Metrics.corner))
    }
}

/// La fiche Seerr : résumé, état, bouton Demander ; « Regarder » si c'est déjà dans Jellyfin.
struct SeerrDetailView: View {
    let media: SeerrMedia
    @State private var confirmsRequest = false
    @Environment(\.seerr) private var seerr
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open
    @State private var details: SeerrMedia?
    @State private var similar: [SeerrMedia] = []
    @State private var recommended: [SeerrMedia] = []
    @State private var requested = false
    /// Le titre dans Jellyfin, quand Seerr dit qu'il y est.
    @State private var libraryItem: Item?
    @State private var chosen: Set<Int> = []
    @State private var error: String?

    private var shown: SeerrMedia { details ?? media }
    private var available: Bool { shown.status >= 4 && shown.mediaInfo?.jellyfinMediaId != nil }
    private var trailers: [(name: String, watch: URL, thumbnail: URL)] {
        (shown.relatedVideos ?? []).filter { ["Trailer", "Teaser"].contains($0.type ?? "") }.compactMap { video in
            video.youtube.map { (video.name ?? "Bande-annonce", $0.watch, $0.thumbnail) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2.5) {
                DetailHero(poster: shown.posterLarge, backdrop: shown.backdrop, title: shown.displayTitle,
                           genres: (shown.genres ?? []).map(\.name), certification: shown.certification,
                           overview: shown.overview, facts: facts, score: score,
                           credit: director.map { "\(shown.kind == "tv" ? "Une série de" : "Un film de") \($0.name)" },
                           openCredit: director.map { person in { open(PersonRoute(tmdb: person.id, name: person.name)) } },
                           creditPhoto: director?.photo) {
                    // Dans la bibliothèque : la même fiche qu'un titre de Jellyfin, seul le bouton change.
                    if available, let libraryItem {
                        PlayButton(item: libraryItem, prominent: false)
                        ItemMenuButton(item: libraryItem)
                    } else {
                        // Sur Apple TV, le focus arrive sur ce bouton à l'ouverture de la fiche : un appui de
                        // trop ne doit pas demander le film, on confirme d'abord.
                        DetailButton(title: requestLabel, symbol: requested || shown.status >= 2 ? "clock" : "plus") {
                            #if os(tvOS)
                            confirmsRequest = true
                            #else
                            request()
                            #endif
                        }
                        .confirmationDialog("Demander « \(shown.displayTitle) » ?", isPresented: $confirmsRequest, titleVisibility: .visible) {
                            Button("Demander") { request() }
                        }
                            .disabled(requested || (2...3).contains(shown.status)
                                || (shown.kind == "tv" && chosen.isEmpty && details != nil && !shown.requestableSeasons.isEmpty))
                        SeerrMenuButton(media: shown, trailer: trailers.first?.watch)
                    }
                }
                if shown.kind == "tv", !available, shown.status < 5, !requested, shown.requestableSeasons.count > 1 {
                    seasonPicker
                }
                if let error { Text(error).foregroundStyle(.red).font(.callout).padding(.horizontal, Metrics.margin) }

                if !trailers.isEmpty {
                    Shelf(title: "Bandes-annonces") {
                        ForEach(trailers, id: \.watch) { TrailerCard(name: $0.name, thumbnail: $0.thumbnail, url: $0.watch) }
                    }
                }
                if !similar.isEmpty { Shelf(title: "Similaires") { ForEach(similar) { SeerrCard(media: $0) } } }
                if !recommended.isEmpty { Shelf(title: "Plus à découvrir") { ForEach(recommended) { SeerrCard(media: $0) } } }
                if let cast = shown.credits?.cast, !cast.isEmpty {
                    Shelf(title: "Distribution") {
                        ForEach(cast.prefix(25), id: \.id) { member in
                            CastCard(name: member.name, role: member.character, photo: member.photo) {
                                open(PersonRoute(tmdb: member.id, name: member.name))
                            }
                        }
                    }
                }
                let crew = (shown.credits?.crew ?? []).filter { ["Director", "Screenplay", "Writer"].contains($0.job ?? "") }
                if !crew.isEmpty {
                    Shelf(title: "Derrière la caméra") {
                        ForEach(DetailView.merged(crew, id: \.id, role: { $0.job == "Director" ? "Réalisation" : "Scénario" }).prefix(12),
                                id: \.member.id) { entry in
                            CastCard(name: entry.member.name, role: entry.roles, photo: entry.member.photo) {
                                open(PersonRoute(tmdb: entry.member.id, name: entry.member.name))
                            }
                        }
                    }
                }
                ProvidersList(providers: shown.streamingProviders)
                AboutShelf(title: shown.displayTitle, genres: (shown.genres ?? []).map(\.name), overview: shown.overview, score: score, votes: shown.voteCount)
                TagChips(tags: (shown.keywords ?? []).map(\.name))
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
            if let link = URL(string: "https://www.themoviedb.org/\(shown.kind)/\(shown.id)") {
                ShareLink(item: link, subject: Text(shown.displayTitle))
            }
        }
        #endif
        .task {
            guard let seerr else { return }
            details = try? await seerr.details(media)
            chosen = Set(shown.requestableSeasons.map(\.seasonNumber))
            if available, let id = shown.mediaInfo?.jellyfinMediaId { libraryItem = try? await jellyfin.item(id) }
            async let similar = try? seerr.related(shown, "similar")
            async let recommended = try? seerr.related(shown, "recommendations")
            (self.similar, self.recommended) = await (similar ?? [], recommended ?? [])
        }
    }

    private var director: SeerrMedia.Member? { shown.credits?.crew?.first { $0.job == "Director" } }

    /// Où en est la demande, dit en clair.
    private var requestLabel: String {
        if requested { return "Demande envoyée" }
        switch shown.status {
        case 2: return "En attente de validation"
        case 3: return "En cours d'ajout"
        case 4: return "Demander la suite"
        default: return "Demander"
        }
    }

    /// « 2026 • 2 h 1 » pour un film, « 2024 • 3 saisons » pour une série.
    private var facts: [String] {
        let minutes = shown.runtime ?? shown.episodeRunTime?.first
        return [
            shown.year,
            shown.kind == "tv" ? shown.numberOfSeasons.map { $0 > 1 ? "\($0) saisons" : "1 saison" } : nil,
            minutes.flatMap { $0 > 0 ? (Double($0) * 60).duration : nil },
        ].compactMap(\.self)
    }

    private var score: Int? { shown.voteAverage.flatMap { $0 > 0 ? Int(($0 * 10).rounded()) : nil } }

    private var info: [(label: String, value: String)] {
        let companies = (shown.kind == "tv" ? shown.networks : shown.productionCompanies) ?? []
        let original = shown.originalTitle ?? shown.originalName
        return [
            companies.isEmpty ? nil : (shown.kind == "tv" ? "Chaîne" : "Studio", companies.prefix(3).map(\.name).joined(separator: ", ")),
            (shown.releaseDate ?? shown.firstAirDate)?.longDate.map { (shown.kind == "tv" ? "Première diffusion" : "Date de sortie", $0) },
            shown.certification.map { ("Évaluation de l'âge", $0) },
            original.flatMap { $0 != shown.displayTitle ? ("Titre original", $0) : nil },
        ].compactMap(\.self)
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
                    .glassLabel()
                }
            }
            .padding(.horizontal, Metrics.margin)
        }
        .scrollIndicators(.never)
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
