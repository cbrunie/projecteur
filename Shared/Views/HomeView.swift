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

/// L'en-tête de l'accueil, comme celui de Découvrir : l'affiche en grand, le logo, les genres et
/// l'âge ; Lire (avec la progression d'une reprise) et les favoris ; des points qui se remplissent.
/// Sur Apple TV, la première affiche seule : la télécommande descend aux rayons.
struct Hero: View {
    let items: [Item]
    @State private var page: String?
    /// Où en est le défilement automatique de la page en cours, de 0 à 1.
    @State private var progress: Double = 0
    /// L'encoche ou la Dynamic Island à gauche, en paysage.
    @State private var leading: CGFloat = 0
    private static let interval = 8.0

    var body: some View {
        #if os(tvOS)
        HeroPage(item: items[0]).frame(height: 840)
        #else
        VStack(spacing: 18) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { HeroPage(item: $0, inset: leading).containerRelativeFrame(.horizontal) }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $page)
            .containerRelativeFrame(.vertical) { height, _ in min(height * 0.8, 860) }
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

            PageDots(ids: items.map(\.id), current: page ?? items.first?.id, progress: progress)
        }
        #endif
    }
}

/// Les points sous un carrousel : celui de la page en cours s'allonge et se remplit.
struct PageDots<ID: Hashable>: View {
    let ids: [ID]
    let current: ID?
    let progress: Double

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ids, id: \.self) { id in
                if id == current {
                    Capsule().fill(.white.opacity(0.3)).frame(width: 52, height: 8)
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white).frame(width: max(8, 52 * progress), height: 8)
                        }
                } else {
                    Circle().fill(.white.opacity(0.4)).frame(width: 8, height: 8)
                }
            }
        }
        .animation(.snappy, value: current)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

struct HeroPage: View {
    let item: Item
    var inset: CGFloat = 0
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open
    @State private var favorite: Bool?
    #if !os(tvOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// Sur iPhone en portrait, l'affiche remplit mieux qu'une image en 16:9.
    private var image: URL? {
        #if os(tvOS)
        jellyfin.backdrop(item)
        #else
        sizeClass == .compact ? jellyfin.poster(item) ?? jellyfin.backdrop(item) : jellyfin.backdrop(item)
        #endif
    }

    var body: some View {
        VStack(spacing: 16) {
            Artwork(url: image)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 10) {
                        TitleLogo(item: item, height: Metrics.landscape * 0.38)
                        HStack(spacing: 8) {
                            Text((item.genres ?? []).prefix(2).joined(separator: " • "))
                            if let rating = item.officialRating { Badge(text: rating) }
                        }
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.6), radius: 6)
                    }
                    .padding(.horizontal, Metrics.margin)
                }
                .contentShape(.rect)
                #if !os(tvOS)
                .onTapGesture { open(item) }
                #endif

            HStack(spacing: 12) {
                PlayButton(item: item, prominent: false)
                let isFavorite = favorite ?? (item.userData?.isFavorite == true)
                RoundButton(symbol: isFavorite ? "checkmark" : "plus", label: isFavorite ? "Retirer des favoris" : "Ajouter aux favoris") {
                    favorite = !isFavorite
                    Task { try? await jellyfin.setFavorite(item.id, !isFavorite) }
                }
            }
        }
        .padding(.leading, inset)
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
                .frame(minWidth: 170, minHeight: 34)
            } else {
                Label(label, systemImage: "play.fill").frame(minWidth: prominent ? 120 : 170, minHeight: prominent ? nil : 34)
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
