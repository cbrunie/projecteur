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
                    Tab("Téléchargements", systemImage: "arrow.down.circle", value: "downloads") { NavigationStack { DownloadsView().pageBackground() } }
                    #else
                    Tab("Réglages", systemImage: "gearshape", value: "settings") { NavigationStack { SettingsView().pageBackground() } }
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
        .tint(.brand)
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
        GeometryReader { geometry in
            // Sur iPad, Mac et Apple TV, le formulaire garde une largeur de téléphone.
            let side = min(geometry.size.width, 560) * 1.25
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 6) {
                        Text("Projecteur").font(.display(48, relativeTo: .largeTitle))
                        Text("Votre cinéma pour Jellyfin").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.bottom, 10)

                    VStack(spacing: 0) {
                        field("server.rack") {
                            TextField("Serveur (http://192.168.1.10:8096)", text: $session.server)
                                .textContentType(.URL)
                                #if !os(tvOS)
                                .keyboardType(.URL)
                                #endif
                        }
                        separator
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
                ProjectorHero().allowsHitTesting(false)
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

/// Le projecteur de l'écran de connexion, à la place du disque de Platine : un projecteur de cinéma
/// dans le coin haut gauche, ses deux bobines qui tournent, et le faisceau de l'icône qui vient
/// éclairer le titre. La lampe vacille un peu ; tout s'arrête avec « Réduire les animations ».
struct ProjectorHero: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            // Sur iPad et Mac, le projecteur garde une taille de téléphone.
            let unit = min(width, 520) * 0.36
            let origin = CGPoint(x: max(width * 0.06, 16), y: max(height * 0.06, 50))
            let lens = CGPoint(x: origin.x + unit * 1.02, y: origin.y + unit * 0.53)
            // Là où tombe le titre.
            let screen = CGPoint(x: width / 2, y: height * 0.4)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                // Deux sinus de périodes sans rapport : un vacillement qui ne se répète pas à l'œil.
                let flicker = reduceMotion ? 1 : 0.92 + 0.04 * sin(time * 23) + 0.04 * sin(time * 7.3)
                ZStack(alignment: .topLeading) {
                    beam(from: lens, to: screen, spread: unit * 1.1).opacity(flicker)
                    projector(unit, turn: time.truncatingRemainder(dividingBy: 6) / 6 * 360)
                        .offset(x: origin.x, y: origin.y)
                }
            }
        }
    }

    /// Un cône de lumière chaude, de la lentille jusqu'au titre, qui s'élargit et s'éteint.
    private func beam(from lens: CGPoint, to screen: CGPoint, spread: CGFloat) -> some View {
        Canvas { context, _ in
            let dx = screen.x - lens.x, dy = screen.y - lens.y
            let length = (dx * dx + dy * dy).squareRoot()
            // Perpendiculaire à l'axe du faisceau, pour ouvrir le cône des deux côtés.
            let nx = -dy / length, ny = dx / length
            let far = CGPoint(x: lens.x + dx * 1.35, y: lens.y + dy * 1.35)
            var cone = Path()
            cone.move(to: CGPoint(x: lens.x + nx * spread * 0.04, y: lens.y + ny * spread * 0.04))
            cone.addLine(to: CGPoint(x: far.x + nx * spread, y: far.y + ny * spread))
            cone.addLine(to: CGPoint(x: far.x - nx * spread, y: far.y - ny * spread))
            cone.addLine(to: CGPoint(x: lens.x - nx * spread * 0.04, y: lens.y - ny * spread * 0.04))
            cone.closeSubpath()
            context.fill(cone, with: .radialGradient(
                Gradient(colors: [Color.brand.opacity(0.7), Color.brand.opacity(0.32), Color.brand.opacity(0.1), .clear]),
                center: lens, startRadius: 0, endRadius: length * 1.35))
            // La lumière qui frappe le titre.
            let pool = spread * 0.9
            context.fill(Path(ellipseIn: CGRect(x: screen.x - pool, y: screen.y - pool * 0.6, width: pool * 2, height: pool * 1.2)),
                         with: .radialGradient(Gradient(colors: [Color.brand.opacity(0.18), .clear]),
                                               center: screen, startRadius: 0, endRadius: pool))
        }
        .blur(radius: 6)
    }

    /// Le projecteur, dessiné dans un carré de côté `unit` : deux bobines sur le boîtier, la lentille à droite.
    private func projector(_ unit: CGFloat, turn: Double) -> some View {
        ZStack(alignment: .topLeading) {
            reel(unit * 0.44, turn: turn).offset(x: unit * 0.02, y: 0)
            reel(unit * 0.38, turn: turn * 1.15).offset(x: unit * 0.46, y: unit * 0.05)
            // Le boîtier.
            RoundedRectangle(cornerRadius: unit * 0.07)
                .fill(LinearGradient(colors: [Color(hex: 0x2C2466), Color.base300], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: unit * 0.07).strokeBorder(.white.opacity(0.14), lineWidth: 1))
                .frame(width: unit * 0.84, height: unit * 0.4)
                .offset(y: unit * 0.34)
                .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
            // La lentille, et sa lumière.
            RoundedRectangle(cornerRadius: unit * 0.03)
                .fill(LinearGradient(colors: [Color(hex: 0x3A3178), Color(hex: 0x1F1A52)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: unit * 0.03).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .frame(width: unit * 0.2, height: unit * 0.18)
                .offset(x: unit * 0.82, y: unit * 0.44)
            Circle()
                .fill(RadialGradient(colors: [.white, Color.brand, Color.brand.opacity(0)], center: .center,
                                     startRadius: 0, endRadius: unit * 0.09))
                .frame(width: unit * 0.18, height: unit * 0.18)
                .offset(x: unit * 0.93, y: unit * 0.44)
        }
    }

    /// Une bobine vue de face : un flasque sombre percé de cinq fenêtres, le moyeu couleur faisceau.
    private func reel(_ size: CGFloat, turn: Double) -> some View {
        ZStack {
            Circle()
                .fill(Color(hex: 0x241E5A))
                .overlay {
                    ForEach(0 ..< 5, id: \.self) { index in
                        Circle()
                            .frame(width: size * 0.24, height: size * 0.24)
                            .offset(y: -size * 0.26)
                            .rotationEffect(.degrees(Double(index) * 72))
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
                .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            Circle().fill(Color.brand).frame(width: size * 0.16, height: size * 0.16)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(turn))
    }
}
