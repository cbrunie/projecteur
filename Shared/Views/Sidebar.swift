import SwiftUI

#if !os(tvOS)

/// iPad et Mac, rangés exactement comme Platine sur Mac (et comme Musique) : la recherche,
/// l'accueil et Découvrir en haut ; la bibliothèque en section ; les demandes, les
/// téléchargements, l'admin et le compte au pied. Les pages n'ont plus de boutons en haut à droite.
struct SidebarRoot: View {
    /// Les mêmes identifiants que les onglets de l'iPhone, pour les liens `projecteur://`.
    @Binding var page: String
    @Binding var homePath: NavigationPath
    @Binding var discoverPath: NavigationPath
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.seerr) private var seerr
    @Environment(Session.self) private var session
    @State private var isAdmin = false

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { page }, set: { if let new = $0 { page = new } })) {
                row("Rechercher", "magnifyingglass", "search")
                row("Accueil", "house", "home")
                if seerr != nil { row("Découvrir", "sparkles", "discover") }
                Section("Bibliothèque") {
                    row("Récemment ajoutés", "clock", "recent")
                    row("Films", "film", "movies")
                    row("Séries", "tv", "shows")
                }
            }
            // La barre de Coulisse, celle de Platine : mêmes lignes, même sélection, même pied.
            .sidebarList()
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        } detail: {
            detail.id(page)
        }
        .task { isAdmin = await jellyfin.isAdmin() }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case "search": Browser { SearchView() }
        case "discover": Browser(path: $discoverPath) { DiscoverView() }
        case "recent":
            Browser {
                ItemGridPage(title: "Récemment ajoutés", query: ["includeItemTypes": "Movie,Series", "sortBy": "DateCreated",
                                                                "sortOrder": "Descending", "limit": "60"])
            }
        case "movies": Browser { LibraryView(type: "Movie", title: "Films") }
        case "shows": Browser { LibraryView(type: "Series", title: "Séries") }
        case "following": Browser { FollowingView() }
        // L'administration et les réglages ont déjà leur pile de navigation.
        case "admin": AdminView(showsDone: false)
        case "requests": Browser { RequestsView().navigationTitle("Demandes") }
        case "downloads": Browser { DownloadsView() }
        case "account": NavigationStack { SettingsView().pageBackground() }
        default: Browser(path: $homePath) { HomeView() }
        }
    }

    private func row(_ title: String, _ symbol: String, _ tag: String) -> some View {
        SidebarRow(title, systemImage: symbol).tag(tag)
    }

    /// Les suivis, les demandes, les téléchargements et l'admin, puis le compte, comme le pied de Platine.
    private var footer: some View {
        SidebarFooter([.init("Suivis", systemImage: "heart", id: "following"),
                       .init("Demandes", systemImage: "tray.and.arrow.down", id: "requests"),
                       .init("Téléchargements", systemImage: "arrow.down.circle", id: "downloads")]
                          // Le bouclier de JellyTV : l'administration du serveur, pour un admin.
                          + (isAdmin ? [.init("Admin", systemImage: "shield", id: "admin")] : []),
                      account: session.userName.isEmpty ? "Compte" : session.userName, accountID: "account",
                      selected: page, select: { page = $0 }) {
            LogoImage(url: jellyfin.avatar(), maxPixels: 120) {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.brand)
            }
        }
    }
}
#endif

