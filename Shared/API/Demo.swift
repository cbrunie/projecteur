import Foundation
import Synchronization

/// Le mode démo, pour l'App Review : « demo » dans le champ Serveur, n'importe quel identifiant.
/// Un faux Jellyfin répond depuis l'app (`DemoServer`, rien ne sort) ; les extraits et les images
/// viennent de Git LFS (`Demo/media` du dépôt), pas du build.
// ponytail: un catalogue figé de quatre titres ; Seerr n'a pas de démo (il faut un vrai serveur).
nonisolated enum Demo {
    static let server = URL(string: "https://demo.projecteur.invalid")!
    static let media = URL(string: "https://media.githubusercontent.com/media/cbrunie/projecteur/main/Demo/media/")!

    static func isDemo(_ url: URL) -> Bool { url.host() == server.host() }
    static func video(_ id: String) -> URL { media.appending(path: "demo-\(id).mp4") }
    static func image(_ id: String, _ type: String) -> URL { media.appending(path: "demo-\(id)-\(type).jpg") }

    // MARK: Catalogue (films libres du Blender Studio, CC BY)

    static let views = [
        Item(id: "films", name: "Films", type: "CollectionFolder", collectionType: "movies"),
        Item(id: "series", name: "Séries", type: "CollectionFolder", collectionType: "tvshows"),
    ]

    private static func streams(subtitles: Bool) -> [MediaStream] {
        var streams = [
            MediaStream(index: 0, type: "Video", displayTitle: "720p H264 SDR", language: nil, codec: "h264", isDefault: true,
                        isTextSubtitleStream: false, videoRangeType: "SDR", width: 1280),
            MediaStream(index: 1, type: "Audio", displayTitle: "English - AAC - Stéréo", language: "eng", codec: "aac", isDefault: true,
                        isTextSubtitleStream: false, videoRangeType: nil, width: nil),
        ]
        // Dans l'ordre des pistes de sous-titres de l'extrait.
        if subtitles {
            streams += [("eng", "English"), ("fre", "Français")].enumerated().map { offset, language in
                MediaStream(index: 2 + offset, type: "Subtitle", displayTitle: language.1, language: language.0, codec: "mov_text",
                            isDefault: false, isTextSubtitleStream: true, videoRangeType: nil, width: nil)
            }
        }
        return streams
    }

    private static func video(_ id: String, _ name: String, type: String, seconds: Double, subtitles: Bool,
                              overview: String, year: Int, genres: [String], people: [(String, String)]) -> Item {
        let streams = streams(subtitles: subtitles)
        return Item(id: id, name: name, type: type, overview: overview, productionYear: year, officialRating: "TP",
                    runTimeTicks: seconds.ticks, genres: genres, imageTags: ["Primary": id],
                    backdropImageTags: type == "Movie" ? [id] : nil,
                    people: people.enumerated().map { Person(id: "person-\(id)-\($0.offset)", name: $0.element.0, role: $0.element.1, type: "Actor") },
                    mediaStreams: streams,
                    mediaSources: [MediaSource(id: id, mediaStreams: streams, transcodingUrl: nil, defaultAudioStreamIndex: 1,
                                               defaultSubtitleStreamIndex: nil)],
                    studios: [.init(name: "Blender Studio")], premiereDate: "\(year)-01-01T00:00:00Z")
    }

    static let movies = [
        video("tos", "Tears of Steel", type: "Movie", seconds: 60, subtitles: true,
              overview: "Dans un Amsterdam futuriste, des scientifiques tentent de sauver le monde d'une invasion de robots en rejouant une rupture amoureuse. Extrait d'une minute, film libre du Blender Studio (CC BY).",
              year: 2012, genres: ["Science-fiction", "Action"], people: [("Derek de Lint", "Thom"), ("Sergio Hasselbaink", "Barley"), ("Vanja Rukavina", "Celia")]),
        video("sintel", "Sintel", type: "Movie", seconds: 60, subtitles: true,
              overview: "Une jeune femme part seule à la recherche du bébé dragon qu'elle avait recueilli. Extrait d'une minute, film libre du Blender Studio (CC BY).",
              year: 2010, genres: ["Animation", "Fantastique"], people: [("Halina Reijn", "Sintel (voix)"), ("Thom Hoffman", "Shaman (voix)")]),
    ]

    static let series = Item(id: "shorts", name: "Courts métrages Blender", type: "Series",
                             overview: "Les premiers films libres du Blender Studio, réalisés entièrement avec des logiciels libres (CC BY).",
                             productionYear: 2006, officialRating: "TP", genres: ["Animation"], childCount: 1,
                             imageTags: ["Primary": "shorts"], backdropImageTags: ["shorts"], studios: [.init(name: "Blender Studio")])
    static let season = Item(id: "shorts-s1", name: "Saison 1", type: "Season", seriesId: "shorts", seriesName: series.name,
                             indexNumber: 1, childCount: 2, parentBackdropItemId: "shorts")

    static let episodes = [
        ("ed", "Elephants Dream", 45.0, 2006, "Emo et Proog explorent une machine sans fin, qui n'existe peut-être que dans la tête de Proog."),
        ("bbb", "Big Buck Bunny", 45.0, 2008, "Un lapin géant et paisible se venge des trois rongeurs qui le tourmentent."),
    ].enumerated().map { offset, episode in
        var item = video(episode.0, episode.1, type: "Episode", seconds: episode.2, subtitles: false,
                         overview: episode.4 + " Extrait, film libre du Blender Studio (CC BY).", year: episode.3,
                         genres: ["Animation"], people: [])
        item.seriesId = "shorts"; item.seriesName = series.name; item.seasonId = season.id
        item.parentIndexNumber = 1; item.indexNumber = offset + 1; item.parentBackdropItemId = "shorts"
        return item
    }

    static let all = movies + [series, season] + episodes
}

