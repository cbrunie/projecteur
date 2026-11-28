import ImageIO
import SwiftUI

/// Les images du serveur et de TMDB : téléchargées une fois (le disque via `URLCache`), réduites à
/// la taille affichée et décodées hors du fil principal, puis gardées en mémoire. Le défilement
/// n'a plus qu'à les afficher.
enum ImageLoader {
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()

    private static func key(_ url: URL, _ pixels: Int) -> NSString { "\(url.absoluteString)#\(pixels)" as NSString }

    /// Déjà décodée : à afficher tout de suite, sans attendre.
    static func cached(_ url: URL, pixels: Int) -> UIImage? { memory.object(forKey: key(url, pixels)) }

    static func image(_ url: URL, pixels: Int) async -> UIImage? {
        if let image = cached(url, pixels: pixels) { return image }
        guard let image = await decode(url, pixels: pixels) else { return nil }
        memory.setObject(image, forKey: key(url, pixels), cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        return image
    }

    @concurrent
    private static func decode(_ url: URL, pixels: Int) async -> UIImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: thumbnail)
    }
}

/// Une image chargée par `ImageLoader` à la taille de son cadre, qu'elle remplit.
struct Artwork: View {
    let url: URL?
    @State private var image: UIImage?
    @State private var pixels = 0
    @Environment(\.displayScale) private var scale

    var body: some View {
        Rectangle().fill(Color.base300)
            .overlay {
                // Déjà en mémoire : affichée dès la première image, sans fondu ni attente.
                if let shown = image ?? url.flatMap({ pixels > 0 ? ImageLoader.cached($0, pixels: pixels) : nil }) {
                    Image(uiImage: shown).resizable().scaledToFill()
                }
            }
            .clipped()
            // La plus grande dimension du cadre, arrondie pour partager les tailles voisines.
            .onGeometryChange(for: Int.self) { proxy in
                Int((max(proxy.size.width, proxy.size.height) * scale / 160).rounded(.up)) * 160
            } action: { pixels = min($0, 2400) }
            .task(id: TaskKey(url: url, pixels: pixels)) {
                guard let url, pixels > 0 else { return image = nil }
                if let found = ImageLoader.cached(url, pixels: pixels) { return image = found }
                image = nil
                let start = ContinuousClock.now
                let loaded = await ImageLoader.image(url, pixels: pixels)
                guard !Task.isCancelled else { return }
                // Un fondu seulement pour une image qui s'est fait attendre : arrivée tout de suite
                // (cache disque), elle s'affiche sans animation, qui coûterait des images au défilement.
                if ContinuousClock.now - start > .milliseconds(150) {
                    withAnimation(.easeOut(duration: 0.2)) { image = loaded }
                } else {
                    image = loaded
                }
            }
    }

    private struct TaskKey: Equatable {
        let url: URL?
        let pixels: Int
    }
}

/// Un logo (titre, chaîne, studio) : en entier dans son cadre ; `fallback` tant qu'il n'y en a pas.
struct LogoImage<Fallback: View>: View {
    let url: URL?
    var maxPixels = 900
    @ViewBuilder var fallback: Fallback
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let shown = image ?? url.flatMap({ ImageLoader.cached($0, pixels: maxPixels) }) {
                Image(uiImage: shown).resizable().scaledToFit()
            } else if url == nil || failed {
                fallback
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            guard let url else { return }
            image = await ImageLoader.image(url, pixels: maxPixels)
            failed = image == nil
        }
    }
}
