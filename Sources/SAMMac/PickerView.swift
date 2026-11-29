import SwiftUI

/// The game picker: shows the games you own that have achievements.
struct PickerView: View {
    @StateObject private var store = GameListStore()
    @State private var search = ""
    @State private var showDemos = false
    @State private var showMods = false
    @State private var showJunk = false
    @State private var manualAppId = ""
    @State private var alertMessage: String?

    private var visibleGames: [Game] {
        store.games.filter { game in
            switch game.kind {
            case .normal: return true
            case .demo: return showDemos
            case .mod: return showMods
            case .junk: return showJunk
            }
        }
        .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || String($0.id) == search }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
            Divider()
            footer
        }
        .navigationTitle("Steam Achievement Manager")
        .task { await store.load() }
        .alert("Can't open that game", isPresented: Binding(get: { alertMessage != nil }, set: { if !$0 { alertMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    // MARK: - Pieces

    private var toolbar: some View {
        HStack(spacing: 12) {
            TextField("Search your games", text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .accessibilityLabel("Search your games")

            Menu("Show") {
                Toggle("Demos", isOn: $showDemos)
                Toggle("Mods", isOn: $showMods)
                Toggle("Other (tools, test apps)", isOn: $showJunk)
            }
            .fixedSize()

            Spacer()

            TextField("App ID", text: $manualAppId)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
                .onSubmit(openManualAppId)
                .accessibilityLabel("App ID to open")
            Button("Open", action: openManualAppId)
                .disabled(UInt32(manualAppId.trimmingCharacters(in: .whitespaces)) == nil)
                .help("Open a game by its Steam App ID, if it's not in the list")

            Button {
                Task { await store.load() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(store.isLoading)
            .help("Check your library again")
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if let message = store.errorMessage {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text(message)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button("Try Again") { Task { await store.load() } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.isLoading && store.games.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text(store.status).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visibleGames.isEmpty {
            Text(store.games.isEmpty ? "No games with achievements were found in your library." : "No games match your search.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 16)], spacing: 16) {
                    ForEach(visibleGames) { game in
                        GameCard(game: game)
                    }
                }
                .padding(16)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text(store.isLoading ? store.status : "\(visibleGames.count) shown · \(store.status)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("Opening a game makes Steam show you as playing it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func openManualAppId() {
        guard let appId = UInt32(manualAppId.trimmingCharacters(in: .whitespaces)) else { return }
        Task {
            let result = await store.owns(appId)
            if result.owned {
                ManagerLauncher.open(appId: appId, name: result.name ?? "App \(appId)")
            } else {
                alertMessage = "Your Steam account doesn't own App ID \(appId)."
            }
        }
    }
}

private struct GameCard: View {
    let game: Game

    var body: some View {
        VStack(spacing: 8) {
            AsyncImage(url: game.headerImageURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Rectangle().fill(.quaternary).overlay { Image(systemName: "gamecontroller").foregroundStyle(.secondary) }
                }
            }
            .frame(height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Text(game.name)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            Button("Manage Achievements") {
                ManagerLauncher.open(appId: game.id, name: game.name)
            }
            .accessibilityLabel("Manage achievements for \(game.name)")
        }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .onTapGesture(count: 2) {
            ManagerLauncher.open(appId: game.id, name: game.name)
        }
    }
}
