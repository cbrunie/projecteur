import SwiftUI

/// L'administration du serveur Jellyfin, réservée aux admins, comme les réglages de DroppedNeedle
/// dans Platine : le serveur, les bibliothèques, les utilisateurs, ce qui se regarde, les tâches.
struct AdminView: View {
    /// Le « OK » d'une feuille ; pas dans une page de la barre latérale.
    var showsDone = true
    @Environment(\.jellyfin) private var jellyfin
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var info: SystemInfo?
    @State private var restarting = false
    @State private var confirmsRestart = false
    @State private var message: String?
    #if DEBUG
    /// `-debugAdminGeneral YES` : la page Général ouverte, pour les captures.
    @State private var debugGeneral = UserDefaults.standard.bool(forKey: "debugAdminGeneral")
    #endif

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 6) {
                        IconTile(symbol: "server.rack", color: .brand, size: 56)
                        Text(info?.serverName ?? "Serveur").font(.display(24, relativeTo: .title2))
                        Text([info?.version.map { "Jellyfin \($0)" }, info?.operatingSystemDisplayName].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if info?.hasPendingRestart == true {
                            Label("Redémarrage nécessaire", systemImage: "exclamationmark.arrow.circlepath")
                                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        }
                        if info?.hasUpdateAvailable == true {
                            Label("Mise à jour disponible", systemImage: "arrow.down.circle")
                                .font(.caption.weight(.semibold)).foregroundStyle(.green)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section(titled: "Serveur") {
                    link("Général", "gearshape.fill", .gray) { ServerSettingsView() }
                    link("Bibliothèques", "books.vertical.fill", .orange) { LibrariesAdminView() }
                    link("Utilisateurs", "person.2.fill", .blue) { UsersAdminView() }
                }
                .rowBackground()

                Section(titled: "Activité") {
                    link("En cours de lecture", "play.tv.fill", .green) { SessionsAdminView() }
                    link("Tâches planifiées", "clock.arrow.circlepath", .purple) { TasksAdminView() }
                }
                .rowBackground()

                Section {
                    Button { if let url = URL(string: jellyfin.server.absoluteString + "/web/#/dashboard") { openURL(url) } } label: {
                        row("Tableau de bord complet", "safari.fill", .teal)
                    }
                    if info?.canSelfRestart != false {
                        Button { confirmsRestart = true } label: {
                            row(restarting ? "Redémarrage…" : "Redémarrer le serveur", "power", .red)
                        }
                        .disabled(restarting)
                    }
                } footer: {
                    Text("Le reste des réglages (lecture, transcodage, extensions, réseau) est dans le tableau de bord web.")
                }
                .rowBackground()
            }
            .pageBackground()
            .navigationTitle("Admin")
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if showsDone { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } } }
            #endif
            .confirmationDialog("Redémarrer le serveur ?", isPresented: $confirmsRestart, titleVisibility: .visible) {
                Button("Redémarrer", role: .destructive) { restart() }
            } message: {
                Text("Les lectures en cours s'arrêtent le temps du redémarrage.")
            }
            .alert("Serveur", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") {}
            } message: {
                Text(message ?? "")
            }
            .diskFirstTask { if let found = try? await jellyfin.systemInfo() { info = found } }
            #if DEBUG
            .navigationDestination(isPresented: $debugGeneral) { ServerSettingsView().pushedListBackground() }
            #endif
        }
    }

    private func link(_ title: String, _ symbol: String, _ color: Color, @ViewBuilder destination: @escaping () -> some View) -> some View {
        NavigationLink { destination().pushedListBackground() } label: { row(title, symbol, color) }
    }

    private func row(_ title: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, color: color)
            Text(title)
        }
    }

    private func restart() {
        restarting = true
        Task {
            do {
                try await jellyfin.restart()
                message = "Le serveur redémarre. Il sera de retour dans une minute environ."
            } catch {
                message = "Redémarrage impossible : \(error.localizedDescription)"
            }
            restarting = false
        }
    }
}

/// Une icône blanche sur une pastille de couleur, comme dans l'app Réglages.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size * 0.23))
    }
}

// MARK: Général

