import SwiftUI

struct RequestsRoute: Hashable {}

/// Mes demandes à Seerr : l'affiche, le titre et où en est chacune. Un toucher ouvre la fiche.
struct RequestsView: View {
    @Environment(\.seerr) private var seerr
    @Environment(\.openItem) private var open
    @State private var requests: [(request: SeerrRequest, media: SeerrMedia?)]?
    @State private var error: String?
    /// Sur Apple TV : un état de demande choisi à gauche ; nil, toutes.
    @State private var status: String?

    private var shown: [(request: SeerrRequest, media: SeerrMedia?)]? {
        guard let status else { return requests }
        return requests?.filter { $0.request.label == status }
    }

    var body: some View {
        #if os(tvOS)
        // Comme Films et Séries : les filtres à gauche (toutes, puis chaque état), la liste à droite.
        HStack(alignment: .top, spacing: 0) {
            List {
                Button { status = nil } label: {
                    FilterRow(title: "Toutes", symbol: "tray.full") {
                        if status == nil { Image(systemName: "checkmark").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                let states = (requests ?? []).reduce(into: [(label: String, color: Color)]()) { found, entry in
                    if !found.contains(where: { $0.label == entry.request.label }) { found.append((entry.request.label, entry.request.color)) }
                }
                ForEach(states, id: \.label) { state in
                    Button { status = state.label } label: {
                        FilterRow(title: state.label, symbol: Self.symbol(state.label), tint: state.color) {
                            if status == state.label { Image(systemName: "checkmark").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .filterList()
            list.padding(.horizontal, Metrics.margin)
        }
        #else
        list
        #endif
    }

    #if os(tvOS)
    private static func symbol(_ label: String) -> String {
        switch label {
        case "Disponible": "checkmark.circle"
        case "En partie disponible": "circle.lefthalf.filled"
        case "En cours d'ajout": "arrow.down.circle"
        case "Approuvée": "checkmark"
        case "Refusée": "xmark.circle"
        default: "clock"
        }
    }
    #endif

    private var list: some View {
        List {
            if let requests = shown {
                ForEach(requests, id: \.request.id) { entry in
                    Button { if let media = entry.media { open(media) } } label: { row(entry.request, entry.media) }
                        .buttonStyle(.plain)
                        .rowBackground()
                }
            } else if seerr != nil {
                ForEach(0 ..< 8, id: \.self) { _ in
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 8).fill(Color.base300).frame(width: 52, height: 78)
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.base300).frame(width: 170, height: 16)
                            RoundedRectangle(cornerRadius: 4).fill(Color.base300).frame(width: 110, height: 12)
                        }
                    }
                    .skeletonPulse()
                    .rowBackground()
                }
            }
        }
        .overlay {
            if seerr == nil {
                EmptyState("Seerr n'est pas connecté", systemImage: "tray",
                                       description: Text("Connectez Jellyseerr ou Overseerr dans Comptes et réglages."))
            } else if let error, requests?.isEmpty != false {
                EmptyState("Seerr injoignable", systemImage: "wifi.exclamationmark", description: Text(error))
            } else if requests?.isEmpty == true {
                EmptyState("Aucune demande", systemImage: "tray",
                                       description: Text("Demandez un film ou une série depuis Découvrir."))
            }
        }
        .navigationTitle("Demandes")
        .diskFirstTask { await load() }
        .refreshable { await load() }
    }

    private func row(_ request: SeerrRequest, _ media: SeerrMedia?) -> some View {
        HStack(spacing: 14) {
            Artwork(url: media?.poster).frame(width: 52, height: 78).clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(media?.displayTitle ?? "…").font(.headline).lineLimit(2)
                Text([request.media.mediaType == "tv" ? "Série" : "Film", media?.year, request.requestedBy?.displayName]
                    .compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Label(request.label, systemImage: "circle.fill")
                    .font(.caption.weight(.semibold))
                    .labelStyle(StatusLabel(color: request.color))
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    /// Les demandes, puis leurs fiches en parallèle ; une fiche manquante n'efface pas la liste.
    private func load() async {
        guard let seerr else { return }
        let fromDisk = Jellyfin.fromDisk
        do {
            let found = try await seerr.requests()
            let media = await withTaskGroup(of: (Int, SeerrMedia?).self) { group in
                for request in found { group.addTask { (request.id, try? await seerr.media(request)) } }
                var byID: [Int: SeerrMedia] = [:]
                for await (id, media) in group { byID[id] = media }
                return byID
            }
            requests = found.map { ($0, media[$0.id]) }
            error = nil
        } catch is CancellationError {
        } catch {
            guard !fromDisk else { return }
            self.error = error.localizedDescription
            requests = requests ?? []
        }
    }
}

/// Une pastille de couleur devant l'état.
private struct StatusLabel: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7)).foregroundStyle(color)
            configuration.title.foregroundStyle(color)
        }
    }
}
