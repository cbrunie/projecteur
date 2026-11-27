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
                if !trending.isEmpty { SeerrHero(items: Array(trending.prefix(10))) }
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
        .navigationTitle("Découvrir")
        #if !os(tvOS)
        .toolbarVisibility(trending.isEmpty ? .automatic : .hidden, for: .navigationBar)
        #endif
        .navigationDestination(for: SeerrList.self) { SeerrGridView(list: $0).pageBackground() }
        .task { await load() }
        .refreshable { await load() }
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

/// Le carrousel en tête de Découvrir : l'affiche en grand, et des points pour savoir où l'on est.
struct SeerrHero: View {
    let items: [SeerrMedia]
    @State private var page: Int?
    /// L'encoche ou la Dynamic Island à gauche, en paysage.
    @State private var leading: CGFloat = 0

    var body: some View {
        #if os(tvOS)
        SeerrHeroPage(media: items[0]).frame(height: 840)
        #else
        VStack(spacing: 14) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { SeerrHeroPage(media: $0, inset: leading).containerRelativeFrame(.horizontal) }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $page)
            .containerRelativeFrame(.vertical) { height, _ in min(height * 0.74, 760) }
            .ignoresSafeArea(edges: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leading = $0 }
            .task(id: page) {
                // Défilement automatique, comme l'accueil.
                try? await Task.sleep(for: .seconds(8))
                let index = items.firstIndex { $0.id == page } ?? 0
                withAnimation { page = items[(index + 1) % items.count].id }
            }

            HStack(spacing: 6) {
                ForEach(items) { item in
                    let current = item.id == (page ?? items.first?.id)
                    Capsule()
                        .fill(current ? Color.brand : .white.opacity(0.3))
                        .frame(width: current ? 18 : 6, height: 6)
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
    var inset: CGFloat = 0
    @Environment(\.openItem) private var open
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
        Artwork(url: image)
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: Color.base100.opacity(0.96), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(media.displayTitle).font(.display(34, relativeTo: .largeTitle)).lineLimit(2)
                    Text([media.kind == "movie" ? "Film" : "Série", media.year,
                          media.voteAverage.flatMap { $0 > 0 ? "★ " + $0.formatted(.number.precision(.fractionLength(1))) : nil }]
                        .compactMap(\.self).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let overview = media.overview, !overview.isEmpty {
                        Text(overview).font(.callout).lineLimit(2).frame(maxWidth: 640, alignment: .leading)
                    }
                    HStack {
                        Button("En savoir plus", systemImage: "info.circle") { open(media) }
                            .buttonStyle(.glassProminent)
                            .foregroundStyle(Color.brandContent)
                        if let status = media.statusLabel {
                            Label(status, systemImage: media.status == 5 ? "checkmark.circle.fill" : "clock.fill")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .glassEffect()
                        }
                    }
                }
                .padding(Metrics.margin)
                .padding(.leading, inset)
                .padding(.bottom, Metrics.spacing)
            }
            .clipped()
            .contentShape(.rect)
            #if !os(tvOS)
            .onTapGesture { open(media) }
            #endif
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
