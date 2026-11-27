// Le kit partagé avec Platine (police, fond de page, composants), aux couleurs de l'icône de Projecteur.
@_exported import Coulisses
import SwiftUI

extension Palette {
    /// La nuit indigo de l'icône et la lumière chaude de son faisceau.
    static let projecteur = Palette(base100: Color(hex: 0x0B0E27), base200: Color(hex: 0x120F33),
                                    base300: Color(hex: 0x1B1548), brand: Color(hex: 0xE3C7AE),
                                    brandContent: Color(hex: 0x0B0E27))
}

extension View {
    /// Une ligne de liste ou de réglages sur l'indigo de l'app, pas sur le gris d'iOS.
    /// L'Apple TV garde son fond de focus.
    func rowBackground() -> some View {
        #if os(tvOS)
        self
        #else
        listRowBackground(Color.base200)
        #endif
    }
}
