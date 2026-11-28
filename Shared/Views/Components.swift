import SwiftUI

/// Les tailles : une seule interface, à l'échelle de l'écran.
enum Metrics {
    #if os(tvOS)
    static let poster: CGFloat = 230
    static let landscape: CGFloat = 420
    static let spacing: CGFloat = 40
    static let margin: CGFloat = 80
    static let corner: CGFloat = 16
    #else
    static let poster: CGFloat = 130
    static let landscape: CGFloat = 270
    static let spacing: CGFloat = 14
    static let margin: CGFloat = 20
    static let corner: CGFloat = 10
    #endif
}

extension View {
    /// Le soulèvement au focus de l'Apple TV ; un simple appui ailleurs.
    @ViewBuilder func cardButton() -> some View {
        #if os(tvOS)
        buttonStyle(.card)
        #else
        buttonStyle(.plain)
        #endif
    }
}

extension EnvironmentValues {
    /// Ouvre une fiche dans la pile de navigation de l'onglet courant.
    @Entry var openItem = OpenItem()
}

struct OpenItem {
    var path: Binding<NavigationPath>?
    func callAsFunction(_ item: Item) { path?.wrappedValue.append(item) }
    func callAsFunction(_ media: SeerrMedia) { path?.wrappedValue.append(media) }
}

/// Une pile de navigation par onglet, qui sait ouvrir fiches Jellyfin et Seerr.
struct Browser<Root: View>: View {
    /// Fournie par la racine pour l'onglet qui reçoit les liens `projecteur://`.
    var path: Binding<NavigationPath>?
    @ViewBuilder var root: Root
    @State private var own = NavigationPath()

    var body: some View {
        let path = path ?? $own
        NavigationStack(path: path) {
            root
                .pageBackground()
                .compactTitle()
                .navigationDestination(for: Item.self) { DetailView(item: $0).pageBackground() }
                .navigationDestination(for: SeerrMedia.self) { SeerrDetailView(media: $0).pageBackground() }
                .navigationDestination(for: RequestsRoute.self) { _ in RequestsView().pageBackground().compactTitle(pushed: true) }
                #if !os(tvOS)
                .navigationDestination(for: DownloadsRoute.self) { _ in DownloadsView().pageBackground().compactTitle(pushed: true) }
                #endif
        }
        .environment(\.openItem, OpenItem(path: path))
    }
}

/// Le logo du titre, ou son nom en grand si le serveur n'en a pas.
struct TitleLogo: View {
    let item: Item
    var height: CGFloat
    /// À gauche par défaut ; centré dans les en-têtes.
    var alignment: Alignment = .leading
    @Environment(\.jellyfin) private var jellyfin

    var body: some View {
        LogoImage(url: jellyfin.logo(item)) {
            Text(item.seriesName ?? item.title).font(.largeTitle.bold()).lineLimit(2)
        }
        .frame(maxHeight: height, alignment: alignment)
        .frame(maxWidth: height * 4, alignment: alignment)
    }
}

enum CardStyle { case poster, landscape }

/// Une vignette : affiche (2:3) ou image (16:9) avec la progression, titre en dessous.
/// `play` lance la lecture au lieu d'ouvrir la fiche (rayons « Reprendre », épisodes).
struct ItemCard: View {
    let item: Item
    var style = CardStyle.poster
    var play = false
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    private var width: CGFloat { style == .poster ? Metrics.poster : Metrics.landscape }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                play ? PlayerController.play(item, with: jellyfin) : open(item)
            } label: {
                Artwork(url: style == .poster ? jellyfin.poster(item) : jellyfin.landscape(item))
                    .frame(width: width, height: style == .poster ? width * 1.5 : width * 9 / 16)
                    .overlay(alignment: .bottom) { progress }
                    .overlay(alignment: .topTrailing) { badge }
                    .clipShape(.rect(cornerRadius: Metrics.corner))
            }
            .cardButton()
            .contextMenu { ItemActions(item: item) }
            VStack(alignment: .leading, spacing: 2) {
                Text(style == .landscape && item.type == "Episode" ? item.seriesName ?? item.title : item.title)
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private var subtitle: String? {
        if item.type == "Episode" { return [item.episodeLabel, style == .landscape ? item.title : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ") }
        return item.productionYear.map(String.init)
    }

    @ViewBuilder private var progress: some View {
        if let progress = item.progress {
            ProgressView(value: progress).tint(.white).padding(10)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        }
    }

    @ViewBuilder private var badge: some View {
        if item.played {
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, .tint).padding(8)
        } else if let count = item.userData?.unplayedItemCount, count > 0 {
            Text("\(count)").font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 3)
                .background(.tint, in: .capsule).padding(8)
        }
    }
}

