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
                ItemShelf(title: "Reprendre", items: resume, style: .landscape, play: true)
                ItemShelf(title: "À suivre", items: nextUp, style: .landscape, play: true)
                ForEach(latest, id: \.library.id) { shelf in
                    ItemShelf(title: "Ajouts récents · \(shelf.library.title)", items: shelf.items)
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
                                                 "sortOrder": "Descending", "imageTypes": "Backdrop", "limit": "8",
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

/// Le grand bandeau : image plein cadre, logo, résumé, Lire et Infos. Un carrousel sur
/// iPhone/iPad/Mac ; sur Apple TV la première affiche, la télécommande descend aux rayons.
struct Hero: View {
    let items: [Item]
    @State private var page: String?
    /// L'encoche ou la Dynamic Island à gauche, en paysage : les images passent dessous, pas le texte.
    @State private var leading: CGFloat = 0

    var body: some View {
        #if os(tvOS)
        HeroPage(item: items[0]).frame(height: 840)
        #else
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(items) { HeroPage(item: $0, inset: leading).containerRelativeFrame(.horizontal) }
            }
            .scrollTargetLayout()
        }
        // Une page = tout l'écran : calées sur la zone sûre, les pages débordaient de l'encoche
        // en paysage et laissaient voir la suivante.
        .contentMargins(.horizontal, 0, for: .scrollContent)
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $page)
        .containerRelativeFrame(.vertical) { height, _ in min(height * 0.72, 720) }
        .ignoresSafeArea(edges: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leading = $0 }
        .task(id: page) {
            // Défilement automatique, comme l'app TV.
            try? await Task.sleep(for: .seconds(8))
            let index = items.firstIndex { $0.id == page } ?? 0
            withAnimation { page = items[(index + 1) % items.count].id }
        }
        #endif
    }
}

struct HeroPage: View {
    let item: Item
    var inset: CGFloat = 0
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    var body: some View {
        Artwork(url: jellyfin.backdrop(item))
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.85), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 14) {
                    TitleLogo(item: item, height: Metrics.landscape * 0.4)
                    Text([item.productionYear.map(String.init), item.genres?.prefix(2).joined(separator: ", ")]
                        .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let overview = item.overview {
                        Text(overview).font(.callout).lineLimit(2).frame(maxWidth: 640, alignment: .leading)
                    }
                    HStack {
                        PlayButton(item: item)
                        Button("Infos", systemImage: "info.circle") { open(item) }
                            .buttonStyle(.glass)
                            .glassLabel()
                    }
                }
                .padding(Metrics.margin)
                .padding(.leading, inset)
                .padding(.bottom, Metrics.spacing)
            }
            .clipped()
            .contentShape(.rect)
            #if !os(tvOS)
            .onTapGesture { open(item) }
            #endif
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
            Label(label, systemImage: "play.fill").frame(minWidth: prominent ? 120 : 170, minHeight: prominent ? nil : 34)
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
