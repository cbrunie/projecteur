import SwiftUI

/// Les onglets, communs à toutes les plateformes : barre latérale sur iPad et Mac,
/// barre latérale sur toute la hauteur sur Apple TV, comme JellyTV.
struct RootView: View {
    @State private var session = Session.shared
    /// `-debugTab discover` : l'onglet de départ, pour les captures.
    @State private var tab = UserDefaults.standard.string(forKey: "debugTab") ?? "home"
    @State private var homePath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var discoverPath = NavigationPath()

    var body: some View {
        Group {
            if let jellyfin = session.jellyfin {
                navigation
                .id(session.current?.id)
                .environment(\.jellyfin, jellyfin)
                .environment(\.seerr, session.seerr)
                .onOpenURL { open($0, with: jellyfin) }
                #if !os(tvOS)
                // Hors ligne, ou le serveur hors d'atteinte : droit aux téléchargements.
                .task(id: session.current?.id) {
                    guard await !jellyfin.isReachable() else { return }
                    if Metrics.wide { tab = "downloads"; return }
                    tab = "home"
                    homePath = NavigationPath([DownloadsRoute()])
                }
                #endif
                #if DEBUG
                #if !os(tvOS)
                .task { await DebugScroll.run() }
                #if targetEnvironment(macCatalyst)
                // `-windowSize 1440x900` : la fenêtre à la taille des captures du Mac App Store.
                .task {
                    let parts = UserDefaults.standard.string(forKey: "windowSize")?.split(separator: "x").compactMap { Double($0) } ?? []
                    guard parts.count == 2 else { return }
                    // Au premier plan, une fois la fenêtre ouverte : une fenêtre inactive grise ses boutons sur la capture.
                    try? await Task.sleep(for: .seconds(4))
                    let app = (NSClassFromString("NSApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject
                    app?.perform(NSSelectorFromString("activateIgnoringOtherApps:"), with: true)
                    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                        scene.sizeRestrictions?.minimumSize = CGSize(width: parts[0], height: parts[1])
                        scene.sizeRestrictions?.maximumSize = CGSize(width: parts[0], height: parts[1])
                    }
                }
                #endif
                // `-debugLibrary Movie` (ou `Series`) : la page Films ou Séries de la bibliothèque.
                .task {
                    if let type = UserDefaults.standard.string(forKey: "debugLibrary") {
                        if Metrics.wide { tab = type == "Movie" ? "movies" : "shows"; return }
                        tab = "library"
                        libraryPath = NavigationPath([LibraryRoute(type: type)])
                    }
                }
                #endif
                // `-debugOpenLatest Movie` (ou `Series`) : la fiche du dernier ajouté ;
                // `-debugOpenTrending YES` : celle de la première tendance de Seerr.
                .task {
                    if let type = UserDefaults.standard.string(forKey: "debugOpenLatest"),
                       let latest = try? await jellyfin.items(["includeItemTypes": type, "sortBy": "DateCreated",
                                                               "sortOrder": "Descending", "limit": "1"]).first {
                        tab = "home"
                        homePath.append(latest)
                    }
                    // `-debugOpenPerson YES` : le premier acteur du dernier film ajouté.
                    if UserDefaults.standard.bool(forKey: "debugOpenPerson"),
                       let latest = try? await jellyfin.items(["includeItemTypes": "Movie", "sortBy": "DateCreated",
                                                               "sortOrder": "Descending", "limit": "1"]).first,
                       let actor = try? await jellyfin.item(latest.id).people?.first(where: { $0.type == "Actor" }) {
                        tab = "home"
                        homePath.append(Item(id: actor.id, name: actor.name, type: "Person"))
                    }
                    // `-debugOpenTMDBPerson 6193` : une personne du catalogue, par son identifiant TMDB.
                    let tmdbPerson = UserDefaults.standard.integer(forKey: "debugOpenTMDBPerson")
                    if tmdbPerson > 0 {
                        tab = "discover"
                        discoverPath.append(PersonRoute(tmdb: tmdbPerson, name: ""))
                    }
                    // `-debugRequests YES` : mes demandes Seerr.
                    if UserDefaults.standard.bool(forKey: "debugRequests") {
                        tab = "discover"
                        discoverPath.append(RequestsRoute())
                    }
                    if UserDefaults.standard.bool(forKey: "debugOpenTrending"),
                       let first = try? await session.seerr?.discover("trending").media.first {
                        tab = "discover"
                        discoverPath.append(first)
                    }
                }
                // `-openURL projecteur://…` : un lien au lancement, sans la confirmation du simulateur.
                .task { if let link = UserDefaults.standard.string(forKey: "openURL").flatMap(URL.init(string:)) { open(link, with: jellyfin) } }
                .task {
                    if let password = UserDefaults.standard.string(forKey: "debugSeerrPassword") {
                        if let current = session.current { try? await session.connectSeerr(current, password: password) }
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
        #if !os(tvOS)
        // Sur Apple TV, la teinte colorerait le texte des lignes, illisible sur le blanc du focus :
        // la marque y est posée là où elle sert, pas partout.
        .tint(.brand)
        #endif
        .preferredColorScheme(.dark)
    }
    /// Les onglets sur iPhone ; la barre latérale sur iPad, Mac et Apple TV.
    @ViewBuilder private var navigation: some View {
        #if !os(tvOS)
        if Metrics.wide {
            SidebarRoot(page: $tab, homePath: $homePath, discoverPath: $discoverPath)
        } else {
            tabs
        }
        #else
        TVRoot(page: $tab, homePath: $homePath, discoverPath: $discoverPath)
        #endif
    }

    #if !os(tvOS)
    /// L'iPhone.
    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Accueil", systemImage: "house", value: "home") { Browser(path: $homePath) { HomeView() } }
            if session.seerr != nil {
                Tab("Découvrir", systemImage: "sparkles", value: "discover") { Browser(path: $discoverPath) { DiscoverView() } }
            }
            // Les téléchargements sont dans la bibliothèque : cinq onglets au plus sur iPhone.
            Tab("Bibliothèque", systemImage: "square.stack", value: "library") { Browser(path: $libraryPath) { LibraryHome() } }
            Tab(value: "search", role: .search) { Browser { SearchView() } }
        }
        .tabViewStyle(.sidebarAdaptable)
        // Une vidéo en PiP : la mini-barre dans la navigation, comme le mini-lecteur de Platine.
        .modifier(MiniPlayerAccessory())
    }
    #endif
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
        GeometryReader { geometry in
            // Sur iPad, Mac et Apple TV, le formulaire garde une largeur de téléphone.
            let side = min(geometry.size.width, 560) * 1.25
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 6) {
                        Text("Projecteur").font(.display(48, relativeTo: .largeTitle))
                        Text("Ton projecteur pour Jellyfin").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 10)

                    VStack(spacing: 0) {
                        // Ajouter un compte : le serveur est déjà dans Comptes › Serveurs, restent les identifiants.
                        if session.current == nil {
                            field("server.rack") {
                                TextField("Serveur (http://192.168.1.10:8096)", text: $session.server)
                                    .textContentType(.URL)
                                    #if !os(tvOS)
                                    .keyboardType(.URL)
                                    #endif
                            }
                            separator
                        }
                        field("person.fill") {
                            TextField("Utilisateur", text: $username).textContentType(.username)
                        }
                        separator
                        field("lock.fill") {
                            SecureField("Mot de passe", text: $password)
                                .textContentType(.password)
                                .onSubmit(signIn)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #if !os(tvOS)
                    // Sur Apple TV, les champs ont déjà leur propre fond sous le focus.
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                    #endif

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.yellow)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button(action: signIn) {
                        Group {
                            if busy && code == nil {
                                ProgressView().tint(Color.brandContent)
                            } else {
                                Text("Lancer la séance").font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color.brand)
                    .foregroundStyle(Color.brandContent)
                    .controlSize(.large)
                    .disabled(busy)

                    if let code {
                        VStack(spacing: 6) {
                            Text("Dans Jellyfin, ouvrez Réglages › Quick Connect et saisissez")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Text(code).font(.display(44, relativeTo: .largeTitle)).tracking(6).foregroundStyle(Color.brand)
                            Button("Annuler") { quickConnect?.cancel() }.font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.top, 6)
                    } else {
                        Button("Quick Connect", systemImage: "qrcode") {
                            quickConnect = Task { await runAsync { try await session.quickConnect { code = $0 } }; code = nil }
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .disabled(busy)
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 560)
                // Le titre tombe dans le faisceau, comme le triangle de l'icône.
                .padding(.top, side * 0.5)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            #if !os(tvOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [.base300, .base100], startPoint: .topTrailing, endPoint: .bottomLeading)
                ProjectorBeam().allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
        .onDisappear { quickConnect?.cancel() }
        // Ajouté depuis les réglages : la feuille se ferme une fois connecté.
        .onChange(of: session.current) { dismiss() }
    }

    private func field(_ symbol: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).foregroundStyle(Color.brand).frame(width: 22)
            content()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var separator: some View {
        #if !os(tvOS)
        Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 54)
        #endif
    }

    private func signIn() {
        guard !username.isEmpty, !busy else { return }
        run { try await session.login(username: username, password: password) }
    }

    private func run(_ action: @escaping () async throws -> Void) { Task { await runAsync(action) } }

    private func runAsync(_ action: () async throws -> Void) async {
        busy = true
        error = nil
        do { try await action() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        busy = false
    }
}

/// Les comptes. Sur Apple TV, comme Films et Séries : la liste des comptes à gauche (et « Ajouter »),
/// le compte choisi à droite. Ailleurs, une liste dont chaque compte ouvre le sien.
struct SettingsView: View {
    @Environment(Session.self) private var session
    @State private var adding = false
    @State private var chosen: Account?
    @State private var showsServers = false

    var body: some View {
        content
            #if !os(tvOS)
            .navigationTitle("Comptes")
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(tvOS)
            // Une feuille de tvOS prend la taille de son contenu : le formulaire, sans taille propre, s'y écrase.
            .fullScreenCover(isPresented: $adding) { LoginView() }
            #else
            .sheet(isPresented: $adding) { LoginView() }
            #endif
            #if DEBUG
            // `-debugAddAccount YES` : la feuille d'ajout de compte, pour les captures.
            .task { if UserDefaults.standard.bool(forKey: "debugAddAccount") { adding = true } }
            #endif
    }

    @ViewBuilder private var content: some View {
        #if os(tvOS)
        FilterPage {
                Button { showsServers = true } label: {
                    FilterRow(title: "Serveurs", symbol: "server.rack") {}
                }
                Section {
                ForEach(session.accounts) { account in
                    Button { showsServers = false; chosen = account } label: {
                        FilterRow(title: account.userName, symbol: "person.crop.circle") {
                            if account == session.current { Image(systemName: "checkmark").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                Button { adding = true } label: { FilterRow(title: "Ajouter", symbol: "plus") {} }
                } header: {
                    FilterTitle("Comptes")
                }
            } content: {
            if showsServers || session.accounts.isEmpty {
                ServersForm()
            } else if let account = chosen ?? session.current {
                AccountForm(account: account).id(account.id)
            }
        }
        #else
        Form {
            ServersForm.fields
            Section {
                ForEach(session.accounts) { account in
                    NavigationLink { AccountForm(account: account).pageBackground() } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(account.userName)
                                Text(account.server).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if account == session.current { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                        }
                    }
                }
                Button("Ajouter un compte ou un serveur", systemImage: "plus") { adding = true }
            }
            .rowBackground()
        }
        #endif
    }
}

/// Les serveurs, les mêmes pour tous les comptes : un compte n'a plus qu'à donner son identifiant
/// et son mot de passe, valables pour Jellyfin et pour Seerr.
struct ServersForm: View {
    var body: some View {
        Form { Self.fields }
    }

    @MainActor @ViewBuilder static var fields: some View { Fields() }

    private struct Fields: View {
        @Environment(Session.self) private var session

        var body: some View {
            @Bindable var session = session
            Section {
                TextField("Jellyfin (http://192.168.1.10:8096)", text: $session.server)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Jellyseerr / Overseerr (http://192.168.1.10:5055)", text: $session.seerrServer)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                SectionTitle("Serveurs")
            } footer: {
                Text("Les mêmes pour tous les comptes : un compte ajouté donne une seule fois son identifiant et son mot de passe, valables pour les deux.")
            }
            .rowBackground()
        }
    }
}

/// Un compte : l'utiliser, son Seerr (Jellyseerr ou Overseerr, avec son mot de passe Jellyfin : ses
/// demandes sont à son nom), et le déconnecter.
struct AccountForm: View {
    let account: Account
    @Environment(Session.self) private var session
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Serveur", value: account.server)
                if account != session.current {
                    Button("Utiliser ce compte", systemImage: "arrow.right.circle") { session.use(account) }
                }
            } header: {
                SectionTitle(account.userName)
            }
            .rowBackground()

            Section {
                if session.hasSeerr(account) {
                    LabeledContent("Serveur", value: session.seerrServer)
                    Button("Déconnecter Seerr", role: .destructive) { Task { await session.disconnectSeerr(account) } }
                } else if !session.hasSeerrServer {
                    Text("Renseignez l'adresse de Seerr dans Serveurs.").foregroundStyle(.secondary)
                } else {
                    SecureField("Mot de passe Jellyfin", text: $password)
                    Button(busy ? "Connexion…" : "Connecter Seerr") {
                        busy = true
                        Task {
                            do { try await session.connectSeerr(account, password: password); password = ""; error = nil }
                            catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    }
                    .disabled(busy || password.isEmpty)
                    if let error { Text(error).foregroundStyle(.red) }
                }
            } header: {
                SectionTitle("Jellyseerr / Overseerr")
            } footer: {
                Text("Avec le compte Jellyfin : les demandes sont à son nom.")
            }
            .rowBackground()

            Section {
                Button("Se déconnecter", role: .destructive) { Task { await session.remove(account) } }
            }
            .rowBackground()
        }
        #if !os(tvOS)
        .navigationTitle(account.userName)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

extension Account {
    /// La photo Jellyfin du compte.
    var avatar: URL? {
        guard let server = URL(string: server) else { return nil }
        var components = URLComponents(url: server.appending(path: "UserImage"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "userId", value: userId)]
        return components?.url
    }
}

/// Un compte en médaillon : sa photo (ou son initiale, ou un symbole), son nom dessous. Sous le focus
/// de l'Apple TV, il grandit et s'entoure de blanc, comme JellyTV.
struct ProfileBubble: View {
    let name: String
    var avatar: URL? = nil
    var symbol: String? = nil
    var caption: String? = nil
    var current = false
    @Environment(\.isFocused) private var focused

    private var side: CGFloat { Metrics.wide ? 180 : 84 }

    var body: some View {
        VStack(spacing: Metrics.wide ? 20 : 8) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: side * 0.35, weight: .medium)).foregroundStyle(.secondary)
                } else {
                    LogoImage(url: avatar, maxPixels: 300) {
                        Text(String(name.prefix(1)).uppercased()).font(.system(size: side * 0.36, weight: .semibold))
                    }
                    .scaledToFill()
                }
            }
            .frame(width: side, height: side)
            .background(Color.base300)
            .clipShape(.circle)
            .overlay { Circle().strokeBorder(focused ? .white : current ? Color.brand : .clear, lineWidth: focused || current ? 5 : 0) }
            .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 20, y: 10)
            .scaleEffect(focused ? 1.12 : 1)
            VStack(spacing: 2) {
                Text(name).foregroundStyle(focused || current ? .primary : .secondary).lineLimit(1)
                if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(width: side + 20)
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// Sans plateau carré : le médaillon porte lui-même son focus.
struct BubbleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.contentShape(.rect) }
}

extension ButtonStyle where Self == BubbleButtonStyle {
    static var bubble: BubbleButtonStyle { BubbleButtonStyle() }
}

/// Le faisceau de l'icône : un halo de lumière chaude qui part du coin haut gauche et traverse
/// l'écran. Il vacille un peu, comme une lampe de projection ; immobile avec « Réduire les animations ».
struct ProjectorBeam: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            // Deux sinus de périodes sans rapport : un vacillement qui ne se répète pas à l'œil.
            let flicker = reduceMotion ? 1 : 0.9 + 0.05 * sin(time * 23) + 0.05 * sin(time * 7.3)
            Canvas { context, size in
                let reach = max(size.width, size.height * 0.7)
                let lens = CGPoint(x: size.width * 0.02, y: size.height * 0.02)
                var cone = Path()
                cone.move(to: lens)
                cone.addLine(to: CGPoint(x: lens.x + reach * 1.1, y: lens.y + reach * 0.35))
                cone.addLine(to: CGPoint(x: lens.x + reach * 0.45, y: lens.y + reach * 1.05))
                cone.closeSubpath()
                context.fill(cone, with: .radialGradient(
                    Gradient(colors: [Color.brand.opacity(0.75), Color.brand.opacity(0.3), Color.brand.opacity(0.06), .clear]),
                    center: lens, startRadius: 0, endRadius: reach * 1.05))
                // La lentille : un point blanc qui bave dans le chaud.
                let glow = reach * 0.14
                context.fill(Path(ellipseIn: CGRect(x: lens.x - glow, y: lens.y - glow, width: glow * 2, height: glow * 2)),
                             with: .radialGradient(Gradient(colors: [.white.opacity(0.9), Color.brand.opacity(0.5), .clear]),
                                                   center: lens, startRadius: 0, endRadius: glow))
            }
            .blur(radius: 10)
            .opacity(flicker)
        }
    }
}
