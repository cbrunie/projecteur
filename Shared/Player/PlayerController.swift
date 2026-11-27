import AVKit

extension Notification.Name {
    /// Une lecture s'arrête : les rayons « Reprendre » et les fiches se rechargent.
    static let playbackEnded = Notification.Name("playbackEnded")
}

/// Le lecteur natif d'Apple (`AVPlayerViewController`) sur le HLS de Jellyfin : sous-titres
/// texte en pistes WebVTT dans le menu système, PiP, AirPlay, infos sur Apple TV. Il rend
/// compte de la lecture au serveur, propose de passer l'intro et enchaîne l'épisode suivant.
final class PlayerController: AVPlayerViewController, AVPlayerViewControllerDelegate {
    private let jellyfin: Jellyfin
    private var item: Item
    private var audio: Int?
    /// Le choix de la fiche : nil = défaut du serveur, -1 = aucun.
    private var subtitle: Int?
    private var session: (source: MediaSource, playSession: String?)?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var intro: ClosedRange<Double>?
    private var lastReport = Date.distantPast
    private var loading: Task<Void, Never>?
    private var inPictureInPicture = false
    #if !os(tvOS)
    private let skipButton = UIButton(configuration: .glass())
    /// iOS n'a pas de menus personnalisés dans le lecteur : un bouton par-dessus, qui
    /// apparaît au toucher comme les contrôles natifs.
    private let audioButton = UIButton(configuration: .glass())
    private var hideAudio: Task<Void, Never>?
    #endif

    static func play(_ item: Item, with jellyfin: Jellyfin, fromStart: Bool = false, audio: Int? = nil, subtitle: Int? = nil) {
        // Un double appui, ou un lien reçu pendant la lecture, n'ouvre pas un second lecteur.
        guard let top = UIApplication.topViewController, !(top is PlayerController) else { return }
        let controller = PlayerController(jellyfin: jellyfin, item: item, audio: audio, subtitle: subtitle)
        top.present(controller, animated: true)
        controller.start(item, at: fromStart ? 0 : item.resumeSeconds)
    }

    private init(jellyfin: Jellyfin, item: Item, audio: Int?, subtitle: Int?) {
        self.jellyfin = jellyfin
        self.item = item
        self.audio = audio
        self.subtitle = subtitle
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        let player = AVPlayer()
        player.appliesMediaSelectionCriteriaAutomatically = false
        self.player = player
        delegate = self
        #if !os(tvOS)
        allowsPictureInPicturePlayback = true
        canStartPictureInPictureAutomaticallyFromInline = true
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if !os(tvOS)
    override func viewDidLoad() {
        super.viewDidLoad()
        skipButton.configuration?.title = "Passer l'intro"
        skipButton.isHidden = true
        skipButton.addAction(UIAction { [weak self] _ in self?.skipIntro() }, for: .primaryActionTriggered)
        skipButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(skipButton)
        audioButton.configuration?.image = UIImage(systemName: "waveform")
        audioButton.showsMenuAsPrimaryAction = true
        audioButton.alpha = 0
        audioButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(audioButton)
        NSLayoutConstraint.activate([
            skipButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            skipButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -90),
            audioButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            audioButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 64),
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(showAudioButton))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    @objc private func showAudioButton() {
        guard audioButton.menu != nil else { return }
        UIView.animate(withDuration: 0.2) { self.audioButton.alpha = 1 }
        hideAudio?.cancel()
        hideAudio = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            UIView.animate(withDuration: 0.3) { self.audioButton.alpha = 0 }
        }
    }
    #endif

    func start(_ item: Item, at seconds: Double) {
        loading?.cancel()
        loading = Task { await load(item, at: seconds) }
    }

    // MARK: Chargement

