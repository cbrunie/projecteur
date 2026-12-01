import AVKit
import MediaPlayer
import SwiftUI

extension Notification.Name {
    /// Une lecture s'arrête : les rayons « Reprendre » et les fiches se rechargent.
    static let playbackEnded = Notification.Name("playbackEnded")
}

#if os(tvOS)
/// Sur Apple TV, le lecteur natif : il est fait pour la télécommande.
typealias PlayerBase = AVPlayerViewController
#else
/// Sur iPhone, iPad et Mac, nos propres commandes (`PlayerControls`) sur une couche vidéo.
typealias PlayerBase = UIViewController
#endif

/// Le lecteur, sur le HLS de Jellyfin : il rend compte de la lecture au serveur, propose de
/// passer l'intro et enchaîne l'épisode suivant. Sous-titres texte en pistes WebVTT, PiP, AirPlay.
final class PlayerController: PlayerBase {
    private let jellyfin: Jellyfin
    private var item: Item
    private var audio: Int?
    /// Le choix de la fiche : nil = défaut du serveur, -1 = aucun.
    private var subtitle: Int?
    /// Le débit maximal choisi (bit/s) ; nil = la meilleure qualité, copiée si possible.
    private var quality: Int?
    private var session: (source: MediaSource, playSession: String?)?
    /// Les sous-titres texte du flux, dans l'ordre de ses pistes.
    private var texts: [MediaStream] = []
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var intro: ClosedRange<Double>?
    /// Le générique de fin : « Épisode suivant » s'y propose (sans segment, les 30 dernières secondes).
    private var outro: ClosedRange<Double>?
    private var lastReport = Date.distantPast
    private var loading: Task<Void, Never>?
    private var inPictureInPicture = false
    #if !os(tvOS)
    private(set) var player: AVPlayer?
    private let playerView = PlayerLayerView()
    private var pictureInPicture: AVPictureInPictureController?
    /// Le curseur de volume du système, caché : notre barre le pilote, et sa présence retire la bulle de volume d'iOS.
    private let systemVolume = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 10, height: 10))
    let model = PlayerModel()
    /// Fermé depuis la mini-barre : le PiP s'arrête sans rouvrir le lecteur.
    private var closingFromMiniPlayer = false
    #endif

    static func play(_ item: Item, with jellyfin: Jellyfin, fromStart: Bool = false, audio: Int? = nil, subtitle: Int? = nil) {
        // Un double appui, ou un lien reçu pendant la lecture, n'ouvre pas un second lecteur.
        guard let top = UIApplication.topViewController, !(top is PlayerController) else { return }
        #if !os(tvOS)
        // Une vidéo en PiP laisse la place à la nouvelle.
        NowPlaying.shared.controller?.closeFromMiniPlayer()
        #endif
        func present(at seconds: Double) {
            let controller = PlayerController(jellyfin: jellyfin, item: item, audio: audio, subtitle: subtitle)
            top.present(controller, animated: true)
            controller.start(item, at: seconds)
        }
        let others = Session.shared.companionClients
        guard !fromStart, !others.isEmpty else { return present(at: fromStart ? 0 : item.resumeSeconds) }
        // Ensemble : chacun peut en être ailleurs. Les mêmes positions (à la minute près) ne demandent rien.
        Task {
            var spots = [(name: Session.shared.userName, seconds: item.resumeSeconds)]
            for (account, other) in others {
                // Une position au-delà de la fin ne se reprend pas : comme si elle n'avait pas commencé.
                let seconds = (try? await other.item(item.id))?.resumeSeconds ?? 0
                spots.append((account.userName, item.runtime > 0 && seconds >= item.runtime - 10 ? 0 : seconds))
            }
            let distinct = Dictionary(grouping: spots) { Int($0.seconds / 60) }
            guard distinct.count > 1 else { return present(at: item.resumeSeconds) }
            let alert = UIAlertController(title: "Reprendre où ?", message: item.title, preferredStyle: .alert)
            for (_, group) in distinct.sorted(by: { $0.key > $1.key }) where group[0].seconds >= 60 {
                let seconds = group[0].seconds
                let time = Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
                alert.addAction(UIAlertAction(title: "Reprendre à \(time) (\(group.map(\.name).joined(separator: ", ")))", style: .default) { _ in
                    present(at: seconds)
                })
            }
            let fresh = spots.filter { $0.seconds < 60 }.map(\.name)
            let start = fresh.isEmpty ? "Depuis le début" : "Depuis le début (\(fresh.joined(separator: ", ")))"
            alert.addAction(UIAlertAction(title: start, style: .default) { _ in present(at: 0) })
            alert.addAction(UIAlertAction(title: "Annuler", style: .cancel))
            top.present(alert, animated: true)
        }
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
        #if os(tvOS)
        delegate = self
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    #if !os(tvOS)
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // Le verre des commandes en sombre, comme le lecteur natif, quel que soit le réglage du système.
        overrideUserInterfaceStyle = .dark
        playerView.playerLayer.player = player
        playerView.frame = view.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerView)
        systemVolume.alpha = 0.01
        view.addSubview(systemVolume)

        if AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: playerView.playerLayer)
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
            pip?.delegate = self
            pictureInPicture = pip
        }

        // Pincer pour remplir l'écran (l'image est rognée), écarter pour revenir au format d'origine.
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))

        model.controller = self
        model.canPictureInPicture = pictureInPicture != nil
        let controls = UIHostingController(rootView: PlayerControls(model: model))
        controls.view.backgroundColor = .clear
        addChild(controls)
        controls.view.frame = view.bounds
        controls.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controls.view)
        controls.didMove(toParent: self)
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        guard pinch.state == .ended else { return }
        playerView.playerLayer.videoGravity = pinch.scale > 1 ? .resizeAspectFill : .resizeAspect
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
        #if !os(tvOS)
        model.show(next)
        NowPlaying.shared.show(next, poster: jellyfin.poster(next), controller: self)
        #endif
        do {
            let source: MediaSource, playSession: String?, playerItem: AVPlayerItem
            if let (saved, file) = download(item.id) {
                // Hors ligne : le fichier enregistré, avec les pistes connues au téléchargement.
                source = saved.mediaSources?.first ?? MediaSource(id: saved.id, mediaStreams: saved.mediaStreams, transcodingUrl: nil,
                                                                  defaultAudioStreamIndex: nil, defaultSubtitleStreamIndex: nil)
                playSession = nil
                texts = saved.textSubtitles
                playerItem = AVPlayerItem(asset: AVURLAsset(url: file))
            } else if Demo.isDemo(jellyfin.server) {
                // Mode démo : l'extrait en MP4 (sous-titres compris), servi par Git LFS.
                source = item.mediaSources?.first ?? MediaSource(id: item.id, mediaStreams: item.streams, transcodingUrl: nil,
                                                                 defaultAudioStreamIndex: nil, defaultSubtitleStreamIndex: nil)
                playSession = nil
                texts = item.textSubtitles
                playerItem = AVPlayerItem(asset: AVURLAsset(url: Demo.video(item.id),
                                                            options: [AVURLAssetOverrideMIMETypeKey: "video/mp4"]))
            } else {
                let info = try await jellyfin.playbackInfo(item, audio: audio, subtitle: subtitle, maxBitrate: quality)
                guard let first = info.mediaSources.first, let path = first.transcodingUrl else {
                    throw Jellyfin.Failure.status(415)
                }
                source = first
                playSession = info.playSessionId
                texts = (source.mediaStreams ?? []).filter { $0.type == "Subtitle" && $0.isTextSubtitleStream == true }
                guard let url = Self.streamURL(path, texts: texts, jellyfin: jellyfin, keepsBitrate: quality != nil) else {
                    throw URLError(.badURL)
                }
                playerItem = AVPlayerItem(asset: SubtitleFix.asset(url))
            }
            playerItem.externalMetadata = metadata()
            player?.replaceCurrentItem(with: playerItem)
            // ponytail: un sondage ; l'AsyncPublisher KVO de Combine ne rendait jamais la main ici.
            while playerItem.status == .unknown { try await Task.sleep(for: .milliseconds(100)) }
            if let error = playerItem.error { throw error }
            // Une reprise au-delà de la fin (une position venue d'un autre compte, d'une autre version)
            // finissait la lecture aussitôt : le lecteur se fermait sans rien jouer. On repart du début.
            let runtime = item.runtime
            let start = runtime > 0 && seconds >= runtime - 10 ? 0 : seconds
            if start > 0 { await player?.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
            let shownSubtitle = subtitle ?? source.defaultSubtitleStreamIndex ?? -1
            await selectSubtitle(shownSubtitle, in: playerItem)
            guard !Task.isCancelled else { return }
            player?.play()
            session = (source, playSession)
            await report("", at: seconds)
            observe()
            menus(playSession == nil ? nil : source, subtitle: shownSubtitle)
            (intro, outro) = await jellyfin.segments(item.id)
            #if !os(tvOS)
            trickplay = await jellyfin.trickplay(item.id)
            tiles = [:]
            #if DEBUG
            // `-debugScrub 900` : la souris survole la barre à 15 min, pour voir l'aperçu.
            let target = UserDefaults.standard.double(forKey: "debugScrub")
            if target > 0 { model.controlsVisible = true; model.hovering = target; preview(at: target) }
            #endif
            #endif
            await addArtwork(to: playerItem)
        } catch {
        }
    }

    /// L'URL HLS du serveur, avec le jeton (AVPlayer n'envoie pas d'en-têtes) et la demande de
    /// sous-titres en pistes HLS : Jellyfin les met alors *toutes* dans le manifeste, le menu
    /// les propose, et on choisit la bonne ensuite.
    static func streamURL(_ path: String, texts: [MediaStream], jellyfin: Jellyfin, keepsBitrate: Bool = false) -> URL? {
        guard var components = URLComponents(string: jellyfin.server.absoluteString + path) else { return nil }
        var query = components.queryItems ?? []
        if !query.contains(where: { ["api_key", "apikey"].contains($0.name.lowercased()) }) {
            query.append(URLQueryItem(name: "api_key", value: jellyfin.token))
        }
        // Avec `VideoBitrate`, Jellyfin refuse de copier une vidéo dont il ne connaît pas le
        // débit (MKV sans balise BPS, fréquent) et la réencode. Notre plafond (120 Mb/s) ne
        // limite rien : sans lui, le serveur remuxe ce qu'il peut. Une qualité choisie, elle, le garde.
        if !keepsBitrate { query.removeAll { $0.name == "VideoBitrate" } }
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
    private func selectSubtitle(_ index: Int, in playerItem: AVPlayerItem) async {
        guard let group = try? await playerItem.asset.loadMediaSelectionGroup(for: .legible) else { return }
        let position = texts.firstIndex { $0.index == index }
        // Un MP4 (démo, téléchargement) ajoute une variante « Forced » par langue : on les écarte.
        let options = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options, withoutMediaCharacteristics: [.containsOnlyForcedSubtitles])
        playerItem.select(position.flatMap { options.indices.contains($0) ? options[$0] : nil }, in: group)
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
        // Une demi-seconde : le compteur et la barre de nos commandes avancent sans à-coups.
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
    }

    /// Pendant le générique d'un épisode qui a une suite : « Épisode suivant ».
    private func inCredits(_ seconds: Double) -> Bool {
        guard item.type == "Episode", item.seriesId != nil, item.runtime > 0 else { return false }
        if let outro { return outro.contains(seconds) || seconds >= outro.upperBound }
        return seconds >= item.runtime - 30
    }

    private func tick(_ seconds: Double) {
        let inIntro = intro?.contains(seconds) == true
        let inCredits = inCredits(seconds)
        #if os(tvOS)
        // Le bouton en bas à droite du lecteur de l'Apple TV, comme l'app TV.
        let wanted = inIntro ? "intro" : inCredits ? "next" : nil
        if wanted != shownAction {
            shownAction = wanted
            switch wanted {
            case "intro": skipButton.show("Passer l'intro", in: self) { [weak self] in self?.skipIntro() }
            case "next": skipButton.show("Épisode suivant", in: self) { [weak self] in self?.finished() }
            default: skipButton.hide()
            }
            setNeedsFocusUpdate()
        }
        #else
        let duration = player?.currentItem?.duration.seconds ?? 0
        model.update(elapsed: seconds, duration: duration.isFinite && duration > 0 ? duration : item.runtime,
                     status: player?.timeControlStatus ?? .paused, inIntro: inIntro, inCredits: inCredits)
        NowPlaying.shared.isPlaying = player?.timeControlStatus != .paused
        #endif
        if Date().timeIntervalSince(lastReport) > 10 {
            lastReport = Date()
            Task { await report("/Progress", at: seconds) }
        }
    }

    #if !os(tvOS)
    private var trickplay: Trickplay?
    /// Les planches déjà chargées, par numéro ; une planche couvre 100 vignettes (16 min à 10 s).
    private var tiles: [Int: UIImage] = [:]
    private var loadingTiles: Set<Int> = []

    /// La vignette de `seconds`, découpée dans sa planche ; la planche se charge au premier besoin.
    func preview(at seconds: Double) {
        guard let info = trickplay, info.interval > 0 else { return }
        let perTile = info.tileWidth * info.tileHeight
        let index = min(Int(seconds * 1000) / info.interval, info.thumbnailCount - 1)
        let tile = index / perTile
        if let sheet = tiles[tile] {
            let cell = index % perTile
            let scale = sheet.size.width / CGFloat(info.tileWidth * info.width)
            let rect = CGRect(x: CGFloat(cell % info.tileWidth * info.width) * scale,
                              y: CGFloat(cell / info.tileWidth * info.height) * scale,
                              width: CGFloat(info.width) * scale, height: CGFloat(info.height) * scale)
            model.preview = sheet.cgImage?.cropping(to: rect.integral).map { UIImage(cgImage: $0) }
            return
        }
        guard !loadingTiles.contains(tile) else { return }
        loadingTiles.insert(tile)
        let id = item.id
        Task {
            let sheet = await jellyfin.trickplayTile(id, width: info.width, index: tile)
            loadingTiles.remove(tile)
            guard let sheet, id == item.id else { return }
            tiles[tile] = sheet
            if let position = model.scrubbing ?? model.hovering { preview(at: position) }
        }
    }
    #endif

    func skipIntro() {
        guard let end = intro?.upperBound else { return }
        player?.seek(to: CMTime(seconds: end, preferredTimescale: 600))
    }

    #if os(tvOS)
    private var shownAction: String?
    /// « Passer l'intro », « Épisode suivant » : notre bouton blanc, pas celui du système.
    private let skipButton = SkipButton()

    /// Le bouton prend le focus dès qu'il paraît : un appui suffit, comme Netflix.
    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        skipButton.superview != nil ? [skipButton] : super.preferredFocusEnvironments
    }
    #endif

    /// Fin d'un épisode (ou « Épisode suivant ») : le suivant démarre dans le même lecteur.
    func finished() {
        guard item.type == "Episode", let series = item.seriesId else { return end() }
        let current = item.id
        Task {
            let next = try? await jellyfin.episodes(series, startItem: current, limit: 2).dropFirst().first
            guard let next else { return end() }
            audio = nil
            subtitle = nil
            start(next, at: 0)
        }
    }

    /// Le dernier épisode ou le film fini : on referme, PiP compris.
    private func end() {
        #if !os(tvOS)
        if inPictureInPicture { return closeFromMiniPlayer() }
        #endif
        dismiss(animated: true)
    }

    /// Les menus de pistes. Le HLS de Jellyfin ne porte qu'une piste audio : changer de langue
    /// relance le flux au même point. Hors ligne (`nil`), seules les pistes téléchargées existent.
    private func menus(_ source: MediaSource?, subtitle shown: Int) {
        let tracks = (source?.mediaStreams ?? []).filter { $0.type == "Audio" }
        let current = audio ?? source?.defaultAudioStreamIndex
        #if os(tvOS)
        let menu = tracks.count < 2 ? nil : UIMenu(title: "Langue audio", image: UIImage(systemName: "waveform"), children: tracks.map { track in
            UIAction(title: track.displayTitle ?? "Piste \(track.index)", state: track.index == current ? .on : .off) { [weak self] _ in
                self?.chooseAudio(track.index)
            }
        })
        transportBarCustomMenuItems = menu.map { [$0] } ?? []
        #else
        model.streams(audio: tracks, audioIndex: current,
                      subtitles: source == nil ? texts : (source?.mediaStreams ?? []).filter { $0.type == "Subtitle" },
                      subtitleIndex: shown, online: source != nil, quality: quality)
        #endif
    }

    func chooseAudio(_ index: Int) {
        guard index != (audio ?? session?.source.defaultAudioStreamIndex) else { return }
        audio = index
        start(item, at: player?.currentTime().seconds ?? 0)
    }

    /// Un sous-titre texte change sur place ; un sous-titre image est incrusté par le serveur, et
    /// en sortir ou y entrer relance le flux.
    func chooseSubtitle(_ index: Int) {
        let streams = session?.source.mediaStreams ?? []
        func burned(_ index: Int?) -> Bool {
            streams.first { $0.index == index }.map { $0.type == "Subtitle" && $0.isTextSubtitleStream != true } ?? false
        }
        let wasBurned = burned(subtitle ?? session?.source.defaultSubtitleStreamIndex)
        subtitle = index
        if wasBurned || burned(index) {
            start(item, at: player?.currentTime().seconds ?? 0)
        } else if let playerItem = player?.currentItem {
            Task { await selectSubtitle(index, in: playerItem) }
        }
        #if !os(tvOS)
        model.subtitleIndex = index
        #endif
    }

    func chooseQuality(_ bitrate: Int?) {
        guard bitrate != quality else { return }
        quality = bitrate
        start(item, at: player?.currentTime().seconds ?? 0)
    }

    // MARK: Fin

    private func report(_ event: String, at seconds: Double) async {
        guard let session else { return }
        // Ceux qui regardent ensemble : leur position, et « vu » passé 90 % à l'arrêt.
        let ticks = (seconds.isFinite ? seconds : 0).ticks
        let finished = event == "/Stopped" && item.runtime > 0 && seconds / item.runtime > 0.9
        for (_, other) in Session.shared.companionClients {
            if finished { try? await other.setPlayed(item.id, true) } else { await other.savePosition(item.id, ticks: ticks) }
        }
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
        outro = nil
        guard session != nil else { return }
        await report("/Stopped", at: player?.currentTime().seconds ?? 0)
        session = nil
        NotificationCenter.default.post(name: .playbackEnded, object: nil)
    }

    private func close() {
        loading?.cancel()
        player?.pause()
        #if !os(tvOS)
        NowPlaying.shared.clear(self)
        #endif
        Task {
            await stop()
            player?.replaceCurrentItem(with: nil)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed, !inPictureInPicture { close() }
    }
}

