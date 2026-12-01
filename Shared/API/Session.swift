import Foundation
import Observation
import Security
import SwiftUI

/// Un compte sur un serveur. Le jeton est dans le trousseau, sous `id`.
struct Account: Codable, Hashable, Identifiable {
    let server: String
    let userId: String
    let userName: String
    var id: String { userId + "@" + server }
}

/// Les comptes connus et celui en cours. Le compte courant est aussi publié dans le groupe
/// d'apps, pour le Top Shelf de l'Apple TV.
@Observable
final class Session {
    static let shared = Session()
    static let group = "group.fr.cbrunie.projecteur"
    static let groupDefaults = UserDefaults(suiteName: group)

    private(set) var accounts: [Account] = []
    private(set) var current: Account?
    private(set) var jellyfin: Jellyfin?
    private(set) var seerr: Seerr?
    /// Les comptes qui regardent avec le compte en cours (« Ensemble », Apple TV) : la lecture
    /// enregistre aussi leur progression et leur « vu ». Le temps d'une séance, jamais gardé.
    var companions: [Account] = []

    /// Chacun avec son client Jellyfin, à son jeton.
    var companionClients: [(account: Account, jellyfin: Jellyfin)] {
        companions.compactMap { account in
            #if DEBUG
            let token = Keychain.token(for: account.id) ?? debugToken
            #else
            let token = Keychain.token(for: account.id)
            #endif
            guard let url = URL(string: account.server), let token else { return nil }
            return (account, Jellyfin(server: url, token: token, userId: account.userId))
        }
    }
    /// Le champ Serveur de l'écran de connexion.
    /// Les serveurs, les mêmes pour tous les comptes (Comptes › Serveurs).
    var server = UserDefaults.standard.string(forKey: "server") ?? "http://" {
        didSet { UserDefaults.standard.set(server, forKey: "server") }
    }
    var seerrServer = UserDefaults.standard.string(forKey: "seerr") ?? "http://" {
        didSet { UserDefaults.standard.set(seerrServer, forKey: "seerr") }
    }

    var userName: String { current?.userName ?? "" }