/// Les actions d'appui long : vu / pas vu, favori, lire depuis le début.
struct ItemActions: View {
    let item: Item
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    var body: some View {
        if !item.isFolder {
            Button("Lire depuis le début", systemImage: "arrow.counterclockwise") {
                PlayerController.play(item, with: jellyfin, fromStart: true)
            }
        }
        Button("Fiche", systemImage: "info.circle") { open(item) }
        #if !os(tvOS)
        if !item.isFolder {
            if Downloads.shared.entry(item.id) == nil {
                Button("Télécharger", systemImage: "arrow.down.circle") { Task { await Downloads.shared.start(item, with: jellyfin) } }
            } else {
                Button("Supprimer le téléchargement", systemImage: "trash") { Downloads.shared.delete(item.id) }
            }
        }
        #endif
        Button(item.played ? "Marquer comme non vu" : "Marquer comme vu", systemImage: item.played ? "eye.slash" : "eye") {
            Task { try? await jellyfin.setPlayed(item.id, !item.played); refresh() }
        }
        Button(item.userData?.isFavorite == true ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: "heart") {
            Task { try? await jellyfin.setFavorite(item.id, item.userData?.isFavorite != true); refresh() }
        }
    }

    private func refresh() { NotificationCenter.default.post(name: .playbackEnded, object: nil) }
}

/// Un rayon horizontal titré ; avec `more`, le titre et son chevron ouvrent le rayon en entier.
struct Shelf<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var more: SeerrList? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let more {
                    NavigationLink(value: more) {
                        HStack(spacing: 6) {
                            Text(title).font(.display(20, relativeTo: .title3))
                            Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(title).font(.display(20, relativeTo: .title3))
                }
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, Metrics.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Metrics.spacing) { content }
                    .padding(.horizontal, Metrics.margin)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

struct ItemShelf: View {
    let title: String
    var subtitle: String? = nil
    let items: [Item]
    var style = CardStyle.poster
    var play = false

    var body: some View {
        if !items.isEmpty {
            Shelf(title: title, subtitle: subtitle) {
                ForEach(items) { ItemCard(item: $0, style: style, play: play) }
            }
        }
    }
}

/// Une grille d'affiches.
struct PosterGrid: View {
    let items: [Item]

    static let columns = [GridItem(.adaptive(minimum: Metrics.poster), spacing: Metrics.spacing, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: Self.columns, spacing: Metrics.spacing * 1.5) {
            ForEach(items) { ItemCard(item: $0) }
        }
        .padding(.horizontal, Metrics.margin)
    }
}

extension View {
    /// L'image de fond va jusqu'aux bords : tout l'écran sur Apple TV, sous la barre d'état ailleurs.
    @ViewBuilder func fullBleed(_ on: Bool = true) -> some View {
        #if os(tvOS)
        ignoresSafeArea(edges: on ? .all : [])
        #else
        ignoresSafeArea(edges: on ? .top : [])
        #endif
    }

    /// Recharge à la fin d'une lecture ou d'un changement vu / favori.
    func reloadOnPlayback(_ action: @escaping () async -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .playbackEnded)) { _ in Task { await action() } }
    }
}