/// Le nom du serveur et la langue des métadonnées : ce qui se règle d'ici. Le reste de la
/// configuration repart tel quel.
struct ServerSettingsView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var config: [String: Any]?
    @State private var name = ""
    @State private var language = ""
    @State private var country = ""
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        Form {
            if config == nil {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else {
                Section(titled: "Serveur") {
                    TextField("Nom du serveur", text: $name)
                }
                .rowBackground()
                Section {
                    TextField("Langue (fr, en…)", text: $language)
                    TextField("Pays (FR, US…)", text: $country)
                } header: {
                    SectionTitle("Métadonnées")
                } footer: {
                    Text("Utilisées pour les titres, résumés et images téléchargés pour les nouveaux médias.")
                }
                .rowBackground()
                .autocorrectionDisabled()
                #if !os(tvOS)
                .textInputAutocapitalization(.never)
                #endif
                Section {
                    Button(saving ? "Enregistrement…" : "Enregistrer") { save() }.disabled(saving)
                }
                .rowBackground()
            }
        }
        .navigationTitle("Général")
        .alert("Réglages", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: {
            Text(message ?? "")
        }
        .task {
            guard let data = try? await jellyfin.configuration(),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                message = "Configuration introuvable."
                return
            }
            config = object
            name = object["ServerName"] as? String ?? ""
            language = object["PreferredMetadataLanguage"] as? String ?? ""
            country = object["MetadataCountryCode"] as? String ?? ""
        }
    }

    private func save() {
        guard var config else { return }
        config["ServerName"] = name
        config["PreferredMetadataLanguage"] = language
        config["MetadataCountryCode"] = country
        guard let data = try? JSONSerialization.data(withJSONObject: config) else { return }
        saving = true
        Task {
            do {
                try await jellyfin.saveConfiguration(data)
                self.config = config
                message = "Enregistré."
            } catch {
                message = "Non enregistré : \(error.localizedDescription)"
            }
            saving = false
        }
    }
}

// MARK: Bibliothèques

