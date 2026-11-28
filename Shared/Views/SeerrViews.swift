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
                if !trending.isEmpty { SeerrHero(items: Array(trending.prefix(10)), genres: genreNames) }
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
                    ContentUnavailableView("Seerr injoignable", systemImage: "wifi.exclamationmark", description: Text(error))
                }
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed(!trending.isEmpty)
        #if !os(tvOS)
        // Le titre de la page posé sur l'affiche, comme un grand titre de navigation.
        .overlay(alignment: .topLeading) {
            if !trending.isEmpty {
                Text("Découvrir").font(.display(34, relativeTo: .largeTitle))
                    .shadow(color: .black.opacity(0.5), radius: 8)
                    .padding(.horizontal, Metrics.margin)
                    .allowsHitTesting(false)
            }
        }
        #endif
        .navigationTitle("Découvrir")
        #if !os(tvOS)
        .toolbarVisibility(trending.isEmpty ? .automatic : .hidden, for: .navigationBar)
        #endif
        .navigationDestination(for: SeerrList.self) { SeerrGridView(list: $0).pageBackground() }
        .task { await load() }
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
    private func load() async {
        guard let seerr else { return }
        do {
            trending = try await seerr.discover("trending").media
            error = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            return
        }
        async let movieGenres = try? seerr.genres("movie")
        async let tvGenres = try? seerr.genres("tv")
        async let networks = Self.companies(Self.networkIDs, network: true, in: seerr)
        async let studios = Self.companies(Self.studioIDs, network: false, in: seerr)
        await withTaskGroup(of: (String, [SeerrMedia]?).self) { group in
            for row in Self.movies + Self.series {
                group.addTask { (row.list.title, try? await seerr.discover(row.list.path, row.list.query).media) }
            }
            for await (title, found) in group { if let found { rows[title] = found } }
        }
        self.movieGenres = await movieGenres ?? self.movieGenres
        self.tvGenres = await tvGenres ?? self.tvGenres
        self.networks = await networks
        self.studios = await studios
    }

    /// Dans l'ordre de la liste ; ceux que Seerr ne connaît pas sont laissés de côté.
    private static func companies(_ ids: [Int], network: Bool, in seerr: Seerr) async -> [SeerrCompany] {
        var found: [SeerrCompany] = []
        for id in ids {
            if let company = try? await (network ? seerr.network(id) : seerr.studio(id)) { found.append(company) }
        }
        return found
    }
}

/// L'en-tête de Découvrir : l'affiche en grand, puis au centre le genre et la note, le résumé,
/// « En savoir plus » et l'action de Seerr, et des points dont celui en cours se remplit.
struct SeerrHero: View {
    let items: [SeerrMedia]
    let genres: [Int: String]
    @State private var page: Int?
    /// Où en est le défilement automatique de la page en cours, de 0 à 1.
    @State private var progress: Double = 0
    /// L'encoche ou la Dynamic Island à gauche, en paysage.
    @State private var leading: CGFloat = 0
    private static let interval = 8.0

    var body: some View {
        #if os(tvOS)
        SeerrHeroPage(media: items[0], genres: genres).frame(height: 840)
        #else
        VStack(spacing: 18) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { SeerrHeroPage(media: $0, genres: genres, inset: leading).containerRelativeFrame(.horizontal) }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $page)
            .containerRelativeFrame(.vertical) { height, _ in min(height * 0.82, 860) }
            .ignoresSafeArea(edges: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leading = $0 }
            .task(id: page) {
                // Défilement automatique : le point en cours se remplit, puis la page suivante arrive.
                progress = 0
                withAnimation(.linear(duration: Self.interval)) { progress = 1 }
                try? await Task.sleep(for: .seconds(Self.interval))
                guard !Task.isCancelled else { return }
                let index = items.firstIndex { $0.id == page } ?? 0
                withAnimation { page = items[(index + 1) % items.count].id }
            }

            HStack(spacing: 8) {
                ForEach(items) { item in
                    if item.id == (page ?? items.first?.id) {
                        Capsule().fill(.white.opacity(0.3)).frame(width: 52, height: 8)
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white).frame(width: max(8, 52 * progress), height: 8)
                            }
                    } else {
                        Circle().fill(.white.opacity(0.4)).frame(width: 8, height: 8)
                    }
                }
            }
            .animation(.snappy, value: page)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }
        #endif
    }
}

struct SeerrHeroPage: View {
    let media: SeerrMedia
    let genres: [Int: String]
    var inset: CGFloat = 0
    @Environment(\.openItem) private var open
    @Environment(\.seerr) private var seerr
    @Environment(\.jellyfin) private var jellyfin
    @State private var requested = false
    #if !os(tvOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// Sur iPhone en portrait, l'affiche remplit mieux qu'une image en 16:9.
    private var image: URL? {
        #if os(tvOS)
        media.backdrop ?? media.posterLarge
        #else
        sizeClass == .compact ? media.posterLarge ?? media.backdrop : media.backdrop ?? media.posterLarge
        #endif
    }

    var body: some View {
        VStack(spacing: 14) {
            Artwork(url: image)
                // L'affiche se fond dans la page par le bas.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                #if !os(tvOS)
                .onTapGesture { open(media) }
                #endif

            meta
            if let overview = media.overview, !overview.isEmpty {
                Text(overview).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .frame(maxWidth: 520)
                    .padding(.horizontal, Metrics.margin)
            }
            HStack(spacing: 12) {
                Button { open(media) } label: {
                    Label("En savoir plus", systemImage: "info.circle.fill")
                        .font(.headline)
                        .frame(minWidth: 180, minHeight: 34)
                }
                .buttonStyle(.glass)
                .glassLabel()
                .controlSize(.large)
                action
            }
        }
        .padding(.leading, inset)
    }

