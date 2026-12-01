#if !os(tvOS)
import AVKit
import MediaPlayer
import SwiftUI

/// Ce que montrent nos commandes, tenu à jour par `PlayerController`.
@Observable
final class PlayerModel {
    @ObservationIgnored weak var controller: PlayerController?
    var title = ""
    var subtitle: String?
    var elapsed: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var isBuffering = true
    var isMuted = false
    /// Le volume de l'appareil (0 à 1) ; `adjustingVolume` pendant qu'on le glisse, pour ne pas être contredit.
    var volume: Float = SystemVolume.current
    var adjustingVolume = false
    var rate: Float = 1
    var showsSkipIntro = false
    var showsNextEpisode = false
    var canPictureInPicture = false
    var controlsVisible = true
    /// Pendant qu'on glisse sur la barre : la position visée, pas encore envoyée au lecteur.
    var scrubbing: Double?
    /// Sous la souris, sans clic (Mac, iPad avec un pointeur) : l'aperçu de cet endroit.
    var hovering: Double?
    /// La vignette de la position visée, au-dessus de la barre (planches trickplay de Jellyfin).
    var preview: UIImage?
    var audioTracks: [MediaStream] = []
    var audioIndex: Int?
    var subtitleTracks: [MediaStream] = []
    var subtitleIndex = -1
    /// En ligne seulement : hors ligne, le fichier téléchargé n'a qu'une qualité et une piste.
    var online = false
    var quality: Int?
    @ObservationIgnored private var hiding: Task<Void, Never>?

    /// Les qualités proposées : le débit maximal demandé à Jellyfin, nil = l'original.
    static let qualities: [(label: String, bitrate: Int?)] = [
        ("Originale", nil), ("1080p · 20 Mb/s", 20_000_000), ("1080p · 10 Mb/s", 10_000_000),
        ("720p · 4 Mb/s", 4_000_000), ("480p · 1,5 Mb/s", 1_500_000),
    ]
    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    func show(_ item: Item) {
        let episode = item.type == "Episode"
        title = item.title
        subtitle = episode ? [item.seriesName, item.episodeLabel].compactMap(\.self).joined(separator: " · ") : nil
        elapsed = item.resumeSeconds
        duration = item.runtime
        isBuffering = true
    }

    func update(elapsed: Double, duration: Double, status: AVPlayer.TimeControlStatus, inIntro: Bool, inCredits: Bool) {
        if scrubbing == nil { self.elapsed = elapsed }
        // Les boutons latéraux changent aussi le volume : la barre les suit.
        if !adjustingVolume { volume = SystemVolume.current }
        self.duration = duration
        isPlaying = status != .paused
        isBuffering = status == .waitingToPlayAtSpecifiedRate
        showsSkipIntro = inIntro
        showsNextEpisode = inCredits && !inIntro
    }

    func streams(audio: [MediaStream], audioIndex: Int?, subtitles: [MediaStream], subtitleIndex: Int, online: Bool, quality: Int?) {
        audioTracks = audio
        self.audioIndex = audioIndex
        subtitleTracks = subtitles
        self.subtitleIndex = subtitleIndex
        self.online = online
        self.quality = quality
        scheduleHide()
    }

    /// Les commandes se retirent après 4 s de lecture sans toucher l'écran.
    func scheduleHide() {
        #if DEBUG
        // `-debugAwake YES` : les commandes ne se masquent jamais, pour les captures.
        if UserDefaults.standard.bool(forKey: "debugAwake") { return }
        #endif
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, isPlaying, scrubbing == nil, hovering == nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { controlsVisible = false }
        }
    }

    func toggleControls() {
        withAnimation(.easeOut(duration: 0.2)) { controlsVisible.toggle() }
        if controlsVisible { scheduleHide() }
    }

    /// L'heure de fin, à la vitesse choisie.
    var endTime: Date { .now + max(0, duration - elapsed) / Double(max(rate, 0.1)) }
}

/// Les commandes du lecteur : en haut fermer, PiP, AirPlay et le son ; au centre −10 s, lecture,
/// +30 s ; en bas le titre, les pistes et la qualité, la barre et l'heure de fin.
struct PlayerControls: View {
    @Bindable var model: PlayerModel
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// La souris est sur la bulle du son : la barre de volume en sort.
    @State private var volumeOpen = false

    /// Un iPhone en portrait : peu de largeur pour les menus.
    private var portrait: Bool { horizontalSizeClass == .compact && verticalSizeClass == .regular }

