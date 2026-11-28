import SwiftUI

// Les pièces des fiches de film et de série, communes à Jellyfin et à Seerr.

/// Une note : « TMDB 79 % », « IMDb 6,1 », « Critiques 81 % ».
struct Rating: Hashable {
    let source: String
    let value: String
    var color: Color = .white
}

/// L'en-tête d'une fiche : l'affiche en grand, le logo ou le titre et les genres posés dessus ;
/// puis les boutons au centre, le résumé (« PLUS » pour tout lire) et la ligne d'informations.
struct DetailHero<Actions: View>: View {
    let poster: URL?
    let backdrop: URL?
    var logo: URL? = nil
    let title: String
    var genres: [String] = []
    var certification: String? = nil
    var overview: String? = nil
    var facts: [String] = []
    var ratings: [Rating] = []
    @ViewBuilder var actions: Actions

    @State private var expanded = false
    #if !os(tvOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// Sur iPhone en portrait, l'affiche ; ailleurs, l'image large.
    private var image: URL? {
        #if os(tvOS)
        backdrop ?? poster
        #else
        sizeClass == .compact ? poster ?? backdrop : backdrop ?? poster
        #endif
    }

    var body: some View {
        VStack(spacing: 16) {
            Artwork(url: image)
                .containerRelativeFrame(.vertical) { height, _ in height * 0.7 }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottom) {
                    VStack(spacing: 10) {
                        titleView
                        if !genres.isEmpty || certification != nil {
                            HStack(spacing: 8) {
                                Text(genres.prefix(3).joined(separator: " • "))
                                if let certification { Badge(text: certification) }
                            }
                            .font(.subheadline.weight(.medium))
                            .shadow(color: .black.opacity(0.6), radius: 6)
                        }
                    }
                    .padding(.horizontal, Metrics.margin)
                }

            HStack(spacing: 12) { actions }
                .padding(.horizontal, Metrics.margin)

            VStack(alignment: .leading, spacing: 12) {
                if let overview, !overview.isEmpty {
                    HStack(alignment: .bottom, spacing: 10) {
                        Text(overview).font(.callout).lineLimit(expanded ? nil : 2)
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
                factsRow
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, Metrics.margin)
        }
    }

    @ViewBuilder private var titleView: some View {
        if let logo {
            AsyncImage(url: logo) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    titleText
                }
            }
            .frame(maxWidth: 300, maxHeight: 110)
        } else {
            titleText
        }
    }

    private var titleText: some View {
        Text(title).font(.display(34, relativeTo: .largeTitle)).multilineTextAlignment(.center).lineLimit(3)
            .shadow(color: .black.opacity(0.6), radius: 8)
    }

    /// « 2024 • 1 h 7 [16+] TMDB 79 % IMDb 6,1 »
    private var factsRow: some View {
        HStack(spacing: 10) {
            if !facts.isEmpty { Text(facts.joined(separator: " • ")) }
            if let certification { Badge(text: certification) }
            ForEach(ratings, id: \.self) { rating in
                HStack(spacing: 3) {
                    Text(rating.source).font(.caption2.weight(.heavy)).foregroundStyle(rating.color)
                    Text(rating.value)
                }
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// L'âge conseillé, dans un petit cadre.
struct Badge: View {
    let text: String

    var body: some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, lineWidth: 1))
    }
}

/// Le bouton principal d'une fiche : du verre sombre, le texte blanc.
struct DetailButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline).frame(minWidth: 170, minHeight: 34)
        }
        .buttonStyle(.glass)
        .glassLabel()
        .controlSize(.large)
    }
}

/// Un bouton rond, une icône seule.
struct RoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline).frame(width: 34, height: 34)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .glassLabel()
        .controlSize(.large)
        .accessibilityLabel(label)
    }
}

/// Un membre de la distribution : sa photo ronde, son nom, son rôle.
struct CastCard: View {
    let name: String
    let role: String?
    let photo: URL?
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 6) {
            Button { action?() } label: {
                Artwork(url: photo)
                    .frame(width: Metrics.poster * 0.85, height: Metrics.poster * 0.85)
                    .clipShape(.circle)
            }
            .cardButton()
            .disabled(action == nil)
            Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
            if let role, !role.isEmpty { Text(role).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .frame(width: Metrics.poster * 1.0)
    }
}

