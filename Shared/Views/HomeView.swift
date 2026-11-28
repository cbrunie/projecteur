import SwiftUI

/// L'accueil façon app TV : une affiche en grand, puis « Reprendre », « À suivre » et
/// les derniers ajouts de chaque bibliothèque.
struct HomeView: View {
    @Environment(\.jellyfin) private var jellyfin
    // nil tant que rien n'est arrivé : un squelette tient la place.
    @State private var featured: [Item]?
    @State private var resume: [Item]?
    @State private var nextUp: [Item]?
    @State private var latest: [(library: Item, items: [Item])]?
    @State private var error: String?
    @State private var settings = false
    @State private var admin = false
    @State private var isAdmin = false
    @Environment(\.seerr) private var seerr

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2) {
                if let featured {
                    if !featured.isEmpty { Hero(items: featured) }
                } else {
                    SkeletonHero()
                }
                if let resume {
                    ItemShelf(title: "Continuer à regarder", subtitle: "Vos films et séries en cours", items: resume, style: .landscape, play: true)
                } else {
                    SkeletonShelf(style: .landscape)
                }
                if let nextUp {
                    ItemShelf(title: "À suivre", subtitle: "Les prochains épisodes de vos séries", items: nextUp, style: .landscape, play: true)
                }
                if let latest {
                    ForEach(latest, id: \.library.id) { shelf in
                        ItemShelf(title: "Ajouts récents · \(shelf.library.title)", subtitle: "Arrivés dernièrement sur le serveur", items: shelf.items)
                    }
                } else {
                    SkeletonShelf()
                    SkeletonShelf()
                }
                if let error {
                    ContentUnavailableView("Serveur injoignable", systemImage: "wifi.exclamationmark", description: Text(error))
                }
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed(featured?.isEmpty != true)
        .diskFirstTask { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
        #if !os(tvOS)
        .toolbarVisibility(.hidden, for: .navigationBar)
        // Le titre de la page posé sur l'affiche, comme Découvrir.
        .overlay(alignment: .topLeading) {
            if featured?.isEmpty != true {
                Text("Accueil").font(.display(34, relativeTo: .largeTitle))
                    .shadow(color: .black.opacity(0.5), radius: 8)
                    .padding(.horizontal, Metrics.margin)
                    .allowsHitTesting(false)
            }
        }
        // Le compte en haut à droite, comme l'app TV ; sur Apple TV, Réglages est un onglet.
        // Comme Platine : le compte, les téléchargements et les demandes derrière l'avatar ;
        // la roue de l'administration à côté, pour un admin du serveur.
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                if isAdmin {
                    Button { admin = true } label: {
                        Image(systemName: "gearshape.fill").font(.title3).frame(width: 34, height: 34)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .glassLabel()
                    .accessibilityLabel("Administration du serveur")
                }
                Menu {
                    Button("Comptes et réglages", systemImage: "person.crop.circle") { settings = true }
                    NavigationLink(value: DownloadsRoute()) { Label("Téléchargements", systemImage: "arrow.down.circle") }
                    if seerr != nil {
                        NavigationLink(value: RequestsRoute()) { Label("Demandes", systemImage: "tray.and.arrow.down") }
                    }
                } label: {
                    Image(systemName: "person.crop.circle").font(.title3).frame(width: 34, height: 34)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .glassLabel()
                .accessibilityLabel("Compte, téléchargements et demandes")
            }
            .padding(.horizontal, Metrics.margin)
        }
        .sheet(isPresented: $admin) { AdminView() }
        .task {
            isAdmin = await jellyfin.isAdmin()
            #if DEBUG
            // `-debugAdmin YES` : l'administration ouverte au lancement, pour les captures.
            if UserDefaults.standard.bool(forKey: "debugAdmin") { admin = isAdmin }
            #endif
        }
        .sheet(isPresented: $settings) {
            NavigationStack {
                SettingsView().pageBackground().toolbar { Button("OK") { settings = false } }
            }
        }
        #endif
    }

    /// Chaque rayon s'affiche dès qu'il arrive ; un rayon en panne ne retient pas les autres, et ne
    /// remplace jamais par du vide ce qu'on avait déjà.
    private func load() async {
        let fromDisk = Jellyfin.fromDisk
        async let resume = try? jellyfin.resume()
        async let nextUp = try? jellyfin.nextUp()
        async let featured = try? jellyfin.items(["includeItemTypes": "Movie,Series", "sortBy": "DateCreated",
                                                  "sortOrder": "Descending", "imageTypes": "Backdrop", "limit": "8",
                                                  "fields": Jellyfin.listFields + ",Genres,OfficialRating", "isPlayed": "false"])
        async let latest = Self.latest(jellyfin)
        if let found = await featured { self.featured = found }
        if let found = await resume { self.resume = found }
        if let found = await nextUp { self.nextUp = found }
        do {
            self.latest = try await latest
            error = nil
        } catch is CancellationError {
        } catch {
            // Depuis le disque, l'absence de réponse gardée n'est pas une panne.
            guard !fromDisk else { return }
            self.error = error.localizedDescription
            self.featured = self.featured ?? []
            self.resume = self.resume ?? []
            self.latest = self.latest ?? []
        }
    }

    /// Les derniers ajouts de chaque bibliothèque, toutes en même temps.
    @concurrent
    private static func latest(_ jellyfin: Jellyfin) async throws -> [(library: Item, items: [Item])] {
        let libraries = try await jellyfin.views().filter { ["movies", "tvshows"].contains($0.collectionType ?? "") }
        return await withTaskGroup(of: (Int, Item, [Item]).self) { group in
            for (index, library) in libraries.enumerated() {
                group.addTask { (index, library, (try? await jellyfin.latest(in: library.id)) ?? []) }
            }
            var found: [(Int, Item, [Item])] = []
            for await shelf in group { found.append(shelf) }
            return found.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
    }
}

/// L'en-tête de l'accueil : le composant de Découvrir, avec le logo et « Lire ».
struct Hero: View {
    let items: [Item]
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    var body: some View {
        Carousel(items: items) { item, inset in
            // Une scène : l'affiche porte déjà le titre, qui doublerait le logo.
            HeroLayout(image: jellyfin.backdrop(item) ?? jellyfin.poster(item), info: Array((item.genres ?? []).prefix(2)),
                       certification: item.officialRating, inset: inset, open: { open(item) }) {
                TitleLogo(item: item, height: Metrics.landscape * 0.38, alignment: .center)
            } actions: {
                PlayButton(item: item, prominent: false)
                ItemMenuButton(item: item)
            }
        }
    }
}

/// « Lire », « Reprendre · 42 min » ou « Lire S2 · É3 » pour une série.
struct PlayButton: View {
    let item: Item
    var audio: Int?
    var subtitle: Int?
    /// Beige sur l'accueil ; en verre sombre sur une fiche, comme ses voisins.
    var prominent = true
    @Environment(\.jellyfin) private var jellyfin
    @State private var next: Item?

    private var target: Item? { item.type == "Series" || item.type == "Season" ? next : item }

    var body: some View {
        if prominent {
            button
                .buttonStyle(.glassProminent)
                // Le beige du faisceau ne se lit qu'avec un texte sombre.
                .foregroundStyle(Color.brandContent)
        } else {
            button
                .font(.headline)
                .buttonStyle(.glass)
                .glassLabel()
                .controlSize(.large)
        }
    }

    private var button: some View {
        Button {
            if let target { PlayerController.play(target, with: jellyfin, audio: audio, subtitle: subtitle) }
        } label: {
            if !prominent, let target, let progress = target.progress {
                // « ▶ ━━━━── 41 min » : où l'on en est, et ce qui reste.
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                    ProgressView(value: progress).tint(.white).frame(width: 70)
                    Text((target.runtime - target.resumeSeconds).duration).monospacedDigit()
                }
                .padding(.horizontal, 14).frame(minHeight: 34)
            } else if prominent {
                Label(label, systemImage: "play.fill").frame(minWidth: 120)
            } else {
                Label(label, systemImage: "play.fill").lineLimit(1)
                    .padding(.horizontal, 14).frame(minWidth: 130, minHeight: 34)
            }
        }
        .disabled(target == nil)
        .task(id: item.id) { await findNext() }
        .reloadOnPlayback { await findNext() }
    }

    private var label: String {
        guard let target else { return "Lire" }
        let episode = target.type == "Episode" && target.id != item.id ? " \(target.episodeLabel ?? "")" : ""
        if target.resumeSeconds > 0 {
            return "Reprendre\(episode) · \((target.runtime - target.resumeSeconds).duration)"
        }
        return "Lire\(episode)"
    }

    /// Pour une série : l'épisode à suivre, sinon le tout premier.
    private func findNext() async {
        guard item.type == "Series" || item.type == "Season" else { return }
        let series = item.seriesId ?? item.id
        next = try? await jellyfin.nextUp(series: series).first
        if next == nil { next = try? await jellyfin.episodes(series, limit: 1).first }
    }
}
