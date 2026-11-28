import SwiftUI

/// La bibliothèque, rangée comme la discothèque de Platine : les rayons en haut, puis les
/// derniers arrivés. Sur Apple TV, Films et Séries sont des onglets.
struct LibraryHome: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var recent: [Item]?
    @State private var isAdmin = false
    @State private var admin = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                #if os(tvOS)
                Text("Bibliothèque").font(.largeTitle.bold()).padding(.horizontal, Metrics.margin)
                #else
                // Le titre et l'administration sur une ligne, avec de l'air au-dessus.
                PageTitle("Bibliothèque") {
                    if isAdmin { HeaderButton("slider.horizontal.3", label: "Administration du serveur") { admin = true } }
                }
                .padding(.horizontal, Metrics.margin)
                #endif
                VStack(spacing: 0) {
                    NavigationLink(value: LibraryRoute(type: "Movie")) { category("Films", "film") }
                    NavigationLink(value: LibraryRoute(type: "Series")) { category("Séries", "tv") }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Metrics.margin)

                if recent?.isEmpty != true {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Fraîchement sortis").font(.display(Metrics.shelfTitle, relativeTo: .title3)).padding(.horizontal, Metrics.margin)
                        if let recent { PosterGrid(items: recent) } else { SkeletonGrid(count: 12) }
                    }
                }
            }
            .padding(.vertical)
        }
        .underEmptyBar()
        // Comme les contrôles de la discothèque dans Platine : l'administration du serveur, pour un admin.
        .titleAfterHeader("Bibliothèque", after: 60)
        .sheet(isPresented: $admin) { AdminView() }
        .task {
            isAdmin = await jellyfin.isAdmin()
            #if DEBUG
            // `-debugAdmin YES` : l'administration ouverte au lancement, pour les captures.
            if UserDefaults.standard.bool(forKey: "debugAdmin") { admin = isAdmin }
            #endif
        }
        .navigationDestination(for: LibraryRoute.self) { route in
            LibraryView(type: route.type, title: route.type == "Movie" ? "Films" : "Séries").pageBackground().compactTitle(pushed: true)
        }
        .diskFirstTask { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
    }

    private func category(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.brand).frame(width: 30)
            Text(title).font(.title3)
            Spacer()
            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    private func load() async {
        let found = try? await jellyfin.items([
            "includeItemTypes": "Movie,Series", "sortBy": "DateCreated", "sortOrder": "Descending", "limit": "24",
            "fields": "", "enableImageTypes": "Primary",
        ])
        if let found { recent = found } else if !Jellyfin.fromDisk { recent = recent ?? [] }
    }
}

struct LibraryRoute: Hashable {
    let type: String
}

/// Tous les films ou toutes les séries, toutes bibliothèques confondues. Par titre, rangés par
/// lettre avec la réglette de Platine ; la grille ne crée que les affiches à l'écran.
struct LibraryView: View {
    let type: String
    let title: String
    @Environment(\.jellyfin) private var jellyfin
    @State private var items: [Item] = []
    @State private var sections: [LetterSection<Item>] = []
    @State private var loaded = false
    #if !os(tvOS)
    @State private var tracker = LetterTracker()
    #endif
    @AppStorage("sort") private var sort = Sort.added

    enum Sort: String, CaseIterable {
        case added = "DateCreated", name = "SortName", year = "ProductionYear", rating = "CommunityRating"
        var label: String {
            switch self { case .added: "Ajout récent"; case .name: "Titre"; case .year: "Année"; case .rating: "Note" }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if !loaded { SkeletonGrid(count: 24).padding(.vertical) }
                #if os(tvOS)
                Picker("Trier par", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.label) } }
                    .pickerStyle(.segmented).padding(.horizontal, Metrics.margin).padding(.bottom, 40)
                PosterGrid(items: items).padding(.vertical)
                #else
                if sort == .name, !sections.isEmpty {
                    LazyVGrid(columns: PosterGrid.columns, spacing: Metrics.spacing * 1.5) {
                        ForEach(sections) { section in
                            Section {
                                ForEach(section.items) { item in
                                    ItemCard(item: item)
                                        .id(item.id)
                                        .tracksLetter(section.letter, id: item.id, in: tracker)
                                }
                            } header: {
                                Text(section.letter).font(.display(Metrics.shelfTitle, relativeTo: .title3))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.margin)
                    .padding(.vertical)
                } else {
                    PosterGrid(items: items).padding(.vertical)
                }
                #endif
            }
            #if !os(tvOS)
            .scrollIndicators(sort == .name ? .never : .automatic)
            .tracksListTop(in: tracker)
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if sort == .name, !sections.isEmpty {
                    AlphabetRail(available: sections.map(\.letter), tracker: tracker) { letter in
                        if let first = sections.first(where: { $0.letter == letter })?.items.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
            }
            #endif
        }
        .navigationTitle(title)
        #if !os(tvOS)
        .toolbar {
            Menu("Trier", systemImage: "arrow.up.arrow.down") {
                Picker("Trier par", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.label) } }
            }
        }
        #endif
        .diskFirstTask(id: sort) { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
    }

    // ponytail: toute la bibliothèque d'un coup (quelques Mo pour 5 000 titres) ; paginer
    // avec startIndex/limit si de très grosses bibliothèques rament.
    private func load() async {
        guard let all = try? await jellyfin.items([
            "includeItemTypes": type, "sortBy": sort.rawValue + ",SortName",
            "sortOrder": sort == .name ? "Ascending" : "Descending", "fields": "", "enableImageTypes": "Primary",
        ]) else {
            if !Jellyfin.fromDisk { loaded = true }
            return
        }
        // Ranger quelques milliers de titres par lettre : hors du fil principal.
        let byName = sort == .name
        let lettered = await Self.letters(all, byName: byName)
        items = all
        sections = lettered
        loaded = true
    }

    @concurrent
    private static func letters(_ items: [Item], byName: Bool) async -> [LetterSection<Item>] {
        byName ? Alphabet.sections(items, name: \.title) : []
    }
}

