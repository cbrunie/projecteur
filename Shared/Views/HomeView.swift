import SwiftUI

/// L'accueil façon app TV : une affiche en grand, puis « Reprendre », « À suivre » et
/// les derniers ajouts de chaque bibliothèque.
struct HomeView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var featured: [Item] = []
    @State private var resume: [Item] = []
    @State private var nextUp: [Item] = []
    @State private var latest: [(library: Item, items: [Item])] = []
    @State private var error: String?
    @State private var settings = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2) {
                if !featured.isEmpty { Hero(items: featured) }
                ItemShelf(title: "Continuer à regarder", subtitle: "Vos films et séries en cours", items: resume, style: .landscape, play: true)
                ItemShelf(title: "À suivre", subtitle: "Les prochains épisodes de vos séries", items: nextUp, style: .landscape, play: true)
                ForEach(latest, id: \.library.id) { shelf in
                    ItemShelf(title: "Ajouts récents · \(shelf.library.title)", subtitle: "Arrivés dernièrement sur le serveur", items: shelf.items)
                }
                if let error {
                    ContentUnavailableView("Serveur injoignable", systemImage: "wifi.exclamationmark", description: Text(error))
                }
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed(!featured.isEmpty)
        .task { await load() }
        .refreshable { await load() }
        .reloadOnPlayback { await load() }
        #if !os(tvOS)
        .toolbarVisibility(.hidden, for: .navigationBar)
        // Le titre de la page posé sur l'affiche, comme Découvrir.
        .overlay(alignment: .topLeading) {
            if !featured.isEmpty {
                Text("Accueil").font(.display(34, relativeTo: .largeTitle))
                    .shadow(color: .black.opacity(0.5), radius: 8)
                    .padding(.horizontal, Metrics.margin)
                    .allowsHitTesting(false)
            }
        }
        // Le compte en haut à droite, comme l'app TV ; sur Apple TV, Réglages est un onglet.
        .overlay(alignment: .topTrailing) {
            Button("Comptes et réglages", systemImage: "person.crop.circle") { settings = true }
                .labelStyle(.iconOnly)
                .font(.title2)
                .buttonStyle(.glass)
                .glassLabel()
                .padding(.horizontal, Metrics.margin)
        }
        .sheet(isPresented: $settings) {
            NavigationStack {
                SettingsView().pageBackground().toolbar { Button("OK") { settings = false } }
            }
        }
        #endif
    }

    private func load() async {
        do {
            async let resume = jellyfin.resume()
            async let nextUp = jellyfin.nextUp()
            async let featured = jellyfin.items(["includeItemTypes": "Movie,Series", "sortBy": "DateCreated",
                                                 "sortOrder": "Descending", "imageTypes": "Backdrop", "limit": "8", "fields": Jellyfin.listFields + ",Genres,OfficialRating",
                                                 "isPlayed": "false"])
            let libraries = try await jellyfin.views().filter { ["movies", "tvshows"].contains($0.collectionType ?? "") }
            var latest: [(Item, [Item])] = []
            for library in libraries { latest.append((library, (try? await jellyfin.latest(in: library.id)) ?? [])) }
            (self.resume, self.nextUp, self.featured, self.latest) = try await (resume, nextUp, featured, latest)
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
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