    private func load(_ next: Item, at seconds: Double) async {
        await stop()
        item = next
        do {
            let source: MediaSource, playSession: String?, texts: [MediaStream], playerItem: AVPlayerItem
            if let (saved, file) = download(item.id) {
                // Hors ligne : le fichier enregistré, avec les pistes connues au téléchargement.
                source = saved.mediaSources?.first ?? MediaSource(id: saved.id, mediaStreams: saved.mediaStreams, transcodingUrl: nil,
                                                                  defaultAudioStreamIndex: nil, defaultSubtitleStreamIndex: nil)
                playSession = nil
                texts = saved.textSubtitles
                playerItem = AVPlayerItem(asset: AVURLAsset(url: file))
            } else {
                let info = try await jellyfin.playbackInfo(item, audio: audio, subtitle: subtitle)
                guard let first = info.mediaSources.first, let path = first.transcodingUrl else {
                    throw Jellyfin.Failure.status(415)
                }
                source = first
                playSession = info.playSessionId
                texts = (source.mediaStreams ?? []).filter { $0.type == "Subtitle" && $0.isTextSubtitleStream == true }
                guard let url = Self.streamURL(path, texts: texts, jellyfin: jellyfin) else { throw URLError(.badURL) }
                playerItem = AVPlayerItem(asset: SubtitleFix.asset(url))
            }
            playerItem.externalMetadata = metadata()
            player?.replaceCurrentItem(with: playerItem)
            // ponytail: un sondage ; l'AsyncPublisher KVO de Combine ne rendait jamais la main ici.
            while playerItem.status == .unknown { try await Task.sleep(for: .milliseconds(100)) }
            if let error = playerItem.error { throw error }
            if seconds > 0 { await player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) }
            await selectSubtitle(subtitle ?? source.defaultSubtitleStreamIndex ?? -1, texts: texts, in: playerItem)
            guard !Task.isCancelled else { return }
            player?.play()
            session = (source, playSession)
            await report("", at: seconds)
            observe()
            audioMenu(playSession == nil ? nil : source)
            intro = await jellyfin.intro(item.id)
            await addArtwork(to: playerItem)
        } catch {
        }
    }

    /// L'URL HLS du serveur, avec le jeton (AVPlayer n'envoie pas d'en-têtes) et la demande de
    /// sous-titres en pistes HLS : Jellyfin les met alors *toutes* dans le manifeste, le menu
    /// natif les propose, et on choisit la bonne ensuite.
    static func streamURL(_ path: String, texts: [MediaStream], jellyfin: Jellyfin) -> URL? {
        guard var components = URLComponents(string: jellyfin.server.absoluteString + path) else { return nil }
        var query = components.queryItems ?? []
        if !query.contains(where: { ["api_key", "apikey"].contains($0.name.lowercased()) }) {
            query.append(URLQueryItem(name: "api_key", value: jellyfin.token))
        }
        // Avec `VideoBitrate`, Jellyfin refuse de copier une vidéo dont il ne connaît pas le
        // débit (MKV sans balise BPS, fréquent) et la réencode. Notre plafond (120 Mb/s) ne
        // limite rien : sans lui, le serveur remuxe ce qu'il peut.
        query.removeAll { $0.name == "VideoBitrate" }
        // Sans sous-titres choisis, le serveur répond `SubtitleMethod=Encode` sans index : on
        // force le HLS. Seul un sous-titre image demandé (incrusté) garde `Encode`.
        let index = query.first { $0.name == "SubtitleStreamIndex" }?.value
        let burning = index != nil && query.contains { $0.name == "SubtitleMethod" && $0.value == "Encode" }
        if let first = texts.first, !burning {
            query.removeAll { $0.name == "SubtitleStreamIndex" || $0.name == "SubtitleMethod" }
            query += [URLQueryItem(name: "SubtitleStreamIndex", value: index ?? "\(first.index)"),
                      URLQueryItem(name: "SubtitleMethod", value: "Hls")]
        }
        components.queryItems = query
        return components.url
    }

    private func download(_ id: String) -> (Item, URL)? {
        #if os(tvOS)
        nil
        #else
        guard let file = Downloads.shared.local(id), let saved = Downloads.shared.entry(id)?.item else { return nil }
        return (saved, file)
        #endif
    }

    /// Les pistes du manifeste suivent l'ordre des sous-titres texte de Jellyfin.
    private func selectSubtitle(_ index: Int, texts: [MediaStream], in playerItem: AVPlayerItem) async {
        guard let group = try? await playerItem.asset.loadMediaSelectionGroup(for: .legible) else { return }
        let position = texts.firstIndex { $0.index == index }
        playerItem.select(position.flatMap { group.options.indices.contains($0) ? group.options[$0] : nil }, in: group)
    }

    private func metadata() -> [AVMetadataItem] {
        func entry(_ identifier: AVMetadataIdentifier, _ value: String?) -> AVMetadataItem? {
            guard let value, !value.isEmpty else { return nil }
            let entry = AVMutableMetadataItem()
            entry.identifier = identifier
            entry.value = value as NSString
            entry.extendedLanguageTag = "und"
            return entry
        }
        let episode = item.type == "Episode"
        return [
            entry(.commonIdentifierTitle, episode ? item.seriesName : item.name),
            entry(.iTunesMetadataTrackSubTitle, episode ? [item.episodeLabel, item.name].compactMap(\.self).joined(separator: " — ") : nil),
            entry(.commonIdentifierDescription, item.overview),
        ].compactMap(\.self)
    }

    private func addArtwork(to playerItem: AVPlayerItem) async {
        guard let url = jellyfin.poster(item), let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        let artwork = AVMutableMetadataItem()
        artwork.identifier = .commonIdentifierArtwork
        artwork.value = data as NSData
        artwork.dataType = kCMMetadataBaseDataType_JPEG as String
        artwork.extendedLanguageTag = "und"
        playerItem.externalMetadata.append(artwork)
    }

    // MARK: Pendant la lecture

    private func observe() {
        guard let player else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
    }

    private func tick(_ seconds: Double) {
        let inIntro = intro?.contains(seconds) == true
        #if os(tvOS)
        if inIntro == contextualActions.isEmpty {
            contextualActions = inIntro ? [UIAction(title: "Passer l'intro") { [weak self] _ in self?.skipIntro() }] : []
        }
        #else
        skipButton.isHidden = !inIntro
        #endif
        if Date().timeIntervalSince(lastReport) > 10 {
            lastReport = Date()
            Task { await report("/Progress", at: seconds) }
        }
    }

    private func skipIntro() {
        guard let end = intro?.upperBound else { return }
        player?.seek(to: CMTime(seconds: end, preferredTimescale: 600))
    }

    /// Fin d'un épisode : le suivant démarre dans le même lecteur.
    private func finished() {
        guard item.type == "Episode", let series = item.seriesId else { return dismiss(animated: true) }
        let current = item.id
        Task {
            let next = try? await jellyfin.episodes(series, startItem: current, limit: 2).dropFirst().first
            guard let next else { return dismiss(animated: true) }
            audio = nil
            subtitle = nil
            start(next, at: 0)
        }
    }

    /// Le HLS de Jellyfin ne porte qu'une piste audio : changer de langue relance le flux au même
    /// point. Hors ligne (`nil`), seule la piste téléchargée existe.
    private func audioMenu(_ source: MediaSource?) {
        let tracks = (source?.mediaStreams ?? []).filter { $0.type == "Audio" }
        let current = audio ?? source?.defaultAudioStreamIndex
        let menu = tracks.count < 2 ? nil : UIMenu(title: "Langue audio", image: UIImage(systemName: "waveform"), children: tracks.map { track in
            UIAction(title: track.displayTitle ?? "Piste \(track.index)", state: track.index == current ? .on : .off) { [weak self] _ in
                guard let self, track.index != current else { return }
                audio = track.index
                start(item, at: player?.currentTime().seconds ?? 0)
            }
        })
        #if os(tvOS)
        transportBarCustomMenuItems = menu.map { [$0] } ?? []
        #else
        audioButton.menu = menu
        if menu == nil { audioButton.alpha = 0 }
        #endif
    }

    // MARK: Fin

    private func report(_ event: String, at seconds: Double) async {
        guard let session else { return }
        await jellyfin.report(event, [
            "ItemId": item.id,
            "MediaSourceId": session.source.id,
            "PlaySessionId": session.playSession ?? "",
            "PositionTicks": (seconds.isFinite ? seconds : 0).ticks,
            "IsPaused": player?.timeControlStatus == .paused,
            "CanSeek": true,
            "PlayMethod": "Transcode",
            "AudioStreamIndex": audio ?? session.source.defaultAudioStreamIndex ?? -1,
        ])
    }

    private func stop() async {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        timeObserver = nil
        endObserver = nil
        intro = nil
        guard session != nil else { return }
        await report("/Stopped", at: player?.currentTime().seconds ?? 0)
        session = nil
        NotificationCenter.default.post(name: .playbackEnded, object: nil)
    }

    private func close() {
        loading?.cancel()
        player?.pause()
        Task {
            await stop()
            player?.replaceCurrentItem(with: nil)
        }
    }

    private func fail(_ error: Error) {
        let alert = UIAlertController(title: "Lecture impossible", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.dismiss(animated: true) })
        present(alert, animated: true)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed, !inPictureInPicture { close() }
    }

    // MARK: Picture in Picture

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        inPictureInPicture = true
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        inPictureInPicture = false
        if presentingViewController == nil { close() }
    }

    func playerViewController(_ playerViewController: AVPlayerViewController,
                              restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        guard presentingViewController == nil, let top = UIApplication.topViewController else { return completionHandler(true) }
        top.present(self, animated: true) { completionHandler(true) }
    }
}

#if !os(tvOS)
extension PlayerController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
#endif

extension UIApplication {
    static var topViewController: UIViewController? {
        let scenes = shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
