import SwiftUI
import UIKit

/// La hauteur de la bande au-dessus de la grille, où flotte le bouton Grille/Sections.
enum PosterGridStrip { static let height: CGFloat = 76 }

/// Une grille d'affiches sur Apple TV : la bibliothèque, Tendances, les chaînes, les studios…
/// D'un seul tenant, ou en sections titrées. Une `UICollectionView` plutôt qu'une grille SwiftUI :
/// tvOS garde l'onglet à l'écran au défilement, et les cases prennent le focus elles-mêmes (une
/// grille SwiftUI faisait fouiller chaque vignette à chaque appui : le défilement saccadait).
/// Un bouton peut flotter en haut à droite ; la flèche haut y mène depuis n'importe quelle colonne.
struct PosterGridTV<Element: Identifiable, Cell: View>: UIViewRepresentable {
    struct Toggle {
        let title: String
        let symbol: String
        let action: () -> Void
    }

    /// Une section sans titre : la grille d'un seul tenant.
    let sections: [(title: String?, items: [Element])]
    let size: CGFloat
    var toggle: Toggle? = nil
    /// L'affiche à précharger pour les rangées qui arrivent.
    var prefetch: (Element) -> URL? = { _ in nil }
    /// La dernière case est demandée : la page suivante d'une liste paginée.
    var reachedEnd: (() -> Void)? = nil
    let select: (Element) -> Void
    /// La vignette, et si sa case a le focus.
    @ViewBuilder let cell: (Element, Bool) -> Cell

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Host {
        let host = Host(size: size)
        host.grid.dataSource = context.coordinator
        host.grid.delegate = context.coordinator
        host.grid.prefetchDataSource = context.coordinator
        host.button.addAction(UIAction { [weak coordinator = context.coordinator] _ in coordinator?.view?.toggle?.action() },
                              for: .primaryActionTriggered)
        return host
    }

    func updateUIView(_ host: Host, context: Context) {
        context.coordinator.view = self
        host.layout.headerReferenceSize = sections.first?.title == nil ? .zero : CGSize(width: 0, height: 70)
        host.show(toggle)
        host.grid.reloadData()
    }

    /// La grille, et au-dessus la bande du bouton : un guide de focus la couvre à gauche du bouton,
    /// la flèche haut depuis n'importe quelle colonne arrive donc sur lui.
    final class Host: UIView {
        let layout = UICollectionViewFlowLayout()
        let grid: UICollectionView
        let button = UIButton(configuration: .glass())
        private let guide = UIFocusGuide()

        init(size: CGFloat) {
            layout.minimumInteritemSpacing = Metrics.spacing
            layout.minimumLineSpacing = Metrics.spacing
            // Le titre et l'année sous l'affiche, et la place du soulèvement au focus.
            layout.itemSize = CGSize(width: size, height: size * 1.5 + Metrics.cardLift * 2 + 8 + 80)
            layout.sectionInset = UIEdgeInsets(top: 0, left: Metrics.margin, bottom: Metrics.spacing, right: Metrics.margin)
            grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
            super.init(frame: .zero)
            grid.backgroundColor = .clear
            grid.clipsToBounds = false
            grid.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "poster")
            grid.register(Header.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
            for view in [grid, button] as [UIView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                addSubview(view)
            }
            addLayoutGuide(guide)
            guide.preferredFocusEnvironments = [button]
            NSLayoutConstraint.activate([
                grid.topAnchor.constraint(equalTo: topAnchor, constant: PosterGridStrip.height),
                grid.leadingAnchor.constraint(equalTo: leadingAnchor),
                grid.trailingAnchor.constraint(equalTo: trailingAnchor),
                grid.bottomAnchor.constraint(equalTo: bottomAnchor),
                button.topAnchor.constraint(equalTo: topAnchor),
                button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.margin),
                guide.topAnchor.constraint(equalTo: topAnchor),
                guide.bottomAnchor.constraint(equalTo: grid.topAnchor),
                guide.leadingAnchor.constraint(equalTo: leadingAnchor),
                guide.trailingAnchor.constraint(equalTo: button.leadingAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        func show(_ toggle: Toggle?) {
            button.isHidden = toggle == nil
            guide.isEnabled = toggle != nil
            guard let toggle else { return }
            var configuration = button.configuration ?? .glass()
            configuration.title = toggle.title
            configuration.image = UIImage(systemName: toggle.symbol)
            configuration.imagePadding = 12
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
                var attributes = $0
                attributes.font = .systemFont(ofSize: 24, weight: .medium)
                return attributes
            }
            button.configuration = configuration
        }
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
        var view: PosterGridTV?

        private func element(_ path: IndexPath) -> Element? { view?.sections[path.section].items[path.item] }

        func numberOfSections(in collection: UICollectionView) -> Int { view?.sections.count ?? 0 }

        func collectionView(_ collection: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            view?.sections[section].items.count ?? 0
        }

        func collectionView(_ collection: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = collection.dequeueReusableCell(withReuseIdentifier: "poster", for: path)
            guard let view, let element = element(path) else { return cell }
            let make = view.cell
            // La vignette suit l'état de focus de la case.
            cell.configurationUpdateHandler = { cell, state in
                cell.contentConfiguration = UIHostingConfiguration { make(element, state.isFocused) }.margins(.all, 0)
            }
            if path.section == view.sections.count - 1, path.item == view.sections[path.section].items.count - 1 {
                view.reachedEnd?()
            }
            return cell
        }

        func collectionView(_ collection: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                            at path: IndexPath) -> UICollectionReusableView {
            let header = collection.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header", for: path)
            (header as? Header)?.label.text = view?.sections[path.section].title
            return header
        }

        /// Les affiches des rangées qui arrivent, décodées d'avance à la taille que `Artwork` demandera.
        func collectionView(_ collection: UICollectionView, prefetchItemsAt paths: [IndexPath]) {
            guard let view else { return }
            let pixels = min(Int((view.size * 1.5 * collection.traitCollection.displayScale / 160).rounded(.up)) * 160, 2400)
            let urls = paths.compactMap { element($0).flatMap(view.prefetch) }
            Task { for url in urls { _ = await ImageLoader.image(url, pixels: pixels) } }
        }

        func collectionView(_ collection: UICollectionView, didSelectItemAt path: IndexPath) {
            if let element = element(path) { view?.select(element) }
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