    /// « Film • Action • Aventure • ★ 6,2 », au centre.
    private var meta: some View {
        HStack(spacing: 8) {
            ForEach(Array(([media.kind == "movie" ? "Film" : "Série"] + (media.genreIds ?? []).prefix(2).compactMap { genres[$0] }).enumerated()),
                    id: \.offset) { index, part in
                if index > 0 { Text("•").foregroundStyle(.secondary) }
                Text(part)
            }
            if let vote = media.voteAverage, vote > 0 {
                Text("•").foregroundStyle(.secondary)
                Label(vote.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                    .labelStyle(StarLabel())
            }
        }
        .font(.subheadline.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, Metrics.margin)
    }

    /// Le bouton rond de Seerr : demander, déjà demandé, ou regarder si c'est dans Jellyfin.
    @ViewBuilder
    private var action: some View {
        let available = media.status >= 4 && media.mediaInfo?.jellyfinMediaId != nil
        Button {
            if available, let id = media.mediaInfo?.jellyfinMediaId {
                Task { if let item = try? await jellyfin.item(id) { open(item) } }
            } else if media.kind == "tv" {
                // Une série se demande saison par saison, depuis sa fiche.
                open(media)
            } else {
                Task { if (try? await seerr?.request(media)) != nil { requested = true } }
            }
        } label: {
            Image(systemName: available ? "play.fill" : requested || media.status >= 2 ? "clock" : "plus")
                .font(.headline)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.glass)
        .glassLabel()
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .disabled(!available && (requested || media.status >= 2))
        .accessibilityLabel(available ? "Regarder" : requested || media.status >= 2 ? "Déjà demandé" : "Demander")
    }
}

/// L'étoile jaune devant la note.
private struct StarLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.foregroundStyle(.yellow)
            configuration.title
        }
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
                AsyncImage(url: company.logo) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit()
                    } else {
                        Text(company.name).font(.headline)
                    }
                }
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
    @State private var media: [SeerrMedia] = []
    @State private var page = 0
    @State private var pages = 1
    @State private var loading = false

    var body: some View {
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
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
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
    @Environment(\.openURL) private var openURL
    @State private var details: SeerrMedia?
    @State private var similar: [SeerrMedia] = []
    @State private var recommended: [SeerrMedia] = []
    @State private var scores: SeerrRatings?
    @State private var requested = false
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
                           overview: shown.overview, facts: facts, ratings: ratings) {
                    if available {
                        DetailButton(title: "Regarder", symbol: "play.fill") {
                            Task { if let id = shown.mediaInfo?.jellyfinMediaId, let item = try? await jellyfin.item(id) { open(item) } }
                        }
                    } else {
                        DetailButton(title: requested ? "Demandé" : shown.statusLabel ?? "Demander",
                                     symbol: requested || shown.status >= 2 ? "clock" : "plus") { request() }
                            .disabled(requested || (2...3).contains(shown.status)
                                || (shown.kind == "tv" && chosen.isEmpty && details != nil && !shown.requestableSeasons.isEmpty))
                    }
                    if let trailer = trailers.first {
                        RoundButton(symbol: "play.rectangle", label: "Bande-annonce") { openURL(trailer.watch) }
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
                    Shelf(title: "Distribution et équipe technique") {
                        ForEach(cast.prefix(25), id: \.id) { CastCard(name: $0.name, role: $0.character, photo: $0.photo) }
                    }
                }
                ProvidersList(providers: shown.streamingProviders)
                AboutShelf(title: shown.displayTitle, genres: (shown.genres ?? []).map(\.name), overview: shown.overview, ratings: ratings)
                TagChips(tags: (shown.keywords ?? []).map(\.name))
                InfoList(rows: info)
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed()
        #if !os(tvOS)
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
            async let similar = try? seerr.related(shown, "similar")
            async let recommended = try? seerr.related(shown, "recommendations")
            async let scores = seerr.ratings(shown)
            (self.similar, self.recommended, self.scores) = await (similar ?? [], recommended ?? [], scores)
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

    /// TMDB, Rotten Tomatoes (critiques et public) et IMDb, quand on les a.
    private var ratings: [Rating] {
        [
            shown.voteAverage.flatMap { $0 > 0 ? Rating(source: "TMDB", value: "\(Int($0 * 10)) %", color: Color(hex: 0x90CEA1)) : nil },
            scores?.rt?.criticsScore.map { Rating(source: "Critiques", value: "\($0) %", color: Color(hex: 0xFA6E59)) },
            scores?.rt?.audienceScore.map { Rating(source: "Public", value: "\($0) %", color: Color(hex: 0xFFB238)) },
            scores?.imdb?.criticsScore.map { Rating(source: "IMDb", value: $0.formatted(.number.precision(.fractionLength(1))), color: Color(hex: 0xF5C518)) },
        ].compactMap(\.self)
    }

    private var info: [(label: String, value: String)] {
        let companies = (shown.kind == "tv" ? shown.networks : shown.productionCompanies) ?? []
        let original = shown.originalTitle ?? shown.originalName
        return [
            companies.isEmpty ? nil : (shown.kind == "tv" ? "Chaîne" : "Studio", companies.prefix(3).map(\.name).joined(separator: ", ")),
            (shown.releaseDate ?? shown.firstAirDate)?.longDate.map { (shown.kind == "tv" ? "Première diffusion" : "Date de sortie", $0) },
            shown.certification.map { ("Évaluation de l'âge", $0) },
            original.flatMap { $0 != shown.displayTitle ? ("Titre original", $0) : nil },
            shown.credits?.crew?.first { $0.job == "Director" }.map { ("Réalisation", $0.name) },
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
