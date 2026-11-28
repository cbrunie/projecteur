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
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.grid = self
        (view.collectionViewLayout as? UICollectionViewFlowLayout)?.headerReferenceSize =
            sections.first?.title == nil ? .zero : CGSize(width: 0, height: 70)
        view.reloadData()
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var grid: IndexedPosterGrid?

        func numberOfSections(in view: UICollectionView) -> Int { grid?.sections.count ?? 0 }

        func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            grid?.sections[section].items.count ?? 0
        }

        func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = view.dequeueReusableCell(withReuseIdentifier: "poster", for: path)
            if let grid {
                // L'environnement SwiftUI ne traverse pas la grille UIKit : on le redonne à chaque case.
                cell.contentConfiguration = UIHostingConfiguration {
                    ItemCard(item: grid.sections[path.section].items[path.item], size: grid.size)
                        .environment(\.jellyfin, grid.jellyfin)
                        .environment(\.openItem, grid.open)
                }
                .margins(.all, 0)
            }
            return cell
        }

        func collectionView(_ view: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                            at path: IndexPath) -> UICollectionReusableView {
            let header = view.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header", for: path)
            (header as? Header)?.label.text = grid?.sections[path.section].title
            return header
        }

        /// Le focus va au bouton de la vignette, pas à la case qui l'entoure.
        func collectionView(_ view: UICollectionView, canFocusItemAt path: IndexPath) -> Bool { false }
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
