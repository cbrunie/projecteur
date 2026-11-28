import AVFoundation
import SwiftUI

/// Une seule app pour iPhone, iPad, Mac (Catalyst) et Apple TV.
@main
struct ProjecteurApp: App {
    init() {
        Jellyfin.deviceName = UIDevice.current.name
        Palette.current = .projecteur
        // Les affiches reviennent sans cesse : `ImageLoader` passe par URLSession.shared, donc par ce cache disque.
        URLProtocol.registerClass(DemoServer.self)
        URLCache.shared = URLCache(memoryCapacity: 100_000_000, diskCapacity: 1_000_000_000)
        // Le son des films, même en mode silencieux, et le PiP en arrière-plan.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup { RootView() }
    }
}
