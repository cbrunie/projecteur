import SwiftUI
import UIKit

/// La grille d'affiches de la bibliothèque sur Apple TV, avec la réglette native de tvOS à droite
/// (les lettres, réduites à des points). SwiftUI ne la dessine que pour une liste : la grille est
/// une `UICollectionView`, ses cases restent nos vignettes SwiftUI.
struct IndexedPosterGrid: UIViewRepresentable {
    let items: [Item]
    /// Chaque lettre et la première affiche qui y commence ; vide, pas de réglette.
    let index: [(letter: String, item: Int)]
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
        layout.sectionInset = UIEdgeInsets(top: 0, left: Metrics.margin, bottom: Metrics.margin, right: Metrics.margin)
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.clipsToBounds = false
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "poster")
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.grid = self
        view.reloadData()
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var grid: IndexedPosterGrid?

        func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { grid?.items.count ?? 0 }

        func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = view.dequeueReusableCell(withReuseIdentifier: "poster", for: path)
            if let grid {
                // L'environnement SwiftUI ne traverse pas la grille UIKit : on le redonne à chaque case.
                cell.contentConfiguration = UIHostingConfiguration {
                    ItemCard(item: grid.items[path.item], size: grid.size)
                        .environment(\.jellyfin, grid.jellyfin)
                        .environment(\.openItem, grid.open)
                }
                .margins(.all, 0)
            }
            return cell
        }

        /// Le focus va au bouton de la vignette, pas à la case qui l'entoure.
        func collectionView(_ view: UICollectionView, canFocusItemAt path: IndexPath) -> Bool { false }

        func indexTitles(for view: UICollectionView) -> [String]? {
            guard let index = grid?.index, !index.isEmpty else { return nil }
            return index.map(\.letter)
        }

        func collectionView(_ view: UICollectionView, indexPathForIndexTitle title: String, at position: Int) -> IndexPath {
            IndexPath(item: grid?.index[position].item ?? 0, section: 0)
        }
    }

    /// La première affiche de chaque lettre, dans l'ordre de la grille ; « # » hors de l'alphabet.
    static func index(_ items: [Item]) -> [(letter: String, item: Int)] {
        var found: [(letter: String, item: Int)] = []
        for (position, item) in items.enumerated() {
            let first = item.title.first.map { String($0).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased() } ?? "#"
            let letter = first.first?.isLetter == true ? first : "#"
            if !found.contains(where: { $0.letter == letter }) { found.append((letter, position)) }
        }
        return found
    }
}