#if os(tvOS)
// MARK: Bouton « Passer l'intro » (Apple TV)

/// Un rectangle arrondi blanc, le texte noir, en bas à droite au-dessus de la barre de lecture.
/// Il grandit un peu au focus ; sans focus, il pâlit.
final class SkipButton: UIButton {
    private var run: () -> Void = {}

    init() {
        super.init(frame: .zero)
        // Un rectangle aux coins à peine arrondis : le style par défaut de tvOS en ferait une pilule.
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .fixed
        configuration.background.cornerRadius = 14
        configuration.baseBackgroundColor = Self.resting
        configuration.baseForegroundColor = Self.ink
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 40, bottom: 0, trailing: 40)
        self.configuration = configuration
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)
        translatesAutoresizingMaskIntoConstraints = false
        addAction(UIAction { [weak self] _ in self?.run() }, for: .primaryActionTriggered)
    }

    /// Sans focus, un blanc légèrement grisé ; au focus, blanc pur. Le texte presque noir.
    private static let resting = UIColor(white: 0.9, alpha: 0.92)
    private static let ink = UIColor(red: 0.11, green: 0.12, blue: 0.16, alpha: 1)

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ title: String, in controller: UIViewController, run: @escaping () -> Void) {
        self.run = run
        configuration?.attributedTitle = AttributedString(title, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: Self.ink,
        ]))
        guard superview == nil else { return }
        controller.view.addSubview(self)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 80),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 290),
            // Au-dessus de la rangée d'icônes (audio, sous-titres) et de la barre du lecteur.
            trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -150),
            bottomAnchor.constraint(equalTo: controller.view.bottomAnchor, constant: -300),
        ])
        alpha = 0
        UIView.animate(withDuration: 0.25) { self.alpha = 1 }
    }

    func hide() {
        guard superview != nil else { return }
        UIView.animate(withDuration: 0.2) { self.alpha = 0 } completion: { _ in self.removeFromSuperview() }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        coordinator.addCoordinatedAnimations {
            self.transform = self.isFocused ? CGAffineTransform(scaleX: 1.06, y: 1.06) : .identity
            self.configuration?.baseBackgroundColor = self.isFocused ? .white : Self.resting
        }
    }
}