    var body: some View {
        ZStack {
            // Comme le lecteur natif : l'image reste visible, seuls le haut et le bas s'assombrissent.
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.1), location: 0.3),
                                   .init(color: .black.opacity(0.1), location: 0.6), .init(color: .black.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(model.controlsVisible ? 1 : 0)
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture { model.toggleControls() }

            if model.controlsVisible {
                // Le verre des pastilles et des boutons rendu ensemble, comme les commandes du système.
                GlassEffectContainer { controls }.transition(.opacity)
            }

            if model.isBuffering, !model.controlsVisible {
                ProgressView().controlSize(.large).tint(.white)
            }

            if model.showsSkipIntro || model.showsNextEpisode {
                Button(model.showsSkipIntro ? "Passer l'intro" : "Épisode suivant", systemImage: "forward.end.fill") {
                    if model.showsSkipIntro { model.controller?.skipIntro() } else { model.controller?.finished() }
                }
                    // Le même que sur Apple TV : un rectangle arrondi blanc, le texte noir.
                    .labelStyle(.titleOnly)
                    .font(.headline)
                    .foregroundStyle(Color(red: 0.11, green: 0.12, blue: 0.16))
                    .padding(.horizontal, 26)
                    .frame(height: 48)
                    .background(Color(white: 0.95), in: .rect(cornerRadius: 9))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    // Juste au-dessus du titre et des menus quand les commandes sont là.
                    .padding(.bottom, model.controlsVisible ? (Self.mac ? 132 : 120) : 40)
                    .padding(.trailing, Self.mac ? 20 : 24)
            }
        }
        .foregroundStyle(.white)
        .tint(.white)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            // En haut, comme l'app TV d'Apple sur Mac : une pastille à gauche (fermer, PiP, AirPlay), le
            // volume à droite.
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    Button { model.controller?.closePlayer() } label: {
                        Image(systemName: "xmark").font(Self.icon).frame(width: Self.iconBox, height: Self.iconBox)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer")
                    if model.canPictureInPicture {
                        Button { model.controller?.togglePictureInPicture() } label: {
                            Image(systemName: "pip.enter").font(Self.icon).frame(width: Self.iconBox, height: Self.iconBox)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Image dans l'image")
                    }
                    AirPlayButton().font(Self.icon).frame(width: Self.iconBox, height: Self.iconBox)
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular.interactive(), in: .capsule)
                Spacer()
                // Le haut-parleur ; la barre de volume sort de sa bulle au survol (Mac), toujours là au doigt.
                let showsVolume = !Self.mac || volumeOpen || model.adjustingVolume || Self.debugAwake
                HStack(spacing: 6) {
                    Button { model.controller?.toggleMute() } label: {
                        Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.wave.3.fill")
                            .font(Self.icon)
                            .frame(width: Self.iconBox, height: Self.iconBox)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.isMuted ? "Remettre le son" : "Couper le son")
                    .padding(.horizontal, showsVolume ? 0 : 4)
                    .padding(.leading, showsVolume ? 4 : 0)
                    if showsVolume {
                        VolumeBar(model: model).frame(width: 120).padding(.trailing, 14)
                            // Elle glisse depuis le haut-parleur en apparaissant, sans sortir de la bulle.
                            .transition(.opacity.combined(with: .offset(x: -24)))
                    }
                }
                .clipShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
                .onHover { inside in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { volumeOpen = inside }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showsVolume)
            }

            Spacer()

