import SwiftUI

/// L'en-tête de l'accueil et de Découvrir : un carrousel de pages qui défile seul, avec des
/// points dont celui en cours se remplit. Sur Apple TV, la première page seule.
struct Carousel<Element: Identifiable, Page: View>: View {
    let items: [Element]
    /// La page, et le retrait à gauche (l'encoche en paysage) pour son texte.
    @ViewBuilder let page: (Element, CGFloat) -> Page
    @State private var current: Element.ID?
    /// Où en est le défilement automatique de la page en cours, de 0 à 1.
    @State private var progress: Double = 0
    @State private var leading: CGFloat = 0
    private let interval = 8.0

    var body: some View {
        #if os(tvOS)
        if let first = items.first { page(first, 0).frame(height: 840) }
        #else
        VStack(spacing: 18) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { page($0, leading).containerRelativeFrame(.horizontal) }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
            .containerRelativeFrame(.vertical) { height, _ in min(height * 0.8, 860) }
            .ignoresSafeArea(edges: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.leading } action: { leading = $0 }
            .task(id: current) {
                progress = 0
                withAnimation(.linear(duration: interval)) { progress = 1 }
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, !items.isEmpty else { return }
                let index = items.firstIndex { $0.id == current } ?? 0
                withAnimation { current = items[(index + 1) % items.count].id }
            }

            PageDots(ids: items.map(\.id), current: current ?? items.first?.id, progress: progress)
        }
        #endif
    }
}

/// Une page d'en-tête : l'image qui se fond dans la page, le titre (logo ou texte) et une ligne
/// d'infos posés dessus, puis les boutons au centre.
struct HeroLayout<Title: View, Actions: View>: View {
    let image: URL?
    let info: [String]
    var certification: String? = nil
    var score: Int? = nil
    var inset: CGFloat = 0
    let open: () -> Void
    @ViewBuilder var title: Title
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 16) {
            Artwork(url: image)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.65), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 10) {
                        title
                        HStack(spacing: 8) {
                            Text(info.joined(separator: " • ")).lineLimit(1)
                            if let certification { Badge(text: certification).fixedSize() }
                            if let score { TMDBScore(percent: score).fixedSize() }
                        }
                        .font(.subheadline.weight(.medium))
                        .shadow(color: .black.opacity(0.6), radius: 6)
                    }
                    .padding(.horizontal, Metrics.margin)
                }
                .contentShape(.rect)
                #if !os(tvOS)
                .onTapGesture(perform: open)
                #endif

            HStack(spacing: 12) { actions }
        }
        .padding(.leading, inset)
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
