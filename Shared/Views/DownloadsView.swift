#if !os(tvOS)
import SwiftUI

/// Les téléchargements, ouverts depuis la bibliothèque (ou d'office, hors ligne).
struct DownloadsRoute: Hashable {}

/// Ce qui se lit sans réseau.
struct DownloadsView: View {
    @State private var downloads = Downloads.shared
    @Environment(\.jellyfin) private var jellyfin

    var body: some View {
        List {
            ForEach(downloads.entries.reversed()) { entry in
                Button {
                    if entry.done { PlayerController.play(entry.item, with: jellyfin) }
                } label: {
                    HStack(spacing: 14) {
                        Artwork(url: jellyfin.landscape(entry.item))
                            .frame(width: 120, height: 68)
                            .clipShape(.rect(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.item.seriesName ?? entry.item.title).font(.headline).lineLimit(1)
                            if entry.item.type == "Episode" {
                                Text([entry.item.episodeLabel, entry.item.title].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            if let error = entry.error {
                                Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
                            } else if !entry.done {
                                ProgressView(value: entry.progress)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .rowBackground()
                .swipeActions { Button("Supprimer", role: .destructive) { downloads.delete(entry.id) } }
                .contextMenu {
                    if entry.error != nil {
                        Button("Réessayer", systemImage: "arrow.clockwise") { Task { await downloads.start(entry.item, with: jellyfin) } }
                    }
                    Button("Supprimer", systemImage: "trash", role: .destructive) { downloads.delete(entry.id) }
                }
            }
        }
        .overlay {
            if downloads.entries.isEmpty {
                ContentUnavailableView("Aucun téléchargement", systemImage: "arrow.down.circle",
                                       description: Text("Téléchargez un film ou un épisode depuis sa fiche pour le regarder sans réseau."))
            }
        }
        .navigationTitle("Téléchargements")
    }
}

/// Télécharger, la progression, puis « téléchargé » (appui pour supprimer).
struct DownloadButton: View {
    let item: Item
    @State private var downloads = Downloads.shared
    @Environment(\.jellyfin) private var jellyfin

    var body: some View {
        let entry = downloads.entry(item.id)
        Menu {
            if entry == nil || entry?.error != nil {
                Button("Télécharger", systemImage: "arrow.down.circle") { Task { await downloads.start(item, with: jellyfin) } }
            } else {
                Button(entry?.done == true ? "Supprimer le téléchargement" : "Annuler le téléchargement",
                       systemImage: "trash", role: .destructive) { downloads.delete(item.id) }
            }
        } label: {
            if let entry, !entry.done, entry.error == nil {
                ProgressView(value: entry.progress).progressViewStyle(.circular)
            } else {
                Image(systemName: entry?.done == true ? "arrow.down.circle.fill" : "arrow.down.circle")
            }
        }
        .buttonStyle(.glass)
        .glassLabel()
    }
}
#endif