extension Double {
    /// « 1 h 42 » ou « 38 min ».
    var duration: String {
        let minutes = Int(self / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(String(format: "%02d", minutes % 60))" : "\(minutes) min"
    }
}

/// Un rayon en attente : son titre et des cartes grises qui pulsent, à la place exacte du vrai.
struct SkeletonShelf: View {
    var style = CardStyle.poster
    var count = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 6).fill(Color.base300).frame(width: 190, height: 22)
                .padding(.horizontal, Metrics.margin)
            ScrollView(.horizontal) {
                HStack(spacing: Metrics.spacing) {
                    ForEach(0 ..< count, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: Metrics.corner).fill(Color.base300)
                            .frame(width: style == .poster ? Metrics.poster : Metrics.landscape,
                                   height: style == .poster ? Metrics.poster * 1.5 : Metrics.landscape * 9 / 16)
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .scrollDisabled(true)
            .scrollIndicators(.hidden)
        }
        .skeletonPulse()
        .accessibilityHidden(true)
    }
}

/// Une grille d'affiches en attente.
struct SkeletonGrid: View {
    var count = 18

    var body: some View {
        LazyVGrid(columns: PosterGrid.columns, spacing: Metrics.spacing * 1.5) {
            ForEach(0 ..< count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Metrics.corner).fill(Color.base300).aspectRatio(2 / 3, contentMode: .fit)
            }
        }
        .padding(.horizontal, Metrics.margin)
        .skeletonPulse()
        .accessibilityHidden(true)
    }
}

/// Un en-tête en attente, de la taille du vrai.
struct SkeletonHero: View {
    var body: some View {
        VStack(spacing: 18) {
            Rectangle().fill(Color.base300)
                .containerRelativeFrame(.vertical) { height, _ in min(height * 0.8, 860) }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            Capsule().fill(Color.base300).frame(width: 140, height: 50)
        }
        .skeletonPulse()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Le battement lent des squelettes ; immobile avec « Réduire les animations ».
    func skeletonPulse() -> some View { modifier(SkeletonPulse()) }

    /// Comme `.task`, lancé deux fois : d'abord avec les réponses gardées sur l'appareil, affichées
    /// aussitôt, puis avec le serveur. L'action ne doit rien effacer quand une réponse manque.
    func diskFirstTask(id: some Equatable = 0, _ action: @escaping () async -> Void) -> some View {
        task(id: id) {
            await Jellyfin.$fromDisk.withValue(true) { await action() }
            await action()
        }
    }
}

private struct SkeletonPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.5 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

extension View {
    /// Le titre de la barre seulement une fois l'en-tête dépassé : en haut, l'image et son logo suffisent.
    /// Le titre reste celui de la page pour le bouton retour des pages suivantes.
    func titleAfterHeader(_ title: String) -> some View { modifier(TitleAfterHeader(title: title)) }
}

private struct TitleAfterHeader: ViewModifier {
    let title: String
    @State private var scrolled = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(.headline).opacity(scrolled ? 1 : 0)
                        .animation(.easeOut(duration: 0.2), value: scrolled)
                }
            }
            // Le flou sous la barre seulement une fois l'en-tête dépassé : en haut, l'image reste nette.
            .scrollEdgeEffectHidden(!scrolled, for: .top)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > geometry.containerSize.height * 0.55
            } action: { _, past in
                scrolled = past
            }
            #endif
    }
}

extension View {
    /// Le grand titre à gauche, sur la même ligne que les boutons de la barre : pas une ligne de
    /// boutons puis une ligne de titre. Une page qui choisit son propre mode (un en-tête) le garde.
    /// `pushed` : une page ouverte depuis une autre. iOS ne pose pas de grand titre à côté du bouton
    /// retour : son titre va au centre de la ligne des boutons.
    @ViewBuilder func compactTitle(pushed: Bool = false) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        toolbarTitleDisplayMode(pushed ? .inline : .inlineLarge)
        #else
        self
        #endif
    }
}
