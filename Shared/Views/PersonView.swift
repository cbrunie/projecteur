import SwiftUI

/// Un acteur ou un réalisateur, comme dans JellyTV : sa photo en grand, son nom, sa biographie
/// (« PLUS » pour tout lire), puis ses films et ses séries dans la bibliothèque.
struct PersonView: View {
    let person: Item
    @Environment(\.jellyfin) private var jellyfin
    @State private var full: Item?
    @State private var movies: [Item]?
    @State private var series: [Item]?
    @State private var expanded = false

    private var shown: Item { full ?? person }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.spacing * 2.5) {
                Artwork(url: jellyfin.image(person.id, width: 1200))
                    .containerRelativeFrame(.vertical) { height, _ in height * 0.55 }
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(alignment: .bottomLeading) {
                        Text(shown.title).font(.display(36, relativeTo: .largeTitle)).lineLimit(2)
                            .shadow(color: .black.opacity(0.6), radius: 8)
                            .padding(.horizontal, Metrics.margin)
                    }

                if let bio = shown.overview, !bio.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Biographie").font(.display(20, relativeTo: .title3))
                        HStack(alignment: .bottom, spacing: 10) {
                            Text(bio).font(.callout).lineLimit(expanded ? nil : 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if !expanded {
                                Button("PLUS") { withAnimation { expanded = true } }
                                    .font(.caption.weight(.bold))
                                    .buttonStyle(.glass)
                                    .glassLabel()
                                    .controlSize(.small)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.margin)
                }

                if let movies { ItemShelf(title: "Films", items: movies) } else { SkeletonShelf() }
                if let series { ItemShelf(title: "Séries", items: series) }
            }
            .padding(.bottom, Metrics.margin)
        }
        .fullBleed()
        #if !os(tvOS)
        .tint(.white)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        #endif
        .diskFirstTask(id: person.id) { await load() }
    }

    private func load() async {
        let id = person.id
        async let full = try? jellyfin.item(id)
        async let movies = try? jellyfin.items(["personIds": id, "includeItemTypes": "Movie",
                                               "sortBy": "ProductionYear,SortName", "sortOrder": "Descending"])
        async let series = try? jellyfin.items(["personIds": id, "includeItemTypes": "Series",
                                               "sortBy": "ProductionYear,SortName", "sortOrder": "Descending"])
        if let found = await full { self.full = found }
        if let found = await movies { self.movies = found } else if !Jellyfin.fromDisk { self.movies = self.movies ?? [] }
        if let found = await series { self.series = found }
    }
}
