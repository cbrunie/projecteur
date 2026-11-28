import Foundation
import SwiftUI

/// Jellyseerr / Overseerr. La connexion se fait avec le compte Jellyfin ; le cookie
/// `connect.sid` reste dans `HTTPCookieStorage`, les demandes sont donc au nom de l'utilisateur.
nonisolated struct Seerr {
    let server: URL

    @concurrent
    func data(_ method: String = "GET", _ path: String, _ query: [String: String] = [:], body: sending Any? = nil) async throws -> Data {
        var components = URLComponents(url: server.appending(path: "api/v1/" + path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0, value: $1) }.sorted { $0.name < $1.name } }
        // Seerr refuse les caractères que URLComponents laisse passer dans une requête (« ' », « ! »…).
        components.percentEncodedQuery = components.percentEncodedQuery?
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "%=&-._~")))
        // Comme Jellyfin : les GET se gardent sur l'appareil, pour que Découvrir s'affiche aussitôt.
        let file = method == "GET" ? Jellyfin.responses.appending(path: "seerr-" + Jellyfin.fileName(components.url?.absoluteString ?? "")) : nil
        if Jellyfin.fromDisk {
            guard let file, let saved = try? Data(contentsOf: file) else { throw URLError(.resourceUnavailable) }
            return saved
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw Jellyfin.Failure.status(code) }
        if let file {
            try? FileManager.default.createDirectory(at: Jellyfin.responses, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return data
    }

    @concurrent
    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self, from: await data("GET", path, query))
    }

    func login(username: String, password: String) async throws {
        _ = try await data("POST", "auth/jellyfin", body: ["username": username, "password": password])
    }

    func isLoggedIn() async -> Bool { (try? await data("GET", "auth/me")) != nil }

    func logout() async { _ = try? await data("POST", "auth/logout", body: [String: String]()) }

    /// Une page de `discover/<path>` (`trending`, `movies`, `tv/upcoming`, `movies/genre/28`…) avec ses
    /// filtres (`sortBy`, `voteCountGte`…), et le nombre de pages.
    func discover(_ path: String, _ query: [String: String] = [:], page: Int = 1) async throws -> (media: [SeerrMedia], pages: Int) {
        let found: Page = try await get("discover/" + path, query.merging(["page": String(page)]) { first, _ in first })
        return (found.results.filter(\.isMedia), found.totalPages ?? 1)
    }

    /// Les genres de films (`movie`) ou de séries (`tv`), avec des images de fond.
    func genres(_ kind: String) async throws -> [SeerrGenre] { try await get("discover/genreslider/\(kind)") }

    func network(_ id: Int) async throws -> SeerrCompany { try await get("network/\(id)") }

    /// Une personne de TMDB : son nom, sa photo, sa biographie.
    func person(_ id: Int) async throws -> SeerrPerson { try await get("person/\(id)") }

    /// Tout ce qu'a fait une personne (identifiant TMDB), devant et derrière la caméra.
    func credits(person: Int) async throws -> [SeerrMedia] {
        let found: Credits = try await get("person/\(person)/combined_credits")
        let crew = found.crew.filter { ["Director", "Screenplay", "Writer", "Creator"].contains($0.job ?? "") }
        var seen = Set<String>()
        return (found.cast + crew).filter(\.isMedia).filter { seen.insert("\($0.kind)-\($0.id)").inserted }
    }

    private struct Credits: Decodable {
        let cast: [SeerrMedia]
        let crew: [SeerrMedia]
    }

    /// `similar` ou `recommendations` d'un titre.
    func related(_ media: SeerrMedia, _ kind: String) async throws -> [SeerrMedia] {
        try await (get("\(media.kind)/\(media.id)/\(kind)") as Page).results.filter(\.isMedia).map {
            var related = $0
            related.mediaType = related.mediaType ?? media.kind
            return related
        }
    }
    func studio(_ id: Int) async throws -> SeerrCompany { try await get("studio/\(id)") }

    func search(_ query: String) async throws -> [SeerrMedia] {
        try await (get("search", ["query": query]) as Page).results.filter(\.isMedia)
    }

    func details(_ media: SeerrMedia) async throws -> SeerrMedia {
        var details: SeerrMedia = try await get("\(media.kind)/\(media.id)")
        details.mediaType = media.kind
        return details
    }

    /// Mes demandes, les plus récentes d'abord (un admin voit celles de tout le monde).
    func requests() async throws -> [SeerrRequest] {
        try await (get("request", ["take": "50", "skip": "0", "sort": "added", "filter": "all"]) as RequestPage).results
    }

    /// La fiche d'un titre demandé, pour son affiche et son nom.
    func media(_ request: SeerrRequest) async throws -> SeerrMedia {
        var found: SeerrMedia = try await get("\(request.media.mediaType)/\(request.media.tmdbId)")
        found.mediaType = request.media.mediaType
        return found
    }

    private struct RequestPage: Decodable { let results: [SeerrRequest] }

    /// Une série : les saisons choisies, toutes si `seasons` est vide.
    func request(_ media: SeerrMedia, seasons: [Int] = []) async throws {
        var body: [String: Any] = ["mediaType": media.kind, "mediaId": media.id]
        if media.kind == "tv" { body["seasons"] = seasons.isEmpty ? "all" : seasons }
        _ = try await data("POST", "request", body: body)
    }

    private struct Page: Decodable {
        let results: [SeerrMedia]
        let totalPages: Int?
    }
}

