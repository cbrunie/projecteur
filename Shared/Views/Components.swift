import SwiftUI

/// Les tailles : une seule interface, à l'échelle de l'écran. iPad et Mac ont leurs propres
/// tailles, entre celles de l'iPhone et celles de la télé, comme l'app TV d'Apple.
enum Metrics {
    #if os(tvOS)
    static let wide = true
    static let poster: CGFloat = 230
    static let landscape: CGFloat = 420
    static let spacing: CGFloat = 40
    static let margin: CGFloat = 80
    static let corner: CGFloat = 16
    static let shelfTitle: CGFloat = 34
    /// Ce que le premier rayon de l’accueil recouvre de l’en-tête plein écran.
    static let heroPeek: CGFloat = 300
    static let heroTitle: CGFloat = 76
    /// La place que prend une vignette soulevée au focus, autour d'elle.
    static let cardLift: CGFloat = 18
    #else
    /// iPad et Mac : en-têtes alignés à gauche, vignettes plus grandes.
    static let wide = Screen.isWide
    static let poster: CGFloat = wide ? 180 : 130
    static let landscape: CGFloat = wide ? 360 : 270
    static let spacing: CGFloat = wide ? 22 : 14
    static let margin: CGFloat = wide ? 44 : 20
    static let corner: CGFloat = wide ? 14 : 10
    static let shelfTitle: CGFloat = wide ? 24 : 20
    static let heroPeek: CGFloat = 0
    static let heroTitle: CGFloat = wide ? 46 : 34
    static let cardLift: CGFloat = 0
    #endif
}

extension View {
    /// Le soulèvement au focus de l'Apple TV ; un simple appui ailleurs.
    @ViewBuilder func cardButton() -> some View {
        #if os(tvOS)
        // Pas `.card` : son plateau carré ressort derrière les photos rondes et les coins arrondis.
        buttonStyle(FocusLiftStyle())
        #else
        // Au pointeur (iPad avec trackpad, Mac) : la vignette se soulève sous la souris.
        buttonStyle(.plain).hoverEffect(.lift)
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
    func callAsFunction(_ person: PersonRoute) { path?.wrappedValue.append(person) }
}

/// Une pile de navigation par onglet, qui sait ouvrir fiches Jellyfin et Seerr.
struct Browser<Root: View>: View {
    /// Fournie par la racine pour l'onglet qui reçoit les liens `projecteur://`.
    var path: Binding<NavigationPath>?
    @ViewBuilder var root: Root
    @State private var own = NavigationPath()