/// La recherche, comme dans Platine : les recherches récentes, puis ce qu'on a dans la
/// bibliothèque, et ce qu'on peut demander à Seerr. Des squelettes dès la première lettre.
struct SearchView: View {
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.seerr) private var seerr
    @Environment(\.openItem) private var open
    @State private var text = {
        #if DEBUG
        UserDefaults.standard.string(forKey: "debugQuery") ?? ""
        #else
        ""
        #endif
    }()
    @State private var results: [Item] = []
    @State private var requestable: [SeerrMedia] = []
    @State private var loadingLibrary = false
    @State private var loadingSeerr = false
    @State private var recents = SearchHistory.load()

    private var query: String { text.trimmingCharacters(in: .whitespaces) }
    private var titles: [Item] { results.filter { $0.type != "Episode" } }
    private var episodes: [Item] { results.filter { $0.type == "Episode" } }

    var body: some View {
        List {
            #if !os(tvOS)
            // Le titre et le champ dans la page : de l'air au-dessus, et entre les deux.
            VStack(alignment: .leading, spacing: 14) {
                PageTitle("Rechercher")
                SearchField(text: $text, prompt: "Un film, une série, un épisode…") { remember(query) }
            }
            .listRowBackground(Color.clear)
            .noRowSeparator()
            #endif
            if query.isEmpty { recentSearches }
            if loadingLibrary, results.isEmpty { skeleton("Dans votre bibliothèque") }
            if !titles.isEmpty {
                heading("Dans votre bibliothèque")
                ForEach(titles) { item in
                    Button { open(item) } label: {
                        ResultRow(image: jellyfin.poster(item), title: item.title,
                                  subtitle: [item.type == "Series" ? "Série" : "Film", item.productionYear.map(String.init)]
                                    .compactMap(\.self).joined(separator: " · ")) {
                            if item.played { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
            if !episodes.isEmpty {
                heading("Épisodes")
                ForEach(episodes) { item in
                    Button { PlayerController.play(item, with: jellyfin) } label: {
                        ResultRow(image: jellyfin.landscape(item), title: item.title, wide: true,
                                  subtitle: [item.seriesName, item.episodeLabel].compactMap(\.self).joined(separator: " · ")) {
                            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
            if loadingSeerr, requestable.isEmpty, seerr != nil { skeleton("À demander") }
            if !requestable.isEmpty {
                heading("À demander")
                ForEach(requestable) { media in
                    Button { open(media) } label: {
                        ResultRow(image: media.poster, title: media.displayTitle,
                                  subtitle: [media.kind == "movie" ? "Film" : "Série", media.year].compactMap(\.self).joined(separator: " · ")) {
                            RequestBadge(media: media)
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        #if !os(tvOS)
        .scrollDismissesKeyboard(.immediately)
        #endif
        .overlay {
            if !query.isEmpty, !loadingLibrary, !loadingSeerr, results.isEmpty, requestable.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .pageBackground()
        #if os(tvOS)
        .navigationTitle("Rechercher")
        .searchable(text: $text, prompt: "Un film, une série, un épisode…")
        #else
        .underEmptyBar()
        .titleAfterHeader("Rechercher", after: 60)
        #endif
        .task(id: query) { await search(query) }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.display(Metrics.shelfTitle, relativeTo: .title3))
            .padding(.top, 4)
            .listRowBackground(Color.clear)
            .noRowSeparator()
            .accessibilityAddTraits(.isHeader)
    }

    private func search(_ query: String) async {
        guard !query.isEmpty else {
            results = []
            requestable = []
            loadingLibrary = false
            loadingSeerr = false
            return
        }
        // Le squelette dès la première lettre, sans attendre la fin de la frappe.
        loadingLibrary = true
        loadingSeerr = seerr != nil
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        results = []
        requestable = []
        async let local: Void = searchLibrary(query)
        async let remote: Void = searchSeerr(query)
        _ = await (local, remote)
        // Une recherche qu'on laisse à l'écran est gardée : pas les « du », « dun »… de la frappe.
        try? await Task.sleep(for: .seconds(2))
        if !Task.isCancelled, !results.isEmpty || !requestable.isEmpty { remember(query) }
    }

    private func searchLibrary(_ query: String) async {
        let found = try? await jellyfin.items(["searchTerm": query, "includeItemTypes": "Movie,Series,Episode", "limit": "60"])
        guard !Task.isCancelled else { return }
        results = found ?? []
        loadingLibrary = false
    }

    /// Ce que Seerr connaît et qu'on n'a pas encore en entier.
    private func searchSeerr(_ query: String) async {
        guard let seerr else { return }
        let found = try? await seerr.search(query)
        guard !Task.isCancelled else { return }
        requestable = (found ?? []).filter { $0.status < 5 }
        loadingSeerr = false
    }

    private func remember(_ query: String) {
        guard !query.isEmpty else { return }
        recents = SearchHistory.adding(query, to: recents)
        SearchHistory.save(recents)
    }

    // MARK: Recherches récentes

    @ViewBuilder
    private var recentSearches: some View {
        if !recents.isEmpty {
            HStack {
                Text("Recherches récentes").font(.display(Metrics.shelfTitle, relativeTo: .title3)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Effacer") {
                    recents = []
                    SearchHistory.save([])
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
            }
            .listRowBackground(Color.clear)
            .noRowSeparator()
            ForEach(recents, id: \.self) { recent in
                HStack(spacing: 12) {
                    Button { text = recent } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.brand)
                            Text(recent).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.primary)
                    Button { forget(recent) } label: { Image(systemName: "xmark").font(.caption) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Retirer \(recent)")
                }
                .listRowBackground(Color.clear)
            }
        }
    }

    private func forget(_ recent: String) {
        recents.removeAll { $0 == recent }
        SearchHistory.save(recents)
    }

    @ViewBuilder
    private func skeleton(_ title: String) -> some View {
        heading(title)
        ForEach(0 ..< 3, id: \.self) { _ in
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 6).fill(Color.base300).frame(width: 44, height: 66)
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.base300).frame(width: 160, height: 14)
                    RoundedRectangle(cornerRadius: 4).fill(Color.base300).frame(width: 90, height: 11)
                }
            }
            .skeletonPulse()
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
        }
    }
}

/// Une ligne de résultat : l'image, le titre, une ligne d'infos, et ce qu'on veut à droite.
struct ResultRow<Accessory: View>: View {
    let image: URL?
    let title: String
    var wide = false
    let subtitle: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: image)
                .frame(width: wide ? 88 : 44, height: wide ? 50 : 66)
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            accessory
        }
        .contentShape(.rect)
    }
}

/// Demander depuis la liste, comme le bouton de Platine : + ; l'horloge une fois demandé.
struct RequestBadge: View {
    let media: SeerrMedia
    @Environment(\.seerr) private var seerr
    @Environment(\.openItem) private var open
    @State private var requested = false

    var body: some View {
        let pending = requested || media.status >= 2
        Button {
            // Une série se demande saison par saison, depuis sa fiche.
            if media.kind == "tv" { return open(media) }
            Task { if (try? await seerr?.request(media)) != nil { requested = true } }
        } label: {
            Image(systemName: pending ? "clock" : "plus").font(.headline).frame(width: 30, height: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .glassLabel()
        .disabled(pending)
        .accessibilityLabel(pending ? "Déjà demandé" : "Demander")
    }
}

extension View {
    /// Sans trait de séparation ; tvOS n'en a pas.
    @ViewBuilder func noRowSeparator() -> some View {
        #if os(tvOS)
        self
        #else
        listRowSeparator(.hidden)
        #endif
    }
}

/// Les dernières recherches, gardées sur l'appareil.
enum SearchHistory {
    static let key = "searchHistory"
    private static let limit = 15

    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func save(_ recents: [String]) { UserDefaults.standard.set(recents, forKey: key) }

    /// En tête de liste, sans doublon (« Dune » et « dune » comptent pour un), et limité.
    static func adding(_ query: String, to recents: [String]) -> [String] {
        let others = recents.filter { $0.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame }
        return Array(([query] + others).prefix(limit))
    }
}