            HStack(spacing: 40) {
                circle("gobackward.10", "Reculer de 10 secondes", size: 64) { model.controller?.skip(-10); model.scheduleHide() }
                Button { model.controller?.togglePlay(); model.scheduleHide() } label: {
                    Group {
                        if model.isBuffering {
                            ProgressView().controlSize(.large).tint(.white)
                        } else {
                            Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 42, weight: .semibold))
                        }
                    }
                    .frame(width: 96, height: 96)
                }
                // Le bouton de verre du système, comme l'app TV : reflet, survol et appui natifs. Sans teinte :
                // la teinte blanche des commandes en ferait un disque blanc.
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .tint(nil)
                .foregroundStyle(.white)
                .accessibilityLabel(model.isPlaying ? "Pause" : "Lecture")
                circle("goforward.30", "Avancer de 30 secondes", size: 64) { model.controller?.skip(30); model.scheduleHide() }
            }

            Spacer()

            // En bas, comme JellyTV : le titre et les menus sur une ligne, puis la barre entre l'écoulé et
            // la durée, et l'heure de fin dessous.
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let subtitle = model.subtitle {
                            Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                        Text(model.title).font(.system(size: 26, weight: .bold)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    menus
                }
                scrubber
            }
        }
        // Collées aux bords de la zone sûre, comme le natif : nos marges en plus les resserraient au centre.
        // Sur Mac, la fenêtre n'a pas de zone sûre : de vraies marges, sinon tout touche ses bords.
        .padding(.horizontal, Self.mac ? 20 : portrait ? 12 : 4)
        .padding(.top, 14)
        // En paysage le bas descend dans la zone sûre ; en portrait, les coins arrondis le rogneraient.
        .padding(.bottom, Self.mac ? 16 : portrait ? 4 : -6)
    }

    #if DEBUG
    /// `-debugAwake YES` : tout reste affiché, barre de volume comprise, pour les captures.
    private static let debugAwake = UserDefaults.standard.bool(forKey: "debugAwake")
    #else
    private static let debugAwake = false
    #endif

    /// Une seule taille d'icône dans les pastilles, en haut comme en bas, comme l'app TV d'Apple.
    static let icon = Font.system(size: 14, weight: .semibold)
    static let iconBox: CGFloat = 34

    #if targetEnvironment(macCatalyst)
    private static let mac = true
    #else
    private static let mac = false
    #endif

    /// Vitesse, plus la langue, les sous-titres et la qualité quand il y a le choix.
    private var menuCount: Int {
        1 + (model.audioTracks.count > 1 ? 1 : 0) + (model.subtitleTracks.isEmpty ? 0 : 1) + (model.online ? 1 : 0)
    }

    /// En paysage, un bouton par réglage dans une pastille. En portrait, la place manque : un seul
    /// bouton rond, avec un sous-menu par réglage.
    @ViewBuilder
    private var menus: some View {
        if portrait {
            Menu {
                Menu("Vitesse", systemImage: "gauge.with.dots.needle.67percent") { speedPicker }
                if model.audioTracks.count > 1 { Menu("Langue audio", systemImage: "waveform") { audioPicker } }
                if !model.subtitleTracks.isEmpty { Menu("Sous-titres", systemImage: "captions.bubble") { subtitlePicker } }
                if model.online { Menu("Qualité", systemImage: "slider.horizontal.3") { qualityPicker } }
            } label: {
                Image(systemName: "gearshape").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .menuIndicator(.hidden)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Réglages de lecture")
        } else {
            // Comme JellyTV : une pastille, quatre icônes espacées, sans le cadre que le Mac met aux menus.
            HStack(spacing: 2) {
                menu("gauge.with.dots.needle.67percent", "Vitesse") { speedPicker }
                if model.audioTracks.count > 1 { menu("waveform", "Piste audio") { audioPicker } }
                if !model.subtitleTracks.isEmpty { menu("captions.bubble", "Sous-titres") { subtitlePicker } }
                if model.online { menu("gearshape", "Qualité") { qualityPicker } }
            }
            .padding(.horizontal, 4)
            .glassEffect(.regular.interactive(), in: .capsule)
            .onTapGesture { model.scheduleHide() }
        }
    }

    private func menu<Content: View>(_ symbol: String, _ label: String, @ViewBuilder content: () -> Content) -> some View {
        Menu { content() } label: {
            Image(systemName: symbol).font(Self.icon).frame(width: Self.iconBox, height: Self.iconBox).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(label)
    }

    private var speedPicker: some View {
        Picker("Vitesse", selection: Binding(get: { model.rate }, set: { model.controller?.setRate($0) })) {
            ForEach(PlayerModel.rates, id: \.self) { Text($0.formatted() + " ×").tag($0) }
        }
    }

    private var audioPicker: some View {
        Picker("Piste audio", selection: Binding(get: { model.audioIndex ?? -1 }, set: { model.controller?.chooseAudio($0) })) {
            ForEach(model.audioTracks, id: \.index) { Text($0.displayTitle ?? "Piste \($0.index)").tag($0.index) }
        }
    }

    private var subtitlePicker: some View {
        Picker("Sous-titres", selection: Binding(get: { model.subtitleIndex }, set: { model.controller?.chooseSubtitle($0) })) {
            Text("Désactivés").tag(-1)
            ForEach(model.subtitleTracks, id: \.index) { Text($0.displayTitle ?? "Piste \($0.index)").tag($0.index) }
        }
    }

    private var qualityPicker: some View {
        Picker("Qualité", selection: Binding(get: { model.quality ?? 0 }, set: { model.controller?.chooseQuality($0 == 0 ? nil : $0) })) {
            ForEach(PlayerModel.qualities, id: \.label) { Text($0.label).tag($0.bitrate ?? 0) }
        }
    }

    /// La barre de l'Apple TV : sur toute la largeur, l'écoulé dessous à gauche, le restant à droite
    /// (et l'heure de fin, en plus discret).
    private var scrubber: some View {
        VStack(spacing: 6) {
            Scrubber(model: model)
            HStack {
                Text(time(model.scrubbing ?? model.elapsed))
                Spacer()
                Text("Se termine à \(model.endTime.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.trailing, 8)
                Text("-" + time(max(0, model.duration - (model.scrubbing ?? model.elapsed))))
            }
            .font(.callout.weight(.semibold)).monospacedDigit()
            .foregroundStyle(.white.opacity(0.85))
        }
    }

    private func circle(_ symbol: String, _ label: String, size: CGFloat = 44, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size > 44 ? 30 : 17, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .tint(nil)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }

    /// « 23:11 » ou « 1:02:45 ».
    private func time(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }
}

/// La barre de progression : on la touche ou on la glisse n'importe où, elle grossit pendant le geste.
struct Scrubber: View {
    @Bindable var model: PlayerModel
    @State private var dragging = false
    @State private var width: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let position = model.scrubbing ?? model.elapsed
            let progress = model.duration > 0 ? min(max(position / model.duration, 0), 1) : 0
            let active = dragging || model.hovering != nil
            let target = model.scrubbing ?? model.hovering
            // Comme la barre de l'Apple TV : fine au repos, plus épaisse sous la souris ; un trait blanc
            // marque l'endroit visé.
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white.opacity(0.9)).frame(width: geometry.size.width * progress)
            }
            .frame(height: active ? 10 : 6)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if let target, model.duration > 0 {
                    Capsule().fill(.white).frame(width: 3, height: 20)
                        .offset(x: geometry.size.width * min(max(target / model.duration, 0), 1) - 1.5)
                        .allowsHitTesting(false)
                }
            }
            // L'aperçu au-dessus de l'endroit visé (au doigt ou sous la souris), sans sortir de l'écran.
            .overlay(alignment: .bottomLeading) {
                if let preview = model.preview, let target = model.scrubbing ?? model.hovering, model.duration > 0 {
                    let width = min(240, geometry.size.width)
                    let height = width * preview.size.height / max(preview.size.width, 1)
                    VStack(spacing: 6) {
                        Image(uiImage: preview).resizable()
                            .frame(width: width, height: height)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.6), lineWidth: 1))
                        Text(Duration.seconds(target).formatted(.time(pattern: target >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                            .font(.caption.weight(.semibold)).monospacedDigit()
                    }
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                    .offset(x: min(max(geometry.size.width * min(target / model.duration, 1) - width / 2, 0), geometry.size.width - width),
                            y: -20)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    let target = min(max(drag.location.x / geometry.size.width, 0), 1) * model.duration
                    model.scrubbing = target
                    model.controller?.preview(at: target)
                }
                .onEnded { _ in
                    dragging = false
                    if let target = model.scrubbing { model.controller?.seek(to: target) }
                    model.scrubbing = nil
                    model.preview = nil
                    model.scheduleHide()
                })
        }
        .frame(height: 16)
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                guard model.scrubbing == nil, width > 0, model.duration > 0 else { return }
                let target = min(max(point.x / width, 0), 1) * model.duration
                model.hovering = target
                model.controller?.preview(at: target)
            case .ended:
                model.hovering = nil
                if model.scrubbing == nil { model.preview = nil }
                model.scheduleHide()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(.snappy(duration: 0.2), value: dragging)
        .animation(.snappy(duration: 0.2), value: model.hovering == nil)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(Duration.seconds(model.elapsed).formatted(.time(pattern: .hourMinuteSecond)))
        .accessibilityAdjustableAction { direction in
            model.controller?.skip(direction == .increment ? 30 : -10)
        }
    }
}