#if os(tvOS)
/// L'Apple TV, rangée comme JellyTV : la barre latérale sur toute la hauteur, le compte en tête
/// (il change d'utilisateur), puis les pages et la bibliothèque, dans l'ordre du Mac et de l'iPad.
struct TVRoot: View {
    @Binding var page: String
    @Binding var homePath: NavigationPath
    @Binding var discoverPath: NavigationPath
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.seerr) private var seerr
    @Environment(Session.self) private var session
    @State private var isAdmin = false

    var body: some View {
        TabView(selection: $page) {
            Tab(session.userName.isEmpty ? "Compte" : session.userName, systemImage: "person.crop.circle", value: "account") {
                NavigationStack { SettingsView().pageBackground() }
            }
            Tab(value: "search", role: .search) { Browser { SearchView() } }
            Tab("Accueil", systemImage: "house", value: "home") { Browser(path: $homePath) { HomeView() } }
            if seerr != nil {
                Tab("Découvrir", systemImage: "sparkles", value: "discover") { Browser(path: $discoverPath) { DiscoverView() } }
            }
            TabSection("Bibliothèque") {
                Tab("Récemment ajoutés", systemImage: "clock", value: "recent") {
                    Browser {
                        ItemGridPage(title: "Récemment ajoutés", query: ["includeItemTypes": "Movie,Series", "sortBy": "DateCreated",
                                                                        "sortOrder": "Descending", "limit": "60"])
                    }
                }
                Tab("Films", systemImage: "film", value: "movies") { Browser { LibraryView(type: "Movie", title: "Films") } }
                Tab("Séries", systemImage: "tv", value: "shows") { Browser { LibraryView(type: "Series", title: "Séries") } }
            }
            // Le pied du Mac et de l'iPad : séparé du reste par un blanc, sans titre.
            TabSection("") {
                Tab("Suivis", systemImage: "heart", value: "following") { Browser { FollowingView() } }
                if seerr != nil {
                    Tab("Demandes", systemImage: "tray.and.arrow.down", value: "requests") { Browser { RequestsView().navigationTitle("Demandes") } }
                }
                if isAdmin {
                    Tab("Admin", systemImage: "shield", value: "admin") { AdminView(showsDone: false) }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .task { isAdmin = await jellyfin.isAdmin() }
    }
}
#endif

/// Une grille d'affiches pour une requête : les ajouts récents.
struct ItemGridPage: View {
    let title: String
    let query: [String: String?]
    @Environment(\.jellyfin) private var jellyfin
    @State private var items: [Item]?

    var body: some View {
        ScrollView {
            if let items {
                if items.isEmpty {
                    ContentUnavailableView(title, systemImage: "square.stack", description: Text("Rien pour l'instant."))
                        .padding(.top, 120)
                } else {
                    PosterGrid(items: items).padding(.vertical)
                }
            } else {
                SkeletonGrid(count: 24).padding(.vertical)
            }
        }
        .navigationTitle(title)
        .diskFirstTask { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
    }

    private func load() async {
        if let found = try? await jellyfin.items(query) { items = found } else if !Jellyfin.fromDisk { items = items ?? [] }
    }
}
/// Les suivis, comme ceux de Platine : les séries, les films et les épisodes mis en favori, en rayons.
struct FollowingView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var items: [Item]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2) {
                if let items {
                    ItemShelf(title: "Séries suivies", items: items.filter { $0.type == "Series" })
                    ItemShelf(title: "Films", items: items.filter { $0.type == "Movie" })
                    ItemShelf(title: "Épisodes", items: items.filter { $0.type == "Episode" }, style: .landscape, play: true)
                } else {
                    SkeletonShelf()
                    SkeletonShelf()
                }
                // Dans le défilement : vide, il ne prendrait aucune place, et un `overlay` non plus.
                if items?.isEmpty == true {
                    ContentUnavailableView("Rien de suivi", systemImage: "heart",
                                           description: Text("Suivez une série ou un film depuis sa fiche (« ••• », Suivre) pour le retrouver ici."))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 120)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical)
        }
        .navigationTitle("Suivis")
        .diskFirstTask { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
    }

    private func load() async {
        if let found = try? await jellyfin.items(["filters": "IsFavorite", "includeItemTypes": "Series,Movie,Episode", "sortBy": "SortName"]) {
            items = found
        } else if !Jellyfin.fromDisk { items = items ?? [] }
    }
}
