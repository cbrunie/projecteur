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
    /// Le champ Serveur de l'écran de connexion.
    var server = UserDefaults.standard.string(forKey: "server") ?? "http://"
    var seerrServer = UserDefaults.standard.string(forKey: "seerr") ?? "http://"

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
        }
        #endif
        if current == nil, let id = UserDefaults.standard.string(forKey: "currentAccount"),
           let account = accounts.first(where: { $0.id == id }) {
            use(account)
        }
        if let url = URL(string: seerrServer), UserDefaults.standard.bool(forKey: "seerrOn") { seerr = Seerr(server: url) }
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
        current = account
        jellyfin = Jellyfin(server: url, token: token, userId: account.userId)
        UserDefaults.standard.set(account.id, forKey: "currentAccount")
        Self.groupDefaults?.set(["server": account.server, "userId": account.userId, "account": account.id], forKey: "current")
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
        try? FileManager.default.removeItem(at: Jellyfin.responses)
        accounts.removeAll { $0 == account }
        saveAccounts()
        if current == nil, let next = accounts.first { use(next) }
    }

    private func saveAccounts() {
        UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: "accounts")
    }

    func connectSeerr(password: String) async throws {
        var text = seerrServer.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host() != nil else { throw URLError(.badURL) }
        let client = Seerr(server: url)
        try await client.login(username: userName, password: password)
        seerrServer = text
        UserDefaults.standard.set(text, forKey: "seerr")
        UserDefaults.standard.set(true, forKey: "seerrOn")
        seerr = client
    }

    func disconnectSeerr() async {
        await seerr?.logout()
        UserDefaults.standard.set(false, forKey: "seerrOn")
        seerr = nil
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