/// La barre de volume, du même dessin que la barre de progression. Elle règle le volume de
/// l'appareil par le curseur caché de `MPVolumeView`, seul moyen offert par iOS.
struct VolumeBar: View {
    @Bindable var model: PlayerModel

    var body: some View {
        // Le curseur du système, avec son bouton natif ; par UIKit, qui laisse choisir la couleur de la
        // partie remplie (le Slider de SwiftUI restait bleu sur Mac).
        NativeVolumeSlider(value: model.isMuted ? 0 : model.volume) { value, editing in
            model.adjustingVolume = editing
            model.volume = value
            model.controller?.setVolume(value)
            if !editing { model.scheduleHide() }
        }
        .frame(height: 34)
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue(Int(model.volume * 100).formatted() + " %")
        .accessibilityAdjustableAction { direction in
            model.volume = min(max(model.volume + (direction == .increment ? 0.1 : -0.1), 0), 1)
            model.controller?.setVolume(model.volume)
        }
    }
}

/// AirPlay : notre icône bien centrée, et le bouton du système, invisible, par-dessus pour le toucher.
struct AirPlayButton: View {
    var body: some View {
        // Taille et cadre donnés par l'appelant : la même icône que ses voisines.
        Image(systemName: "airplay.video")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { RoutePicker().opacity(0.02) }
            .accessibilityElement()
            .accessibilityLabel("AirPlay")
            .accessibilityAddTraits(.isButton)
    }
}

