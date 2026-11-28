#if !os(tvOS)
import AVFoundation
import Observation

/// Les films et épisodes téléchargés pour le hors-ligne (iPhone, iPad, Mac). Le flux HLS de
/// Jellyfin est enregistré tel quel par AVFoundation, avec *toutes* ses pistes de sous-titres :
/// la lecture hors ligne passe par le même lecteur, avec le même menu.
@Observable
final class Downloads: NSObject {
    static let shared = Downloads()

    struct Entry: Codable, Identifiable {
        var item: Item
        /// Relatif au dossier de l'app, qui change d'une installation à l'autre.
        var path: String?
        var progress = 0.0
        var done = false
        var error: String?
        var id: String { item.id }
        var url: URL? { path.map { URL(fileURLWithPath: NSHomeDirectory()).appending(path: $0) } }
    }

    private(set) var entries: [Entry] = []
    @ObservationIgnored private var session: AVAssetDownloadURLSession!
    @ObservationIgnored private var tasks: [String: AVAssetDownloadTask] = [:]
    @ObservationIgnored private var observers: [String: NSKeyValueObservation] = [:]
    private static let file = URL.applicationSupportDirectory.appending(path: "downloads.json")

    override init() {
        super.init()
        entries = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: Self.file))) ?? []
        session = AVAssetDownloadURLSession(configuration: .background(withIdentifier: "fr.cbrunie.projecteur.downloads"),
                                            assetDownloadDelegate: self, delegateQueue: .main)
        // Les téléchargements continuent quand l'app est fermée : on les rattache au retour.
        session.getAllTasks { tasks in
            let downloads = tasks.compactMap { $0 as? AVAssetDownloadTask }
            Task { @MainActor in downloads.forEach { self.track($0) } }
        }
    }

    func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }

    /// Le fichier local d'un titre entièrement téléchargé.
    func local(_ id: String) -> URL? { entry(id).flatMap { $0.done ? $0.url : nil } }

    func start(_ item: Item, with jellyfin: Jellyfin) async {
        guard entry(item.id) == nil || entry(item.id)?.error != nil else { return }
        entries.removeAll { $0.id == item.id }
        entries.append(Entry(item: item))
        save()
        do {
            // La fiche complète : pistes et sous-titres par défaut servent hors ligne.
            let full = try await jellyfin.item(item.id)
            if Demo.isDemo(jellyfin.server) {
                // Mode démo : l'extrait se télécharge tel quel.
                let (temporary, _) = try await URLSession.shared.download(from: Demo.video(item.id))
                let path = "Library/Demo-\(item.id).mp4"
                let file = URL(fileURLWithPath: NSHomeDirectory()).appending(path: path)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: temporary, to: file)
                return update(item.id) { $0.item = full; $0.path = path; $0.progress = 1; $0.done = true }
            }
            let info = try await jellyfin.playbackInfo(full, audio: nil, subtitle: nil)
            guard let source = info.mediaSources.first, let path = source.transcodingUrl,
                  let url = PlayerController.streamURL(path, texts: full.textSubtitles, jellyfin: jellyfin)
            else { throw Jellyfin.Failure.status(415) }
            update(item.id) { $0.item = full }
            // Pas de SubtitleFix : les téléchargements refusent un chargeur, et AVFoundation
            // remet lui-même les sous-titres à l'heure en les enregistrant (mesuré).
            let asset = AVURLAsset(url: url)
            let configuration = AVAssetDownloadConfiguration(asset: asset, title: full.seriesName.map { "\($0) — \(full.title)" } ?? full.title)
            if let poster = jellyfin.poster(full) { configuration.artworkData = try? await URLSession.shared.data(from: poster).0 }
            // Une sélection par sous-titre : AVFoundation les télécharge toutes.
            let preferred = try await asset.load(.preferredMediaSelection)
            if let group = try await asset.loadMediaSelectionGroup(for: .legible) {
                configuration.primaryContentConfiguration.mediaSelections = [preferred] + group.options.map { option in
                    let selection = preferred.mutableCopy() as! AVMutableMediaSelection
                    selection.select(option, in: group)
                    return selection
                }
            }
            let task = session.makeAssetDownloadTask(downloadConfiguration: configuration)
            task.taskDescription = item.id
            track(task)
            task.resume()
        } catch {
            update(item.id) { $0.error = error.localizedDescription }
        }
    }

    func delete(_ id: String) {
        tasks[id]?.cancel()
        if let url = entry(id)?.url { try? FileManager.default.removeItem(at: url) }
        entries.removeAll { $0.id == id }
        forget(id)
        save()
    }

    private func track(_ task: AVAssetDownloadTask) {
        guard let id = task.taskDescription, entry(id) != nil else { return task.cancel() }
        tasks[id] = task
        observers[id] = task.progress.observe(\.fractionCompleted) { progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in self.update(id, save: false) { $0.progress = value } }
        }
    }

    private func forget(_ id: String) {
        tasks[id] = nil
        observers[id] = nil
    }

    private func update(_ id: String, save: Bool = true, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
        if save { self.save() }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: Self.file)
    }
}

extension Downloads: AVAssetDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, willDownloadTo location: URL) {
        let id = assetDownloadTask.taskDescription
        MainActor.assumeIsolated { if let id { update(id) { $0.path = location.relativePath } } }
    }

    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        let id = assetDownloadTask.taskDescription
        MainActor.assumeIsolated { if let id { update(id) { $0.path = location.relativePath } } }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let id = task.taskDescription
        let message = (error as? URLError)?.code == .cancelled ? nil : error?.localizedDescription
        MainActor.assumeIsolated {
            guard let id else { return }
            forget(id)
            update(id) {
                $0.error = message
                $0.done = message == nil && $0.path != nil
                if $0.done { $0.progress = 1 }
            }
        }
    }
}
#endif

extension Item {
    /// Les sous-titres texte, ceux que Jellyfin met dans le manifeste HLS, dans le même ordre.
    var textSubtitles: [MediaStream] { subtitleStreams.filter { $0.isTextSubtitleStream == true } }
}
