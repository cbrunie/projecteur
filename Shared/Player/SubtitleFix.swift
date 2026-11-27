import AVFoundation

/// Jellyfin écrit `X-TIMESTAMP-MAP=MPEGTS:900000` (10 s) en dur dans ses WebVTT, valeur prévue
/// pour des segments MPEG-TS. Nos segments fMP4 démarrent à 0 : sans correction, AVPlayer
/// affiche chaque sous-titre 10 s trop tard.
///
/// Les manifestes HLS passent donc par ce chargeur, qui demande les WebVTT sans cette
/// correspondance (`AddVttTimeMap=false`) : les horaires des sous-titres sont alors ceux du film.
/// Vidéo et WebVTT restent en HTTP direct — AVFoundation n'accepte pas de WebVTT servi par un
/// chargeur (mesuré : plus aucun sous-titre).
nonisolated final class SubtitleFix: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    static let shared = SubtitleFix()
    private static let prefix = "projecteur-"
    private let queue = DispatchQueue(label: "fr.cbrunie.projecteur.subtitles")

    /// L'asset à lire : même URL, schéma maison pour passer par le chargeur.
    static func asset(_ url: URL) -> AVURLAsset {
        let asset = AVURLAsset(url: wrap(url))
        asset.resourceLoader.setDelegate(shared, queue: shared.queue)
        return asset
    }

    private static func wrap(_ url: URL) -> URL {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.scheme = prefix + (components.scheme ?? "http")
        return components.url!
    }

    private static func unwrap(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme, scheme.hasPrefix(prefix) else { return nil }
        components.scheme = String(scheme.dropFirst(prefix.count))
        return components.url
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                                    shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let wrapped = loadingRequest.request.url, let url = Self.unwrap(wrapped) else { return false }
        URLSession.shared.dataTask(with: url) { data, response, error in
            guard let data, (response as? HTTPURLResponse)?.statusCode ?? 0 < 400 else {
                return loadingRequest.finishLoading(with: error ?? URLError(.badServerResponse))
            }
            let fixed = Self.rewrite(String(decoding: data, as: UTF8.self), base: url)
            loadingRequest.contentInformationRequest?.contentType = "public.m3u-playlist"
            loadingRequest.contentInformationRequest?.contentLength = Int64(fixed.utf8.count)
            loadingRequest.contentInformationRequest?.isByteRangeAccessSupported = false
            loadingRequest.dataRequest?.respond(with: Data(fixed.utf8))
            loadingRequest.finishLoading()
        }.resume()
        return true
    }

    /// Rend les URI absolues : manifestes de sous-titres par le chargeur, WebVTT sans décalage,
    /// tout le reste en HTTP direct.
    static func rewrite(_ playlist: String, base: URL) -> String {
        func absolute(_ uri: String) -> String {
            guard let url = URL(string: uri, relativeTo: base)?.absoluteURL else { return uri }
            if url.path.lowercased().hasSuffix(".vtt") {
                return url.absoluteString.replacingOccurrences(of: "AddVttTimeMap=true", with: "AddVttTimeMap=false")
            }
            return (url.path.contains("/Subtitles/") ? wrap(url) : url).absoluteString
        }
        return playlist.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if line.isEmpty { return "" }
            if !line.hasPrefix("#") { return absolute(String(line)) }
            guard let start = line.range(of: #"URI=""#), let end = line[start.upperBound...].firstIndex(of: "\"") else { return String(line) }
            return line[..<start.upperBound] + absolute(String(line[start.upperBound..<end])) + line[end...]
        }.joined(separator: "\n")
    }
}
