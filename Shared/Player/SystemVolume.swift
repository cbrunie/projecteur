#if !os(tvOS)
import AVFoundation
#if targetEnvironment(macCatalyst)
import Darwin
#endif

/// Le volume de l'appareil, de 0 à 1. Sur iPhone et iPad, celui d'iOS (réglé par le curseur caché de
/// `MPVolumeView`). Sur Mac, celui de la sortie du Mac, par CoreAudio : iOS y répond toujours 100 %.
enum SystemVolume {
    static var current: Float {
        #if targetEnvironment(macCatalyst)
        return Mac.get() ?? AVAudioSession.sharedInstance().outputVolume
        #else
        return AVAudioSession.sharedInstance().outputVolume
        #endif
    }

    #if targetEnvironment(macCatalyst)
    /// Faux si le Mac ne laisse pas régler sa sortie (certains périphériques) : on garde alors l'ancien moyen.
    static func setMac(_ volume: Float) -> Bool { Mac.set(volume) }

    /// CoreAudio n'est pas déclaré pour les apps Catalyst, mais il est bien là sur le Mac : ses deux
    /// fonctions publiques sont prises au chargement.
    private enum Mac {
        struct Address { var selector: UInt32; var scope: UInt32; var element: UInt32 }
        // L'adresse passe en pointeur brut : une structure Swift ne traverse pas une signature C.
        typealias Get = @convention(c) (UInt32, UnsafeRawPointer, UInt32, UnsafeRawPointer?, UnsafeMutablePointer<UInt32>, UnsafeMutableRawPointer) -> Int32
        typealias Set = @convention(c) (UInt32, UnsafeRawPointer, UInt32, UnsafeRawPointer?, UInt32, UnsafeRawPointer) -> Int32

        static let getData: Get? = dlsym(dlopen(nil, RTLD_NOW), "AudioObjectGetPropertyData").map { unsafeBitCast($0, to: Get.self) }
        static let setData: Set? = dlsym(dlopen(nil, RTLD_NOW), "AudioObjectSetPropertyData").map { unsafeBitCast($0, to: Set.self) }

        static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
        static let system: UInt32 = 1
        static let global = code("glob"), output = code("outp")

        /// La sortie par défaut, celle des haut-parleurs ou du casque choisis dans Réglages.
        static var device: UInt32? {
            guard let getData else { return nil }
            var address = Address(selector: code("dOut"), scope: global, element: 0)
            var id: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return getData(system, &address, 0, nil, &size, &id) == 0 && id != 0 ? id : nil
        }

        /// Le volume « principal » de la sortie (`vmvc`), celui de la barre des menus.
        static func get() -> Float? {
            guard let getData, let device else { return nil }
            var address = Address(selector: code("vmvc"), scope: output, element: 0)
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            return getData(device, &address, 0, nil, &size, &value) == 0 ? value : nil
        }

        static func set(_ volume: Float) -> Bool {
            guard let setData, let device else { return false }
            var address = Address(selector: code("vmvc"), scope: output, element: 0)
            var value = Float32(min(max(volume, 0), 1))
            return setData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == 0
        }
    }
    #endif
}
#endif