/// Une bande-annonce YouTube : sa vignette et son nom ; un toucher l'ouvre.
struct TrailerCard: View {
    let name: String
    let thumbnail: URL?
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(url) } label: {
            Artwork(url: thumbnail)
                .frame(width: Metrics.landscape * 1.1, height: Metrics.landscape * 1.1 * 9 / 16)
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    Text(name).font(.headline).lineLimit(1).padding(12)
                }
                .clipShape(.rect(cornerRadius: Metrics.corner))
                .overlay(RoundedRectangle(cornerRadius: Metrics.corner).strokeBorder(.white.opacity(0.1)))
        }
        .cardButton()
    }
}

/// Un épisode : son image, son titre, son résumé et sa durée, et ses actions.
struct EpisodeCard: View {
    let item: Item
    @Environment(\.jellyfin) private var jellyfin

    var body: some View {
        Button { PlayerController.play(item, with: jellyfin) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Artwork(url: jellyfin.landscape(item))
                    .frame(height: Metrics.landscape * 1.1 * 9 / 16)
                    .overlay(alignment: .bottom) {
                        if let progress = item.progress {
                            ProgressView(value: progress).tint(.white).padding(10)
                        }
                    }
                VStack(alignment: .leading, spacing: 6) {
                    Text([item.episodeLabel, item.title].compactMap(\.self).joined(separator: " · "))
                        .font(.headline).lineLimit(1)
                    Text(item.overview ?? " ").font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(3, reservesSpace: true)
                    HStack {
                        if item.runtime > 0 { Label(item.runtime.duration, systemImage: "clock") }
                        if item.played { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.brand) }
                        Spacer()
                        Menu { ItemActions(item: item) } label: {
                            Image(systemName: "ellipsis").frame(width: 30, height: 24)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(14)
            }
            .frame(width: Metrics.landscape * 1.1, alignment: .leading)
            .background(Color.base200)
            .clipShape(.rect(cornerRadius: Metrics.corner))
            .overlay(RoundedRectangle(cornerRadius: Metrics.corner).strokeBorder(.white.opacity(0.08)))
        }
        .cardButton()
    }
}

/// « À propos » : le titre, les genres et le résumé dans une carte, puis une carte par note.
struct AboutShelf: View {
    let title: String
    let genres: [String]
    let overview: String?
    let ratings: [Rating]

    var body: some View {
        Shelf(title: "À propos") {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if !genres.isEmpty { Text(genres.joined(separator: ", ").uppercased()).font(.caption.weight(.medium)) }
                Text(overview ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(width: Metrics.landscape * 1.1, height: 150, alignment: .topLeading)
            .background(Color.base200, in: .rect(cornerRadius: Metrics.corner))
            ForEach(ratings, id: \.self) { rating in
                VStack(spacing: 4) {
                    Text(rating.value).font(.display(30, relativeTo: .title)).foregroundStyle(rating.color)
                    Text(rating.source).font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 150, height: 150)
                .background(Color.base200, in: .rect(cornerRadius: Metrics.corner))
            }
        }
    }
}

/// Les mots-clés, en pastilles « #… ».
struct TagChips: View {
    let tags: [String]

    var body: some View {
        if !tags.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(tags.prefix(20), id: \.self) { tag in
                        Text("#" + tag.lowercased()).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                    }
                }
                .padding(.horizontal, Metrics.margin)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

/// « Informations » : une ligne par fait, le libellé au-dessus de la valeur.
struct InfoList: View {
    let rows: [(label: String, value: String)]

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("Informations").font(.display(20, relativeTo: .title3))
                ForEach(rows, id: \.label) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.label).font(.subheadline.weight(.semibold))
                        Text(row.value).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.margin)
        }
    }
}

/// « Comment regarder » : les plateformes d'abonnement où le titre est disponible.
struct ProvidersList: View {
    let providers: [SeerrMedia.Provider]

    var body: some View {
        if !providers.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Comment regarder").font(.display(20, relativeTo: .title3))
                ForEach(providers, id: \.id) { provider in
                    HStack(spacing: 14) {
                        Artwork(url: provider.logo).frame(width: 52, height: 52).clipShape(.rect(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Disponible sur").font(.caption).foregroundStyle(.secondary)
                            Text(provider.name).font(.headline)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(maxWidth: 420, alignment: .leading)
                    .background(Color.base200, in: .rect(cornerRadius: Metrics.corner))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.margin)
        }
    }
}

extension String {
    /// « 2024-03-07T00:00:00Z » ou « 2024-03-07 » en « 7 mars 2024 ».
    var longDate: String? {
        let day = String(prefix(10))
        guard let date = try? Date(day + "T12:00:00Z", strategy: .iso8601) else { return nil }
        return date.formatted(date: .long, time: .omitted)
    }
}
