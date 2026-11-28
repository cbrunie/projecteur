import SwiftUI
import UIKit

/// La grille d'affiches de la bibliothèque sur Apple TV : d'un seul tenant, ou en sections titrées
/// (les lettres, les années, les notes). Une `UICollectionView` plutôt qu'une grille SwiftUI : tvOS
/// garde l'onglet à l'écran quand elle défile. Ses cases restent nos vignettes SwiftUI.
struct IndexedPosterGrid: UIViewRepresentable {
    /// Une section sans titre : la grille d'un seul tenant.
    let sections: [(title: String?, items: [Item])]
    let size: CGFloat
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openItem) private var open

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = Metrics.spacing
        layout.minimumLineSpacing = Metrics.spacing
        // Le titre et l'année sous l'affiche, et la place du soulèvement au focus.
        layout.itemSize = CGSize(width: size, height: size * 1.5 + Metrics.cardLift * 2 + 8 + 80)
        layout.sectionInset = UIEdgeInsets(top: 0, left: Metrics.margin, bottom: Metrics.spacing, right: Metrics.margin)
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.clipsToBounds = false
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "poster")
        view.register(Header.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        view.prefetchDataSource = context.coordinator
        #if DEBUG
        // `-debugAutoScroll YES` : la grille défile seule, une rangée par quart de seconde, pour
        // mesurer les saccades sur l'Apple TV sans télécommande.
        if UserDefaults.standard.bool(forKey: "debugAutoScroll") {
            Task { @MainActor [weak view] in
                try? await Task.sleep(for: .seconds(6))
                for _ in 0..<60 {
                    guard let view else { return }
                    let step = size * 1.5 + Metrics.cardLift * 2 + 88 + Metrics.spacing
                    view.setContentOffset(CGPoint(x: 0, y: min(view.contentOffset.y + step, max(0, view.contentSize.height - view.bounds.height))), animated: true)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
        #endif
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.grid = self
        (view.collectionViewLayout as? UICollectionViewFlowLayout)?.headerReferenceSize =
            sections.first?.title == nil ? .zero : CGSize(width: 0, height: 70)
        view.reloadData()
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
        var grid: IndexedPosterGrid?

        func numberOfSections(in view: UICollectionView) -> Int { grid?.sections.count ?? 0 }

        func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            grid?.sections[section].items.count ?? 0
        }

        func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = view.dequeueReusableCell(withReuseIdentifier: "poster", for: path)
            guard let grid else { return cell }
            let item = grid.sections[path.section].items[path.item]
            let jellyfin = grid.jellyfin, size = grid.size
            // La case prend le focus elle-même : tvOS la trouve d'emblée, au lieu de fouiller chaque
            // vignette SwiftUI à chaque appui (la moitié du temps du défilement, mesuré). La vignette
            // suit l'état de la case ; l'environnement SwiftUI ne traverse pas la grille, on le redonne.
            cell.configurationUpdateHandler = { cell, state in
                cell.contentConfiguration = UIHostingConfiguration {
                    ItemCard(item: item, size: size, focused: state.isFocused)
                        .environment(\.jellyfin, jellyfin)
                }
                .margins(.all, 0)
            }
            return cell
        }

        /// Les affiches des rangées qui arrivent, téléchargées et décodées d'avance à la taille que
        /// `Artwork` demandera : elles s'affichent dès leur entrée à l'écran.
        func collectionView(_ view: UICollectionView, prefetchItemsAt paths: [IndexPath]) {
            guard let grid else { return }
            let pixels = Int((grid.size * 1.5 * view.traitCollection.displayScale / 160).rounded(.up)) * 160
            let urls = paths.compactMap { grid.jellyfin.poster(grid.sections[$0.section].items[$0.item]) }
            Task { for url in urls { _ = await ImageLoader.image(url, pixels: min(pixels, 2400)) } }
        }

        func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
            guard let grid else { return }
            grid.open(grid.sections[path.section].items[path.item])
        }

        func collectionView(_ view: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                            at path: IndexPath) -> UICollectionReusableView {
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header", for: path)
            (header as? Header)?.label.text = grid?.sections[path.section].title
            return header
        }

    }

    /// Le titre d'une section : la lettre, l'année, la note, comme les titres des rayons.
    final class Header: UICollectionReusableView {
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = .systemFont(ofSize: Metrics.shelfTitle, weight: .bold)
            label.textColor = .white
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.margin),
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }
    }
}
