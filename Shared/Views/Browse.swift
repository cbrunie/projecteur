import SwiftUI

/// Tous les films ou toutes les séries, toutes bibliothèques confondues.
struct LibraryView: View {
    let type: String
    let title: String
    @Environment(\.jellyfin) private var jellyfin
    @State private var items: [Item] = []
    @AppStorage("sort") private var sort = Sort.added

    enum Sort: String, CaseIterable {
        case added = "DateCreated", name = "SortName", year = "ProductionYear", rating = "CommunityRating"
        var label: String {
            switch self { case .added: "Ajout récent"; case .name: "Titre"; case .year: "Année"; case .rating: "Note" }
        }
    }

    var body: some View {
        ScrollView {
            #if os(tvOS)
            Picker("Trier par", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.label) } }
                .pickerStyle(.segmented).padding(.horizontal, Metrics.margin).padding(.bottom, 40)
            #endif
            PosterGrid(items: items).padding(.vertical)
        }
        .navigationTitle(title)
        #if !os(tvOS)
        .toolbar {
            Menu("Trier", systemImage: "arrow.up.arrow.down") {
                Picker("Trier par", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.label) } }
            }
        }
        #endif
        .task(id: sort) { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
    }

    // ponytail: toute la bibliothèque d'un coup (quelques Mo pour 5 000 titres) ; paginer
    // avec startIndex/limit si de très grosses bibliothèques rament.
    private func load() async {
        guard let all = try? await jellyfin.items([
            "includeItemTypes": type, "sortBy": sort.rawValue + ",SortName",
            "sortOrder": sort == .name ? "Ascending" : "Descending", "fields": "", "enableImageTypes": "Primary",
        ]) else { return }
        items = all
    }
}

/// Films et séries sous un même onglet (iPhone, iPad, Mac).
struct LibraryTabs: View {
    @AppStorage("libraryType") private var type = "Movie"

    var body: some View {
        LibraryView(type: type, title: type == "Movie" ? "Films" : "Séries")
            .id(type)
            .safeAreaInset(edge: .top) {
                Picker("Bibliothèque", selection: $type) {
                    Text("Films").tag("Movie")
                    Text("Séries").tag("Series")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Metrics.margin)
                .padding(.bottom, 8)
            }
            #if !os(tvOS)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: DownloadsRoute()) { Label("Téléchargements", systemImage: "arrow.down.circle") }
                }
            }
            .navigationDestination(for: DownloadsRoute.self) { _ in DownloadsView().pageBackground() }
            #endif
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
