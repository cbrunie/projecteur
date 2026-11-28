#if !os(tvOS)
import SwiftUI

/// iPad et Mac, rangés comme JellyTV et Platine : tout dans la barre latérale. Accueil, Découvrir,
/// les demandes et la recherche en haut ; la bibliothèque (ajouts récents, films, séries, favoris,
/// téléchargements) en section ; le compte en bas. Les pages n'ont plus de boutons en haut à droite.
struct SidebarRoot: View {
    /// Les mêmes identifiants que les onglets de l'iPhone, pour les liens `projecteur://`.
    @Binding var page: String
    @Binding var homePath: NavigationPath
    @Binding var discoverPath: NavigationPath
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.seerr) private var seerr
    @Environment(Session.self) private var session
    @State private var isAdmin = false
    @State private var admin = false
    @State private var settings = false

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { page }, set: { if let new = $0 { page = new } })) {
                row("Accueil", "house", "home")
                if seerr != nil {
                    row("Découvrir", "sparkles", "discover")
                    row("Mes demandes", "tray.and.arrow.down", "requests")
                }
                row("Rechercher", "magnifyingglass", "search")
                Section("Bibliothèque") {
                    row("Ajoutés récemment", "clock", "recent")
                    row("Films", "film", "movies")
                    row("Séries", "tv", "shows")
                    row("Favoris", "heart", "favorites")
                    row("Téléchargements", "arrow.down.circle", "downloads")
                }
                if isAdmin {
                    Section("Serveur") {
                        Button { admin = true } label: { label("Administration", "slider.horizontal.3") }
                            .buttonStyle(.plain)
                    }
                }
            }
            // La sélection discrète de Platine et de Musique : un gris, pas l'aplat beige qui cache le texte.
            .tint(.white.opacity(0.14))
            .safeAreaInset(edge: .bottom, spacing: 0) { account }
            .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            detail.id(page)
        }
        .sheet(isPresented: $admin) { AdminView() }
        .sheet(isPresented: $settings) {
            NavigationStack {
                SettingsView().pageBackground().toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { settings = false } } }
            }
        }
        .task { isAdmin = await jellyfin.isAdmin() }
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case "discover": Browser(path: $discoverPath) { DiscoverView() }
        case "requests": Browser { RequestsView().navigationTitle("Mes demandes") }
        case "search": Browser { SearchView() }
        case "recent":
            Browser {
                ItemGridPage(title: "Ajoutés récemment", query: ["includeItemTypes": "Movie,Series", "sortBy": "DateCreated",
                                                                "sortOrder": "Descending", "limit": "60"])
            }
        case "movies": Browser { LibraryView(type: "Movie", title: "Films") }
        case "shows": Browser { LibraryView(type: "Series", title: "Séries") }
        case "favorites":
            Browser {
                ItemGridPage(title: "Favoris", query: ["filters": "IsFavorite", "includeItemTypes": "Movie,Series,Episode",
                                                       "sortBy": "SortName"])
            }
        case "downloads": Browser { DownloadsView() }
        default: Browser(path: $homePath) { HomeView() }
        }
    }

    private func row(_ title: String, _ symbol: String, _ tag: String) -> some View {
        label(title, symbol).tag(tag)
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        Label {
            // Sans couleur explicite, la ligne choisie s'efface quand la fenêtre n'a plus le focus.
            Text(title).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.brand)
        }
    }

    /// Le compte, au pied de la barre, comme JellyTV : la photo et le nom ; un clic ouvre les réglages.
    private var account: some View {
        Button { settings = true } label: {
            HStack(spacing: 10) {
                LogoImage(url: jellyfin.avatar(), maxPixels: 120) {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                }
                .frame(width: 28, height: 28)
                .clipShape(.circle)
                Text(session.userName).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "gearshape").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Compte et réglages")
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