    init() {
        if let data = UserDefaults.standard.data(forKey: "accounts"),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        }
        #if DEBUG
        // Pour le simulateur (non signé, sans trousseau) : `-debugToken … -userId … -userName … -server …`.
        if let token = UserDefaults.standard.string(forKey: "debugToken"),
           let user = UserDefaults.standard.string(forKey: "userId") {
            let account = Account(server: server, userId: user, userName: UserDefaults.standard.string(forKey: "userName") ?? "")
            if !accounts.contains(account) { accounts.append(account) }
            debugToken = token
            use(account)
            // `-debugCompanion Léa` : « Ensemble » avec un second compte de démo (userId demo2).
            if let name = UserDefaults.standard.string(forKey: "debugCompanion") {
                companions = [Account(server: server, userId: "demo2", userName: name)]
            }
        }
        #endif
        // Avant : une seule connexion Seerr, celle du compte en cours ; elle devient la sienne.
        if UserDefaults.standard.bool(forKey: "seerrOn"), let id = UserDefaults.standard.string(forKey: "currentAccount") {
            if let cookie = seerrCookie() { Keychain.set(cookie, for: Self.seerrKey(id)) }
            UserDefaults.standard.removeObject(forKey: "seerrOn")
        }
        if current == nil, let id = UserDefaults.standard.string(forKey: "currentAccount"),
           let account = accounts.first(where: { $0.id == id }) {
            use(account)
        }
    }

    #if DEBUG
    private var debugToken: String?
    #endif

    func use(_ account: Account) {
        #if DEBUG
        let token = debugToken ?? Keychain.token(for: account.id)
        #else
        let token = Keychain.token(for: account.id)
        #endif
        guard let url = URL(string: account.server), let token else { return }
        companions = []
        current = account
        jellyfin = Jellyfin(server: url, token: token, userId: account.userId)
        UserDefaults.standard.set(account.id, forKey: "currentAccount")
        Self.groupDefaults?.set(["server": account.server, "userId": account.userId, "account": account.id], forKey: "current")
        restoreSeerr()
    }

    private func serverURL() throws -> URL {
        var text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased() == "demo" { return Demo.server }
        guard let url = URL(string: text), url.host() != nil else { throw URLError(.badURL) }
        return url
    }

    func login(username: String, password: String) async throws {
        let url = try serverURL()
        add(url, try await Jellyfin(server: url).authenticate(username: username, password: password))
        await seerrFromServer()
        // Les mêmes identifiants pour Seerr, s'il est renseigné : une seule saisie pour les deux.
        if let current, seerrURL != nil { try? await connectSeerr(current, password: password) }
    }

    /// Affiche le code via `show`, attend que l'utilisateur l'approuve depuis un autre appareil.
    func quickConnect(show: (String) -> Void) async throws {
        let url = try serverURL()
        let client = Jellyfin(server: url)
        let start = try await client.quickConnectInitiate()
        show(start.code)
        while try await !client.quickConnectState(start.secret).authenticated {
            try await Task.sleep(for: .seconds(2))
        }
        add(url, try await client.quickConnectAuthenticate(start.secret))
        await seerrFromServer()
    }

    /// Sans adresse Seerr saisie, celle que le serveur annonce (plugin JellyTV). Jamais imposée : une
    /// adresse déjà réglée est gardée, et on peut toujours la changer dans Réglages › Serveurs.
    private func seerrFromServer() async {
        guard seerrURL == nil, let found = await jellyfin?.seerrFromServer() else { return }
        seerrServer = found
        restoreSeerr()
    }

    private func add(_ url: URL, _ auth: AuthResult) {
        UserDefaults.standard.set(url.absoluteString, forKey: "server")
        let account = Account(server: url.absoluteString, userId: auth.user.id, userName: auth.user.name)
        Keychain.set(auth.accessToken, for: account.id)
        accounts.removeAll { $0 == account }
        accounts.append(account)
        saveAccounts()
        #if DEBUG
        debugToken = nil
        #endif
        use(account)
    }

    /// Déconnecte un compte ; si c'était le courant, passe au suivant ou revient à la connexion.
    func remove(_ account: Account) async {
        if account == current {
            _ = try? await jellyfin?.data("POST", "Sessions/Logout")
            current = nil
            jellyfin = nil
            UserDefaults.standard.removeObject(forKey: "currentAccount")
            Self.groupDefaults?.removeObject(forKey: "current")
        }
        Keychain.set(nil, for: account.id)
        Keychain.set(nil, for: Self.seerrKey(account.id))
        try? FileManager.default.removeItem(at: Jellyfin.responses)
        accounts.removeAll { $0 == account }
        saveAccounts()
        if current == nil, let next = accounts.first { use(next) }
    }

    private func saveAccounts() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: "accounts")
    }

    // MARK: Seerr, un compte par utilisateur
    // Seerr retient l'utilisateur par son cookie `connect.sid`. Chaque compte garde le sien dans le
    // trousseau ; changer de compte remet le sien en place : les demandes sont à son nom.

    private static func seerrKey(_ id: String) -> String { "seerr:" + id }

    private var seerrURL: URL? {
        var text = seerrServer.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host() != nil else { return nil }
        return url
    }

    private func seerrCookie() -> String? {
        seerrURL.flatMap { HTTPCookieStorage.shared.cookies(for: $0)?.first { $0.name == "connect.sid" }?.value }
    }

    private func clearSeerrCookies() {
        guard let url = seerrURL else { return }
        for cookie in HTTPCookieStorage.shared.cookies(for: url) ?? [] { HTTPCookieStorage.shared.deleteCookie(cookie) }
    }

    /// Le cookie du compte en cours, s'il en a un ; sinon pas de Seerr.
    private func restoreSeerr() {
        clearSeerrCookies()
        guard let url = seerrURL, let current, let value = Keychain.token(for: Self.seerrKey(current.id)),
              let cookie = HTTPCookie(properties: [.name: "connect.sid", .value: value, .domain: url.host() ?? "", .path: "/"])
        else { return seerr = nil }
        HTTPCookieStorage.shared.setCookie(cookie)
        seerr = Seerr(server: url)
    }

    /// Le trousseau n'est pas observé : ce compteur fait redessiner les vues qui demandent `hasSeerr`.
    private var seerrVersion = 0

    var hasSeerrServer: Bool { seerrURL != nil }

    func hasSeerr(_ account: Account) -> Bool {
        _ = seerrVersion
        return Keychain.token(for: Self.seerrKey(account.id)) != nil
    }

    /// Connecte Seerr pour un compte, avec son mot de passe Jellyfin, puis revient au compte en cours.
    func connectSeerr(_ account: Account, password: String) async throws {
        guard let url = seerrURL else { throw URLError(.badURL) }
        clearSeerrCookies()
        defer { restoreSeerr() }
        try await Seerr(server: url).login(username: account.userName, password: password)
        guard let cookie = seerrCookie() else { throw URLError(.userAuthenticationRequired) }
        Keychain.set(cookie, for: Self.seerrKey(account.id))
        UserDefaults.standard.set(url.absoluteString, forKey: "seerr")
        seerrVersion += 1
    }

    func disconnectSeerr(_ account: Account) async {
        if account == current { await seerr?.logout() }
        Keychain.set(nil, for: Self.seerrKey(account.id))
        seerrVersion += 1
        restoreSeerr()
    }
}

/// Les jetons Jellyfin, un par compte. Sur Apple TV ils sont dans le groupe d'apps,
/// lisibles par l'extension Top Shelf.
enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "fr.cbrunie.projecteur",
            kSecAttrAccount: account,
        ]
        #if os(tvOS)
        query[kSecAttrAccessGroup] = Session.group
        #endif
        return query
    }

    static func token(for account: String) -> String? {
        var result: AnyObject?
        var lookup = query(account)
        lookup[kSecReturnData] = true
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return fallback[account] }
        return String(decoding: data, as: UTF8.self)
    }

    static func set(_ token: String?, for account: String) {
        SecItemDelete(query(account) as CFDictionary)
        fallback[account] = nil
        guard let token else { return }
        var item = query(account)
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(item as CFDictionary, nil) == errSecMissingEntitlement { fallback[account] = token }
    }

    #if DEBUG && targetEnvironment(macCatalyst)
    /// ponytail: comme Platine, une app Mac signée sans équipe n'a pas droit au trousseau (-34018) :
    /// en debug seulement, les jetons vont dans un fichier 0600. Disparaît dès qu'une équipe signe.
    private static var fallback: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))) ?? [:] }
        set {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: try? JSONEncoder().encode(newValue),
                                           attributes: [.posixPermissions: 0o600])
        }
    }

    private static let file = URL.applicationSupportDirectory.appending(path: "Projecteur/tokens")
    #else
    private static var fallback: [String: String] { get { [:] } set {} }
    #endif
}

extension EnvironmentValues {
    @Entry var jellyfin = Jellyfin(server: URL(string: "http://localhost")!)
    @Entry var seerr: Seerr?
}
