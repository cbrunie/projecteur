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
        .tint(.sage)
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
                        Text("Ton cinéma pour Jellyfin").font(.subheadline).foregroundStyle(.secondary)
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
                                ProgressView().tint(Color.base100)
                            } else {
                                Text("Lancer la séance").font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color.sage)
                    .foregroundStyle(Color.base100)
                    .controlSize(.large)
                    .disabled(busy)

                    if let code {
                        VStack(spacing: 6) {
                            Text("Dans Jellyfin, ouvre Réglages › Quick Connect et saisis")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Text(code).font(.display(44, relativeTo: .largeTitle)).tracking(6).foregroundStyle(Color.sage)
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
                .padding(.top, side * 0.62)
                .padding(.bottom, 40)
                .background(alignment: .top) {
                    // La bobine, coupée par le haut de l'écran, comme le disque de Platine.
                    FilmReel()
                        .frame(width: side, height: side)
                        .offset(y: -side * 0.38)
                        .frame(maxWidth: .infinity)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity)
            }
            #if !os(tvOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .scrollBounceBehavior(.basedOnSize)
        }
        .background {
            ZStack {
                Color.base100
                RadialGradient(colors: [Color.sage.opacity(0.18), .clear], center: .top, startRadius: 0, endRadius: 500)
            }
            .ignoresSafeArea()
        }
        .onDisappear { quickConnect?.cancel() }
        // Ajouté depuis les réglages : la feuille se ferme une fois connecté.
        .onChange(of: session.current) { dismiss() }
    }

    private func field(_ symbol: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).foregroundStyle(Color.sage).frame(width: 22)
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

/// Une bobine de film sous du verre, cousine du disque de Platine : six fenêtres autour du moyeu,
/// la pellicule enroulée en sillons, et un lent tour sur elle-même.
struct FilmReel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Un tour en 24 s. Le temps fait tourner la bobine, sans animation qui emporterait aussi sa place.
    private static let secondsPerTurn = 24.0

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            TimelineView(.animation(paused: reduceMotion)) { context in
                let turned = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.secondsPerTurn)
                reel(side)
                    .rotationEffect(.degrees(reduceMotion ? 0 : turned / Self.secondsPerTurn * 360))
            }
            // Le verre reste fixe, comme sur le disque de Platine : en tournant, il fausserait le pivot.
            .glassEffect(.clear, in: .circle)
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func reel(_ side: CGFloat) -> some View {
        ZStack {
            // La pellicule enroulée, en sillons fins comme ceux du vinyle.
            Circle()
                .fill(EllipticalGradient(colors: [Color(hex: 0x1A2216).opacity(0.85), Color.base100.opacity(0.9)], endRadiusFraction: 0.48))
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for radius in stride(from: size.width * 0.36, to: size.width * 0.49, by: 2) {
                    let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                    context.stroke(ring, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
                }
            }

            // Le flasque, sombre comme le vinyle, percé de six fenêtres sur la pellicule.
            Circle()
                .fill(LinearGradient(colors: [Color.base300, Color.base200], startPoint: .top, endPoint: .bottom))
                .frame(width: side * 0.72, height: side * 0.72)
                .overlay {
                    ForEach(0 ..< 6, id: \.self) { index in
                        Circle()
                            .frame(width: side * 0.16, height: side * 0.16)
                            .offset(y: -side * 0.22)
                            .rotationEffect(.degrees(Double(index) * 60))
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
                .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)

            // L'étiquette sauge au centre, comme celle du disque.
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0xD2EAB8), Color(hex: 0x9FC27F)],
                                     center: UnitPoint(x: 0.35, y: 0.35), startRadius: 0, endRadius: side * 0.13))
                .overlay(Circle().strokeBorder(Color.base100.opacity(0.25), lineWidth: 1.5).padding(side * 0.02))
                .frame(width: side * 0.2, height: side * 0.2)
                .shadow(color: .black.opacity(0.6), radius: 4, y: 2)

            // Le moyeu.
            Circle()
                .fill(Color.base100)
                .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 1))
                .frame(width: side * 0.03)
        }
        .frame(width: side, height: side)
    }
}