/// Le bouton AirPlay du système.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = .white
        picker.activeTintColor = UIColor(Color.brand)
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// La vidéo en cours hors du lecteur plein écran (en PiP) : la mini-barre de la navigation la montre.
@Observable
final class NowPlaying {
    static let shared = NowPlaying()
    var title: String?
    var subtitle: String?
    var poster: URL?
    var isPlaying = false
    /// Vrai pendant le PiP : le lecteur plein écran est fermé, la vidéo continue.
    var minimized = false
    @ObservationIgnored weak var controller: PlayerController?

    var showsMiniPlayer: Bool { minimized && title != nil }

    func show(_ item: Item, poster: URL?, controller: PlayerController) {
        title = item.type == "Episode" ? item.seriesName ?? item.title : item.title
        subtitle = item.type == "Episode" ? [item.episodeLabel, item.name].compactMap(\.self).joined(separator: " · ") : nil
        self.poster = poster
        self.controller = controller
    }

    func clear(_ controller: PlayerController) {
        guard self.controller === controller else { return }
        title = nil
        minimized = false
        isPlaying = false
        self.controller = nil
    }
}

/// La mini-barre ne se montre que pendant une vidéo : `isEnabled` demande iOS 26.1.
struct MiniPlayerAccessory: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: NowPlaying.shared.showsMiniPlayer) { VideoMiniPlayer() }
        } else {
            content
        }
    }
}

/// Dans la barre d'onglets pendant le PiP, comme le mini-lecteur de Platine : un toucher rouvre
/// le lecteur, la croix arrête tout.
struct VideoMiniPlayer: View {
    private var now = NowPlaying.shared

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: now.poster)
                .frame(width: 30, height: 44)
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 0) {
                Text(now.title ?? "").font(.subheadline.weight(.medium)).lineLimit(1)
                if let subtitle = now.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            Button { now.controller?.togglePlay() } label: {
                Image(systemName: now.isPlaying ? "pause.fill" : "play.fill").frame(width: 36, height: 36)
            }
            .accessibilityLabel(now.isPlaying ? "Pause" : "Lecture")
            Button { now.controller?.closeFromMiniPlayer() } label: {
                Image(systemName: "xmark").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Arrêter")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .contentShape(.rect)
        .onTapGesture { now.controller?.restoreFromMiniPlayer() }
    }
}
#endif


#if !os(tvOS)
/// `UISlider`, blanc, avec le bouton du système.
struct NativeVolumeSlider: UIViewRepresentable {
    let value: Float
    let changed: (Float, Bool) -> Void

    func makeUIView(context: Context) -> UISlider {
        let slider = UISlider()
        #if targetEnvironment(macCatalyst)
        // Sur Mac, choisir la couleur des pistes lève une exception (le lecteur plantait) : seule la
        // teinte est permise, et le Mac la remplace par sa couleur d'accent.
        slider.tintColor = .white
        #else
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.25)
        #endif
        slider.addTarget(context.coordinator, action: #selector(Coordinator.moved(_:)), for: .valueChanged)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return slider
    }

    func updateUIView(_ slider: UISlider, context: Context) {
        context.coordinator.changed = changed
        if !slider.isTracking { slider.value = value }
    }

    func makeCoordinator() -> Coordinator { Coordinator(changed: changed) }

    final class Coordinator: NSObject {
        var changed: (Float, Bool) -> Void
        init(changed: @escaping (Float, Bool) -> Void) { self.changed = changed }
        @objc func moved(_ slider: UISlider) { changed(slider.value, true) }
        @objc func ended(_ slider: UISlider) { changed(slider.value, false) }
    }
}
#endif