    var body: some View {
        let path = path ?? $own
        // Donnée à chaque page, pas seulement à la pile : sur Apple TV, les pages poussées ne
        // l'héritaient pas, et une vignette d'une fiche (acteur, similaire) n'ouvrait rien.
        let open = OpenItem(path: path)
        NavigationStack(path: path) {
            root
                .pageBackground()
                .compactTitle()
                .environment(\.openItem, open)
                .navigationDestination(for: Item.self) { DetailView(item: $0).pageBackground().environment(\.openItem, open) }
                .navigationDestination(for: SeerrMedia.self) { SeerrDetailView(media: $0).pageBackground().environment(\.openItem, open) }
                .navigationDestination(for: PersonRoute.self) {
                    PersonView(person: nil, tmdb: $0.tmdb, name: $0.name).pageBackground().environment(\.openItem, open)
                }
                .navigationDestination(for: RequestsRoute.self) { _ in
                    RequestsView().pageBackground().compactTitle(pushed: true).environment(\.openItem, open)
                }
                #if !os(tvOS)
                .navigationDestination(for: DownloadsRoute.self) { _ in
                    DownloadsView().pageBackground().compactTitle(pushed: true).environment(\.openItem, open)
                }
                #endif
        }
        .environment(\.openItem, open)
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
    /// Une largeur plus petite qu'à l'ordinaire (la bibliothèque de l'Apple TV, à côté de sa liste).
    var size: CGFloat? = nil
    /// Dans une grille UIKit (la bibliothèque de l'Apple TV), c'est la case qui a le focus et reçoit
    /// le clic : la vignette n'est plus un bouton, elle montre seulement le soulèvement.
    var focused: Bool? = nil
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    private var width: CGFloat { size ?? (style == .poster ? Metrics.poster : Metrics.landscape) }

    private var artwork: some View {
        Artwork(url: style == .poster ? jellyfin.poster(item) : jellyfin.landscape(item))
            .frame(width: width, height: style == .poster ? width * 1.5 : width * 9 / 16)
            .overlay(alignment: .bottom) { progress }
            .overlay(alignment: .topTrailing) { badge }
            .clipShape(.rect(cornerRadius: Metrics.corner))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.cardLift + 8) {
            if let focused {
                artwork
                    .scaleEffect(focused ? 1.08 : 1)
                    .shadow(color: .black.opacity(focused ? 0.55 : 0), radius: focused ? 24 : 0, y: focused ? 16 : 0)
                    .animation(.easeOut(duration: 0.18), value: focused)
            } else {
                Button {
                    play ? PlayerController.play(item, with: jellyfin) : open(item)
                } label: { artwork }
                .cardButton()
                .contextMenu { ItemActions(item: item) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(style == .landscape && item.type == "Episode" ? item.seriesName ?? item.title : item.title)
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        // Au-dessus aussi : l'affiche soulevée couvrirait le sous-titre du rayon.
        .padding(.top, Metrics.cardLift)
    }

    private var subtitle: String? {
        if item.type == "Episode" { return [item.episodeLabel, style == .landscape ? item.title : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ") }
        return item.productionYear.map(String.init)
    }

    @ViewBuilder private var progress: some View {
        if let progress = item.progress {
            ProgressBar(value: progress).padding(10)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        }
    }

    @ViewBuilder private var badge: some View {
        if item.played {
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(Color.brandContent, Color.brand).padding(8)
        } else if let count = item.userData?.unplayedItemCount, count > 0 {
            // Le texte sombre du beige, comme sur « Lire » : le blanc s'y perd.
            Text("\(count)").font(.caption.bold()).foregroundStyle(Color.brandContent)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color.brand, in: .capsule).padding(8)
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
        Button(item.userData?.isFavorite == true ? "Ne plus suivre" : "Suivre", systemImage: item.userData?.isFavorite == true ? "heart.slash" : "heart") {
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

    /// Le rayon de Coulisse, celui de Platine ; le titre ouvre le rayon entier quand il y en a un.
    var body: some View {
        Rail(spacing: Metrics.spacing, margin: Metrics.margin) {
            if let more {
                NavigationLink(value: more) {
                    RailTitle(title, subtitle: subtitle, size: Metrics.shelfTitle, chevron: true)
                }
                .buttonStyle(.plain)
            } else {
                RailTitle(title, subtitle: subtitle, size: Metrics.shelfTitle)
            }
        } content: {
            content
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
    var size = Metrics.poster

    static let columns = [GridItem(.adaptive(minimum: Metrics.poster), spacing: Metrics.spacing, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size), spacing: Metrics.spacing, alignment: .top)], spacing: Metrics.spacing * 1.5) {
            ForEach(items) { ItemCard(item: $0, size: size) }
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
            .scrollIndicators(.never)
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

/// La progression d'une vignette. Dessinée : la `ProgressView` de l'Apple TV scintille pendant
/// le soulèvement au focus.
struct ProgressBar: View {
    let value: Double

    var body: some View {
        Capsule().fill(.white.opacity(0.3))
            .overlay(alignment: .leading) {
                GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * min(max(value, 0), 1)) }
            }
            .frame(height: 5)
    }
}

/// Le titre d'une section de liste. Sur Apple TV, celui de « Genres » dans la bibliothèque : gris,
/// à taille de menu (le titre par défaut de tvOS y est énorme).
struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        #if os(tvOS)
        // Un formulaire les mettrait en capitales ; détaché de la première ligne, comme l'app TV.
        Text(title).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).textCase(nil)
            .padding(.bottom, 12)
        #else
        Text(title)
        #endif
    }
}

extension Section where Parent == SectionTitle, Footer == EmptyView, Content: View {
    init(titled title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { SectionTitle(title) })
    }
}

#if os(tvOS)
/// Une ligne de liste de filtres à gauche, comme la bibliothèque de l'app TV : l'icône dans un rond,
/// sous celle de l'onglet, le texte à taille de menu.
struct FilterRow<Trailing: View>: View {
    let title: String
    let symbol: String
    /// La couleur d'un état ; sans elle, l'icône suit le texte (noire sous le focus).
    var tint: Color? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 17) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                .frame(width: 42, height: 42)
                .background(.white.opacity(0.14), in: .circle)
            Text(title).font(.system(size: 26, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            trailing
        }
        // tvOS ignore `listRowInsets` : l'icône rejoint celle de l'onglet (mesuré, 11 pt).
        .padding(.leading, -11)
    }
}

extension View {
    /// La liste de filtres à gauche, mesurée sur l'app TV : 320 pt, sous l'onglet, la première ligne
    /// à la hauteur du contenu ; le plateau soulevé déborde sans être coupé.
    func filterList() -> some View {
        scrollClipDisabled()
            .frame(width: 330)
            .padding(.leading, -30)
            .padding(.top, 40)
    }
}
#endif

/// Une page vide (rien de suivi, aucune demande, serveur injoignable). Sur Apple TV, le message
/// prend le focus : sans rien de sélectionnable, la télécommande restait coincée dans la page,
/// sans retour possible vers la barre latérale.
struct EmptyState: View {
    let title: String
    let symbol: String
    let description: Text

    init(_ title: String, systemImage: String, description: Text) {
        self.title = title
        symbol = systemImage
        self.description = description
    }

    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: description)
            #if os(tvOS)
            .focusable()
            #endif
    }
}

extension View {
    /// Le fond d'une liste ouverte depuis une autre page (les pages de l'admin). Sur Apple TV, sans
    /// cacher la barre de navigation comme `pageBackground` : une liste poussée sous une barre cachée
    /// se redessine sans fin (l'app gelait sur « Général », mesuré).
    @ViewBuilder func pushedListBackground() -> some View {
        #if os(tvOS)
        background(LinearGradient(colors: [.base300, .base100], startPoint: .top, endPoint: .center).ignoresSafeArea())
        #else
        pageBackground()
        #endif
    }
}