struct LibrariesAdminView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var libraries: [VirtualFolder]?
    @State private var scanning = false

    var body: some View {
        List {
            Section {
                Button { scan() } label: {
                    Label(scanning ? "Analyse lancée" : "Analyser toutes les bibliothèques", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(scanning)
            } footer: {
                Text("Cherche les nouveaux fichiers et met à jour les métadonnées.")
            }
            .rowBackground()

            Section(titled: "Bibliothèques") {
                if let libraries {
                    ForEach(libraries) { library in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(library.name).font(.headline)
                                Spacer()
                                if library.refreshStatus == "Active", let progress = library.refreshProgress {
                                    ProgressView(value: progress / 100).frame(width: 80)
                                }
                            }
                            Text(kind(library.collectionType)).font(.subheadline).foregroundStyle(.secondary)
                            ForEach(library.locations ?? [], id: \.self) { path in
                                Text(path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } else {
                    ProgressView()
                }
            }
            .rowBackground()
        }
        .navigationTitle("Bibliothèques")
        .diskFirstTask { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if let found = try? await jellyfin.libraries() { libraries = found }
    }

    private func kind(_ type: String?) -> String {
        switch type {
        case "movies": "Films"
        case "tvshows": "Séries"
        case "music": "Musique"
        case "boxsets": "Collections"
        case "homevideos": "Vidéos personnelles"
        case "books": "Livres"
        default: "Mixte"
        }
    }

    private func scan() {
        scanning = true
        Task { try? await jellyfin.refreshLibraries() }
    }
}

// MARK: Utilisateurs

struct UsersAdminView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var users: [AdminUser]?

    var body: some View {
        List {
            if let users {
                ForEach(users) { user in
                    HStack(spacing: 12) {
                        Artwork(url: jellyfin.server.appending(path: "Users/\(user.id)/Images/Primary"))
                            .frame(width: 40, height: 40).clipShape(.circle)
                            .overlay { Text(String((user.name ?? "?").prefix(1)).uppercased()).font(.headline).foregroundStyle(.secondary) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name ?? "").font(.headline)
                            Text(user.lastActivityDate?.longDate.map { "Vu le \($0)" } ?? "Jamais connecté")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if user.policy?.isAdministrator == true { Text("Admin").font(.caption.weight(.semibold)).foregroundStyle(Color.brand) }
                        if user.policy?.isDisabled == true { Text("Désactivé").font(.caption.weight(.semibold)).foregroundStyle(.red) }
                    }
                }
                .rowBackground()
            } else {
                ProgressView().rowBackground()
            }
        }
        .navigationTitle("Utilisateurs")
        .diskFirstTask { if let found = try? await jellyfin.users() { users = found } }
    }
}

// MARK: Lecture en cours

struct SessionsAdminView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var sessions: [SessionInfo]?

    var body: some View {
        List {
            if let sessions {
                let playing = sessions.filter { $0.nowPlayingItem != nil }
                if playing.isEmpty {
                    Text("Personne ne regarde quoi que ce soit en ce moment.").foregroundStyle(.secondary).rowBackground()
                }
                ForEach(playing) { session in
                    if let item = session.nowPlayingItem {
                        HStack(spacing: 12) {
                            Artwork(url: jellyfin.poster(item)).frame(width: 44, height: 66).clipShape(.rect(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.type == "Episode" ? item.seriesName ?? item.title : item.title).font(.headline).lineLimit(1)
                                if item.type == "Episode" {
                                    Text([item.episodeLabel, item.title].compactMap(\.self).joined(separator: " · ")).font(.subheadline).lineLimit(1)
                                }
                                Text([session.userName, session.deviceName, session.client].compactMap(\.self).joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                HStack(spacing: 8) {
                                    if session.playState?.isPaused == true { Label("En pause", systemImage: "pause.fill") }
                                    Text(session.transcodingInfo.map { $0.isVideoDirect == true ? "Flux direct" : "Transcodage" } ?? "Lecture directe")
                                }
                                .font(.caption).foregroundStyle(.secondary)
                                if let ticks = session.playState?.positionTicks, item.runtime > 0 {
                                    ProgressView(value: min(ticks.seconds / item.runtime, 1))
                                }
                            }
                        }
                    }
                }
                .rowBackground()
            } else {
                ProgressView().rowBackground()
            }
        }
        .navigationTitle("En cours de lecture")
        .task {
            // Rafraîchi toutes les 5 s tant que la page est ouverte.
            while !Task.isCancelled {
                if let found = try? await jellyfin.sessions() { sessions = found }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

// MARK: Tâches planifiées

struct TasksAdminView: View {
    @Environment(\.jellyfin) private var jellyfin
    @State private var tasks: [TaskInfo]?

    var body: some View {
        List {
            if let tasks {
                let categories = Array(Set(tasks.compactMap(\.category))).sorted()
                ForEach(categories, id: \.self) { category in
                    Section(titled: category) {
                        ForEach(tasks.filter { $0.category == category }) { task in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(task.name)
                                    if task.state == "Running" {
                                        ProgressView(value: (task.currentProgressPercentage ?? 0) / 100)
                                    } else if let result = task.lastExecutionResult {
                                        Text([result.status.map(status), result.endTimeUtc?.longDate].compactMap(\.self).joined(separator: " · "))
                                            .font(.caption).foregroundStyle(result.status == "Failed" ? .red : .secondary)
                                    }
                                }
                                Spacer()
                                Button { run(task) } label: { Image(systemName: "play.fill") }
                                    .buttonStyle(.glass)
                                    .buttonBorderShape(.circle)
                                    .glassLabel()
                                    .disabled(task.state == "Running")
                                    .accessibilityLabel("Lancer \(task.name)")
                            }
                        }
                    }
                    .rowBackground()
                }
            } else {
                ProgressView().rowBackground()
            }
        }
        .navigationTitle("Tâches planifiées")
        .task {
            while !Task.isCancelled {
                if let found = try? await jellyfin.tasks() { tasks = found }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func status(_ value: String) -> String {
        switch value {
        case "Completed": "Terminée"
        case "Failed": "Échec"
        case "Cancelled", "Aborted": "Annulée"
        default: value
        }
    }

    private func run(_ task: TaskInfo) {
        Task {
            try? await jellyfin.runTask(task.id)
            if let found = try? await jellyfin.tasks() { tasks = found }
        }
    }
}