nonisolated struct SeerrGenre: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let backdrops: [String]?

    var backdrop: URL? { backdrops?.first.flatMap { URL(string: "https://image.tmdb.org/t/p/w780" + $0) } }
}

/// Une chaîne (Netflix…) ou un studio (Pixar…).
nonisolated struct SeerrCompany: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let logoPath: String?

    /// Le logo passé en blanc par TMDB, lisible sur fond sombre.
    var logo: URL? { logoPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w500_filter(duotone,ffffff,bababa)" + $0) } }
}

nonisolated struct SeerrMedia: Decodable, Identifiable, Hashable {
    let id: Int
    var mediaType: String?
    let title: String?
    let name: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let voteCount: Int?
    let popularity: Double?
    /// Dans la filmographie d'une personne : son rôle ou son métier.
    let character: String?
    let job: String?
    /// Dans les listes de découverte : les genres, à nommer avec `genres(_:)`.
    let genreIds: [Int]?
    let mediaInfo: Info?
    /// Dans le détail d'une série seulement.
    let seasons: [Season]?
    // Dans le détail seulement.
    let genres: [Named]?
    let runtime: Int?
    let episodeRunTime: [Int]?
    let numberOfSeasons: Int?
    let tagline: String?
    let credits: Credits?
    let relatedVideos: [Video]?
    let keywords: [Named]?
    let productionCompanies: [Named]?
    let networks: [Named]?
    let watchProviders: [Providers]?
    let releases: Releases?
    let contentRatings: ContentRatings?
    let originalTitle: String?
    let originalName: String?

    struct Named: Decodable, Hashable {
        let id: Int?
        let name: String
    }

    struct Credits: Decodable, Hashable {
        let cast: [Member]?
        let crew: [Member]?
    }

    struct Member: Decodable, Hashable {
        let id: Int
        let name: String
        let character: String?
        let job: String?
        let profilePath: String?
        var photo: URL? { profilePath.flatMap { URL(string: "https://image.tmdb.org/t/p/w300" + $0) } }
    }

    struct Video: Decodable, Hashable {
        let key: String?
        let name: String?
        let site: String?
        let type: String?
        var youtube: (watch: URL, thumbnail: URL)? {
            guard site == "YouTube", let key,
                  let watch = URL(string: "https://www.youtube.com/watch?v=" + key),
                  let thumbnail = URL(string: "https://img.youtube.com/vi/\(key)/hqdefault.jpg") else { return nil }
            return (watch, thumbnail)
        }
    }

    struct Providers: Decodable, Hashable {
        let region: String?
        let flatrate: [Provider]?

        enum CodingKeys: String, CodingKey {
            case region = "iso_3166_1", flatrate
        }
    }

    struct Provider: Decodable, Hashable {
        let id: Int
        let name: String
        let logoPath: String?
        var logo: URL? { logoPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w154" + $0) } }
    }

    struct Releases: Decodable, Hashable {
        let results: [Release]?
        struct Release: Decodable, Hashable {
            let region: String?
            let dates: [Dated]?
            enum CodingKeys: String, CodingKey { case region = "iso_3166_1", dates = "release_dates" }
        }
        struct Dated: Decodable, Hashable { let certification: String? }
    }

    struct ContentRatings: Decodable, Hashable {
        let results: [Rated]?
        struct Rated: Decodable, Hashable {
            let region: String?
            let rating: String?
            enum CodingKeys: String, CodingKey { case region = "iso_3166_1", rating }
        }
    }

    struct Season: Decodable, Hashable {
        let seasonNumber: Int
        let name: String?
        let episodeCount: Int?
    }

    struct Info: Decodable, Hashable {
        /// 1 inconnu, 2 en attente, 3 en cours, 4 partiellement disponible, 5 disponible.
        let status: Int?
        let jellyfinMediaId: String?
        /// L'état saison par saison, pour ne pas redemander ce qui est déjà là.
        let seasons: [SeasonStatus]?
        /// Les demandes en cours : leurs saisons ne sont pas encore dans `seasons`.
        let requests: [Request]?
    }

    struct Request: Decodable, Hashable {
        /// 1 en attente, 2 approuvée, 3 refusée.
        let status: Int
        let seasons: [SeasonStatus]?
    }

    struct SeasonStatus: Decodable, Hashable {
        let seasonNumber: Int
        let status: Int
    }

    /// Les saisons qu'on peut encore demander (hors spéciaux).
    var requestableSeasons: [Season] {
        let requested = (mediaInfo?.requests ?? []).filter { $0.status != 3 }.flatMap { $0.seasons ?? [] }
        let known = Set(((mediaInfo?.seasons ?? []).filter { $0.status >= 2 } + requested).map(\.seasonNumber))
        return (seasons ?? []).filter { $0.seasonNumber > 0 && !known.contains($0.seasonNumber) }
    }

    var isMedia: Bool { mediaType == nil || mediaType == "movie" || mediaType == "tv" }
    var kind: String { mediaType ?? (title != nil ? "movie" : "tv") }
    var displayTitle: String { title ?? name ?? "" }
    var year: String? { (releaseDate ?? firstAirDate).flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }
    var status: Int { mediaInfo?.status ?? 1 }
    var statusLabel: String? {
        switch status {
        case 2: "En attente"
        case 3: "En cours"
        case 4: "En partie disponible"
        case 5: "Disponible"
        default: nil
        }
    }
    /// L'âge conseillé : celui de la France, sinon des États-Unis.
    var certification: String? {
        let movie = ["FR", "US"].lazy.compactMap { region in
            self.releases?.results?.first { $0.region == region }?.dates?.compactMap(\.certification).first { !$0.isEmpty }
        }.first
        let tv = ["FR", "US"].lazy.compactMap { region in
            self.contentRatings?.results?.first { $0.region == region }?.rating.flatMap { $0.isEmpty ? nil : $0 }
        }.first
        return movie ?? tv
    }

    /// Les plateformes d'abonnement du pays de l'appareil.
    var streamingProviders: [Provider] {
        let region = Locale.current.region?.identifier ?? "FR"
        return watchProviders?.first { $0.region == region }?.flatrate ?? []
    }

    var poster: URL? { posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w500" + $0) } }
    var posterLarge: URL? { posterPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w780" + $0) } }
    var backdrop: URL? { backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) } }
}

/// Une demande de Seerr : son état, et le titre demandé.
nonisolated struct SeerrRequest: Decodable, Identifiable {
    let id: Int
    /// 1 en attente, 2 approuvée, 3 refusée.
    let status: Int
    let createdAt: String?
    let media: Media
    let requestedBy: Person?

    struct Media: Decodable {
        let tmdbId: Int
        let mediaType: String
        /// 1 inconnu, 2 en attente, 3 en cours, 4 partiellement disponible, 5 disponible.
        let status: Int?
    }

    struct Person: Decodable {
        let displayName: String?
    }

    /// Où en est la demande, dit en clair.
    var label: String {
        if status == 3 { return "Refusée" }
        switch media.status ?? 1 {
        case 5: return "Disponible"
        case 4: return "En partie disponible"
        case 3: return "En cours d'ajout"
        default: return status == 2 ? "Approuvée" : "En attente de validation"
        }
    }

    var color: Color {
        if status == 3 { return .red }
        switch media.status ?? 1 {
        case 5: return .green
        case 3, 4: return .blue
        default: return .orange
        }
    }
}

/// Une personne de TMDB, ouverte depuis une fiche du catalogue.
nonisolated struct SeerrPerson: Decodable, Hashable {
    let id: Int
    let name: String
    let biography: String?
    let profilePath: String?
    var photo: URL? { profilePath.flatMap { URL(string: "https://image.tmdb.org/t/p/h632" + $0) } }
}
