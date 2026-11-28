#if !os(tvOS)
import SwiftUI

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
                    row("Favoris", "heart", "favorites")
                }
            }
            // La sélection discrète de Platine et de Musique : un gris, pas un aplat de couleur.
            .tint(.white.opacity(0.14))
            .environment(\.defaultMinListRowHeight, 30)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .toolbar(removing: .sidebarToggle)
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
        case "favorites":
            Browser {
                ItemGridPage(title: "Favoris", query: ["filters": "IsFavorite", "includeItemTypes": "Movie,Series,Episode",
                                                       "sortBy": "SortName"])
            }
        // L'administration et les réglages ont déjà leur pile de navigation.
        case "admin": AdminView(showsDone: false)
        case "requests": Browser { RequestsView().navigationTitle("Demandes") }
        case "downloads": Browser { DownloadsView() }
        case "account": NavigationStack { SettingsView().pageBackground() }
        default: Browser(path: $homePath) { HomeView() }
        }
    }

    private func row(_ title: String, _ symbol: String, _ tag: String) -> some View {
        Label {
            // Sans couleur explicite, la ligne choisie s'efface quand la fenêtre n'a plus le focus.
            Text(title).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.brand)
        }
        .tag(tag)
    }

    /// Les demandes et les téléchargements, puis le compte, comme le pied de Platine.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            footerButton("Demandes", "tray.and.arrow.down", "requests")
            footerButton("Téléchargements", "arrow.down.circle", "downloads")
            // Le bouclier de JellyTV : l'administration du serveur, pour un admin.
            if isAdmin { footerButton("Admin", "shield", "admin") }
            Divider().padding(.vertical, 6)
            // Le compte s'ouvre en grand dans la page, pas dans une feuille.
            Button { page = "account" } label: {
                HStack(spacing: 10) {
                    LogoImage(url: jellyfin.avatar(), maxPixels: 120) {
                        Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Color.brand)
                    }
                    .frame(width: 26, height: 26)
                    .clipShape(.circle)
                    Text(session.userName.isEmpty ? "Compte" : session.userName).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(page == "account" ? Color.white.opacity(0.1) : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }

    private func footerButton(_ title: String, _ symbol: String, _ target: String) -> some View {
        Button { page = target } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(Color.brand)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(page == target ? Color.white.opacity(0.1) : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Une grille d'affiches pour une requête : les ajouts récents, les favoris.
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
#endif
