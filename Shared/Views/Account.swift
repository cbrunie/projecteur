import SwiftUI

/// Les onglets, communs à toutes les plateformes : barre latérale sur iPad et Mac,
/// barre du haut sur Apple TV.
struct RootView: View {
    @State private var session = Session.shared
    /// `-debugTab discover` : l'onglet de départ, pour les captures.
    @State private var tab = UserDefaults.standard.string(forKey: "debugTab") ?? "home"
    @State private var homePath = NavigationPath()

    var body: some View {
        Group {
            if let jellyfin = session.jellyfin {
                TabView(selection: $tab) {
                    Tab("Accueil", systemImage: "house", value: "home") { Browser(path: $homePath) { HomeView() } }
                    #if os(tvOS)
                    Tab("Films", systemImage: "film", value: "movies") { Browser { LibraryView(type: "Movie", title: "Films") } }
                    Tab("Séries", systemImage: "tv", value: "shows") { Browser { LibraryView(type: "Series", title: "Séries") } }
                    #else
                    // Cinq onglets au plus sur iPhone, sinon iOS en cache derrière « Autre ».
                    Tab("Bibliothèque", systemImage: "square.stack", value: "library") { Browser { LibraryTabs() } }
                    #endif
                    if session.seerr != nil {
                        Tab("Découvrir", systemImage: "sparkles", value: "discover") { Browser { DiscoverView() } }
                    }
                    #if !os(tvOS)
                    Tab("Téléchargements", systemImage: "arrow.down.circle", value: "downloads") { NavigationStack { DownloadsView() } }
                    #else
                    Tab("Réglages", systemImage: "gearshape", value: "settings") { NavigationStack { SettingsView() } }
                    #endif
                    Tab(value: "search", role: .search) { Browser { SearchView() } }
                }
                .tabViewStyle(.sidebarAdaptable)
                .id(session.current?.id)
                .environment(\.jellyfin, jellyfin)
                .environment(\.seerr, session.seerr)
                .onOpenURL { open($0, with: jellyfin) }
                #if DEBUG
                // `-openURL projecteur://…` : un lien au lancement, sans la confirmation du simulateur.
                .task { if let link = UserDefaults.standard.string(forKey: "openURL").flatMap(URL.init(string:)) { open(link, with: jellyfin) } }
                .task {
                    if let password = UserDefaults.standard.string(forKey: "debugSeerrPassword") {
                        try? await session.connectSeerr(password: password)
                    }
                }
                #if !os(tvOS)
                .task {
                    if let id = UserDefaults.standard.string(forKey: "debugDownload"), let item = try? await jellyfin.item(id) {
                        await Downloads.shared.start(item, with: jellyfin)
                    }
                }
                #endif
                #endif
            } else {
                LoginView()
            }
        }
        .environment(session)
        .preferredColorScheme(.dark)
    }
}

extension RootView {
    /// `projecteur://item/<id>` ouvre la fiche, `projecteur://play/<id>` lance la lecture
    /// (Top Shelf de l'Apple TV, raccourcis).
    private func open(_ url: URL, with jellyfin: Jellyfin) {
        guard url.scheme == "projecteur", let id = url.pathComponents.last, id != "/" else { return }
        Task {
            guard let item = try? await jellyfin.item(id) else { return }
            if url.host() == "play" {
                PlayerController.play(item, with: jellyfin)
            } else {
                tab = "home"
                homePath.append(item)
            }
        }
    }
}

struct LoginView: View {
    @Environment(Session.self) private var session
    @State private var username = ""
    @State private var password = ""
    @State private var code: String?
    @State private var busy = false
    @State private var error: String?
    @State private var quickConnect: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var session = session
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "play.tv.fill").font(.system(size: 64)).foregroundStyle(.tint)
                Text("Projecteur").font(.largeTitle.bold())
                Text("Connectez-vous à votre serveur Jellyfin.").foregroundStyle(.secondary)
                VStack(spacing: 12) {
                    TextField("Serveur (http://192.168.1.10:8096)", text: $session.server)
                        .textContentType(.URL)
                        #if !os(tvOS)
                        .keyboardType(.URL)
                        #endif
                    TextField("Utilisateur", text: $username).textContentType(.username)
                    SecureField("Mot de passe", text: $password).textContentType(.password)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #if !os(tvOS)
                .textFieldStyle(.roundedBorder)
                #endif
                Button {
                    run { try await session.login(username: username, password: password) }
                } label: {
                    Text("Se connecter").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(busy || username.isEmpty)
                if let code {
                    VStack(spacing: 6) {
                        Text("Dans Jellyfin, ouvrez Réglages › Quick Connect et saisissez").foregroundStyle(.secondary)
                        Text(code).font(.system(size: 48, weight: .bold, design: .monospaced))
                    }
                } else {
                    Button("Quick Connect") {
                        quickConnect = Task { await runAsync { try await session.quickConnect { code = $0 } }; code = nil }
                    }
                    .buttonStyle(.glass)
                    .disabled(busy)
                }
                if let error { Text(error).foregroundStyle(.red).multilineTextAlignment(.center) }
            }
            .frame(maxWidth: 560)
            .padding(Metrics.margin)
            .frame(maxWidth: .infinity)
        }
        .onDisappear { quickConnect?.cancel() }
        // Ajouté depuis les réglages : la feuille se ferme une fois connecté.
        .onChange(of: session.current) { dismiss() }
    }

    private func run(_ action: @escaping () async throws -> Void) { Task { await runAsync(action) } }

    private func runAsync(_ action: () async throws -> Void) async {
        busy = true
        error = nil
        do { try await action() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        busy = false
    }
}

struct SettingsView: View {
    @Environment(Session.self) private var session
    @State private var seerrPassword = ""
    @State private var seerrError: String?
    @State private var busy = false
    @State private var adding = false

    var body: some View {
        @Bindable var session = session
        Form {
            Section("Comptes") {
                ForEach(session.accounts) { account in
                    Button { session.use(account) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(account.userName)
                                Text(account.server).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if account == session.current { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .contextMenu {
                        Button("Se déconnecter", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            Task { await session.remove(account) }
                        }
                    }
                    #if !os(tvOS)
                    .swipeActions {
                        Button("Se déconnecter", role: .destructive) { Task { await session.remove(account) } }
                    }
                    #endif
                }
                Button("Ajouter un compte ou un serveur", systemImage: "plus") { adding = true }
                if let current = session.current {
                    Button("Se déconnecter de \(current.userName)", role: .destructive) { Task { await session.remove(current) } }
                }
            }
            Section {
                if session.seerr != nil {
                    LabeledContent("Serveur", value: session.seerrServer)
                    Button("Déconnecter Seerr", role: .destructive) { Task { await session.disconnectSeerr() } }
                } else {
                    TextField("Adresse (http://192.168.1.10:5055)", text: $session.seerrServer)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Mot de passe Jellyfin", text: $seerrPassword)
                    Button("Connecter Seerr") {
                        Task {
                            busy = true
                            do { try await session.connectSeerr(password: seerrPassword); seerrPassword = "" }
                            catch { seerrError = error.localizedDescription }
                            busy = false
                        }
                    }
                    .disabled(busy)
                    if let seerrError { Text(seerrError).foregroundStyle(.red) }
                }
            } header: {
                Text("Jellyseerr / Overseerr")
            } footer: {
                Text("Avec votre compte Jellyfin : vos demandes sont à votre nom.")
            }
        }
        .navigationTitle("Réglages")
        .sheet(isPresented: $adding) { LoginView() }
    }
}