/// Le faux serveur. Les lectures, favoris et « vu » sont gardés en mémoire le temps de la session.
nonisolated final class DemoServer: URLProtocol {
    private static let userData = Mutex<[String: UserData]>([:])

    override class func canInit(with request: URLRequest) -> Bool { request.url.map(Demo.isDemo) ?? false }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { ($0.name, $0.value ?? "") } ?? [],
                               uniquingKeysWith: { $1 })
        let (status, body) = Self.respond(request.httpMethod ?? "GET", url.path().split(separator: "/").map(String.init), query, Self.body(of: request))
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                              headerFields: ["Content-Type": "application/json"])!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession passe le corps en flux, pas dans `httpBody`.
    private static func body(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
            stream.close()
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    static func respond(_ method: String, _ path: [String], _ query: [String: String], _ body: [String: Any]) -> (Int, Data) {
        func json(_ object: Any) -> (Int, Data) { (200, try! JSONSerialization.data(withJSONObject: object)) }
        func encode<T: Encodable>(_ value: T) -> (Int, Data) { (200, try! JSONEncoder().encode(value)) }
        func list(_ items: [Item]) -> (Int, Data) {
            (200, Data(#"{"Items":"#.utf8) + (try! JSONEncoder().encode(items.map(withUserData))) + Data("}".utf8))
        }
        let user = ["Id": "demo", "Name": "Démo"]
        let notFound = (404, Data())

        // Le chemin en trois segments au plus, pour un `switch` par motifs.
        let part = { (index: Int) in path.indices.contains(index) ? path[index] : "" }
        switch (method, part(0), part(1), part(2)) {
        case ("POST", "Users", "AuthenticateByName", ""), ("POST", "Users", "AuthenticateWithQuickConnect", ""):
            return json(["AccessToken": "demo", "User": user])
        case (_, "QuickConnect", _, ""):
            return json(["Secret": "demo", "Code": "000000", "Authenticated": true])
        case ("GET", "System", "Ping", ""):
            return (200, Data(#""Jellyfin Server""#.utf8))
        case ("GET", "Users", "Me", ""):
            return json(["Id": "demo", "Name": "Démo", "Policy": ["IsAdministrator": false]])
        case ("GET", "UserViews", "", ""):
            return list(Demo.views)
        case ("GET", "UserItems", "Resume", ""):
            return list(Demo.all.filter { withUserData($0).progress != nil })
        case ("GET", "Shows", "NextUp", ""):
            return list(Array(Demo.episodes.filter { !withUserData($0).played }.prefix(1)))
        case ("GET", "Items", "Latest", ""):
            return encode((query["parentId"] == "series" ? [Demo.series] : Demo.movies).map(withUserData))
        case ("GET", "Items", "", ""):
            return list(search(query))
        case ("GET", "Items", let id, ""):
            // Le second compte de démo (`-debugCompanion`) en est ailleurs : « Reprendre où ? » s'affiche.
            if query["userId"] == "demo2", var item = Demo.all.first(where: { $0.id == id }) {
                var data = UserData()
                data.playbackPositionTicks = 2_400 * 10_000_000
                item.userData = data
                return encode(item)
            }
            return Demo.all.first { $0.id == id }.map { encode(withUserData($0)) } ?? notFound
        case ("GET", "Items", let id, "Similar"):
            let type = Demo.all.first { $0.id == id }?.type
            return list(Demo.all.filter { $0.id != id && $0.type == type })
        case ("GET", "Shows", _, "Seasons"):
            return list([Demo.season])
        case ("GET", "Shows", _, "Episodes"):
            let start = query["startItemId"]
            return list(Array(Demo.episodes.drop { start != nil && $0.id != start }))
        case ("GET", "MediaSegments", let id, ""):
            // Les épisodes de démo ont une intro (5–20 s) et un générique (dès 40 s), comme Intro Skipper.
            guard Demo.episodes.contains(where: { $0.id == id }) else { return json(["Items": []]) }
            return json(["Items": [["Type": "Intro", "StartTicks": 50_000_000, "EndTicks": 200_000_000],
                                   ["Type": "Outro", "StartTicks": 400_000_000, "EndTicks": 600_000_000]]])
        case (_, "UserPlayedItems", let id, ""):
            return encode(update(id, cascade: true) { $0.played = method == "POST"; $0.playbackPositionTicks = 0 })
        case ("POST", "UserItems", let id, "UserData"):
            let ticks = (body["PlaybackPositionTicks"] as? NSNumber)?.int64Value ?? 0
            return encode(update(id) { $0.playbackPositionTicks = ticks })
        case (_, "UserFavoriteItems", let id, ""):
            return encode(update(id) { $0.isFavorite = method == "POST" })
        case ("POST", "Sessions", "Playing", let event) where event == "Progress" || event == "Stopped":
            guard let id = body["ItemId"] as? String, let ticks = (body["PositionTicks"] as? NSNumber)?.int64Value,
                  let item = Demo.all.first(where: { $0.id == id }) else { return (204, Data()) }
            // Comme Jellyfin : vu au-delà de 90 %, la position repart à zéro.
            let finished = Double(ticks) > 0.9 * Double(item.runTimeTicks ?? .max)
            _ = update(id) { data in
                if finished { data.played = true; data.playbackPositionTicks = 0 } else if ticks > 0 { data.playbackPositionTicks = ticks }
            }
            return (204, Data())
        case ("POST", "Sessions", _, ""), ("POST", "Sessions", "Playing", ""):
            return (204, Data())
        default:
            return notFound
        }
    }

    /// `/Items` : les filtres dont se sert l'app.
    private static func search(_ query: [String: String]) -> [Item] {
        var items = Demo.movies + [Demo.series] + Demo.episodes
        if let types = query["includeItemTypes"]?.split(separator: ",").map(String.init), !types.isEmpty {
            items = items.filter { types.contains($0.type ?? "") }
        }
        switch query["parentId"] {
        case "films"?: items = Demo.movies
        case "series"?: items = [Demo.series]
        case "shorts"?: items = [Demo.season]
        case "shorts-s1"?: items = Demo.episodes
        default: break
        }
        if let text = query["searchTerm"]?.lowercased(), !text.isEmpty {
            items = items.filter { ($0.name ?? "").lowercased().contains(text) }
        }
        if let person = query["personIds"] { items = items.filter { $0.people?.contains { $0.id == person } == true } }
        if let ids = query["ids"]?.split(separator: ",").map(String.init) { items = items.filter { ids.contains($0.id) } }
        if query["isPlayed"] == "false" { items = items.filter { !withUserData($0).played } }
        if query["filters"]?.contains("IsFavorite") == true || query["isFavorite"] == "true" {
            items = items.filter { withUserData($0).userData?.isFavorite == true }
        }
        // Le premier critère seulement ; « Ajout récent » suit l'ordre du catalogue.
        // ponytail: pas de note dans le catalogue, « Note » garde l'ordre du catalogue.
        switch query["sortBy"]?.split(separator: ",").first {
        case "SortName"?: items.sort { ($0.name ?? "") < ($1.name ?? "") }
        case "ProductionYear"?: items.sort { ($0.productionYear ?? 0) < ($1.productionYear ?? 0) }
        default: break
        }
        if query["sortOrder"] == "Descending" { items.reverse() }
        return Array(items.prefix(query["limit"].flatMap(Int.init) ?? .max))
    }

    private static func withUserData(_ item: Item) -> Item {
        var item = item
        let saved = userData.withLock { $0 }
        if item.type == "Series" || item.type == "Season" {
            let unplayed = Demo.episodes.filter { saved[$0.id]?.played != true }.count
            item.userData = UserData(played: unplayed == 0, isFavorite: saved[item.id]?.isFavorite, unplayedItemCount: unplayed)
        } else {
            item.userData = saved[item.id] ?? UserData()
        }
        return item
    }

    /// `cascade` : une série ou une saison marquée vue marque ses épisodes.
    private static func update(_ id: String, cascade: Bool = false, _ change: (inout UserData) -> Void) -> UserData {
        userData.withLock { saved in
            let ids = cascade && (id == "shorts" || id == "shorts-s1") ? [id] + Demo.episodes.map(\.id) : [id]
            for id in ids { change(&saved[id, default: UserData()]) }
            return saved[id]!
        }
    }
}
