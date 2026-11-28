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
                VStack(spacing: 0) {
                    NavigationLink(value: LibraryRoute(type: "Movie")) { category("Films", "film") }
                    NavigationLink(value: LibraryRoute(type: "Series")) { category("Séries", "tv") }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Metrics.margin)

                if recent?.isEmpty != true {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Fraîchement sortis").font(.display(20, relativeTo: .title3)).padding(.horizontal, Metrics.margin)
                        if let recent { PosterGrid(items: recent) } else { SkeletonGrid(count: 12) }
                    }
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Bibliothèque")
        // Comme les contrôles de la discothèque dans Platine : l'administration du serveur, pour un admin.
        .toolbar {
            if isAdmin {
                Button("Administration du serveur", systemImage: "slider.horizontal.3") { admin = true }
            }
        }
        .sheet(isPresented: $admin) { AdminView() }
        .task {
            isAdmin = await jellyfin.isAdmin()
            #if DEBUG
            // `-debugAdmin YES` : l'administration ouverte au lancement, pour les captures.
            if UserDefaults.standard.bool(forKey: "debugAdmin") { admin = isAdmin }
            #endif
        }
        .navigationDestination(for: LibraryRoute.self) { route in
            LibraryView(type: route.type, title: route.type == "Movie" ? "Films" : "Séries").pageBackground()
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
                                Text(section.letter).font(.display(20, relativeTo: .title3))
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
        // Le titre et le tri sur la même ligne : pas de grand titre qui mange une ligne de plus.
        .navigationBarTitleDisplayMode(.inline)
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

/// La recherche dans Jellyfin, et dans Seerr pour ce qui n'est pas encore là.
struct SearchView: View {
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.seerr) private var seerr
    @State private var query = ""
    @State private var results: [Item] = []
    @State private var requestable: [SeerrMedia] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2) {
                ItemShelf(title: "Films", items: results.filter { $0.type == "Movie" })
                ItemShelf(title: "Séries", items: results.filter { $0.type == "Series" })
                ItemShelf(title: "Épisodes", items: results.filter { $0.type == "Episode" }, style: .landscape, play: true)
                if !requestable.isEmpty {
                    Shelf(title: "À demander") { ForEach(requestable) { SeerrCard(media: $0) } }
                }
                if !query.isEmpty && results.isEmpty && requestable.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Recherche")
        .searchable(text: $query, prompt: "Films, séries, épisodes")
        .task(id: query) {
            let text = query.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { results = []; requestable = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            async let found = jellyfin.items(["searchTerm": text, "includeItemTypes": "Movie,Series,Episode", "limit": "60"])
            async let asked = seerr?.search(text)
            results = (try? await found) ?? []
            requestable = ((try? await asked) ?? []).filter { $0.status < 5 }
        }
    }
}