// MARK: Picture in Picture (Apple TV)

extension PlayerController: AVPlayerViewControllerDelegate {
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
#else
// MARK: Commandes (iPhone, iPad, Mac)

extension PlayerController {
    func togglePlay() {
        guard let player else { return }
        player.timeControlStatus == .paused ? player.play() : player.pause()
        model.isPlaying = player.timeControlStatus != .paused
        NowPlaying.shared.isPlaying = model.isPlaying
    }

    func skip(_ seconds: Double) {
        guard let player else { return }
        seek(to: player.currentTime().seconds + seconds)
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, model.duration > 0 ? model.duration - 1 : seconds))
        model.elapsed = target
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setRate(_ rate: Float) {
        guard let player else { return }
        player.defaultRate = rate
        if player.timeControlStatus != .paused { player.rate = rate }
        model.rate = rate
    }

    func setVolume(_ volume: Float) {
        if player?.isMuted == true { toggleMute() }
        #if targetEnvironment(macCatalyst)
        if SystemVolume.setMac(volume) { return }
        #endif
        systemVolume.subviews.compactMap { $0 as? UISlider }.first?.value = volume
    }

    func toggleMute() {
        guard let player else { return }
        player.isMuted.toggle()
        model.isMuted = player.isMuted
    }

    func togglePictureInPicture() {
        guard let pictureInPicture else { return }
        pictureInPicture.isPictureInPictureActive ? pictureInPicture.stopPictureInPicture() : pictureInPicture.startPictureInPicture()
    }

    func closePlayer() { dismiss(animated: true) }

    /// La mini-barre : le lecteur revient en plein écran, le PiP s'arrête.
    func restoreFromMiniPlayer() { pictureInPicture?.stopPictureInPicture() }

    /// La mini-barre : on arrête tout, sans rouvrir le lecteur.
    func closeFromMiniPlayer() {
        guard inPictureInPicture else { return }
        closingFromMiniPlayer = true
        pictureInPicture?.stopPictureInPicture()
    }
}

// MARK: Picture in Picture (iPhone, iPad, Mac)

extension PlayerController: AVPictureInPictureControllerDelegate {
    /// Le PiP part : le lecteur plein écran s'efface, on retrouve l'app et la mini-barre.
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        inPictureInPicture = true
        NowPlaying.shared.minimized = true
        if presentingViewController != nil { dismiss(animated: true) }
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        inPictureInPicture = false
        NowPlaying.shared.minimized = false
        if presentingViewController == nil || closingFromMiniPlayer { close() }
        closingFromMiniPlayer = false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        guard !closingFromMiniPlayer, presentingViewController == nil, let top = UIApplication.topViewController else {
            return completionHandler(true)
        }
        // Le lecteur revient : il ne faut pas le fermer à l'arrêt du PiP.
        inPictureInPicture = false
        top.present(self, animated: true) { completionHandler(true) }
    }
}

/// Une vue dont la couche est celle du lecteur : la vidéo suit la taille de l'écran, et le PiP s'y accroche.
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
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
