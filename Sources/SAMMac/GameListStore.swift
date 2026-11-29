import Foundation

enum GameKind: String, CaseIterable {
    case normal, demo, mod, junk
}

struct Game: Identifiable, Hashable {
    let id: UInt32
    var name: String
    let kind: GameKind
    /// False while Steam hasn't told us the game's name yet.
    var hasName: Bool

    var headerImageURL: URL {
        let local = SteamLibrary.steamRoot.appendingPathComponent("appcache/librarycache/\(id)/header.jpg")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(id)/header.jpg")!
    }
}

/// The list of games that have achievements. Like the original SAM, this uses a list maintained at gib.me,
/// and keeps a copy on disk so the app still works offline.
enum GameListSource {
    private static let url = URL(string: "https://gib.me/sam/games.xml")!

    private static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SteamAchievementManagerMac/games.xml")
    }

    static func fetch() async throws -> [(id: UInt32, kind: GameKind)] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                let games = parse(data)
                if !games.isEmpty {
                    try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: cacheURL, options: .atomic)
                    return games
                }
            }
        } catch {
            // Fall back to the saved copy below.
        }
        if let cached = try? Data(contentsOf: cacheURL) {
            let games = parse(cached)
            if !games.isEmpty { return games }
        }
        throw GameListError.unavailable
    }

    private static func parse(_ data: Data) -> [(id: UInt32, kind: GameKind)] {
        let delegate = ListParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.games
    }

    private final class ListParser: NSObject, XMLParserDelegate {
        var games: [(id: UInt32, kind: GameKind)] = []
        private var currentKind: GameKind = .normal
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            guard elementName == "game" else { return }
            currentKind = attributes["type"].flatMap(GameKind.init(rawValue:)) ?? .normal
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            guard elementName == "game", let id = UInt32(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
            games.append((id, currentKind))
        }
    }
}

enum GameListError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        "Couldn't download the list of games with achievements, and there's no saved copy yet. Check your internet connection and try again."
    }
}

/// Finds the games you own that have achievements.
@MainActor
final class GameListStore: ObservableObject {
    @Published private(set) var games: [Game] = []
    @Published private(set) var status = "Starting…"
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            status = "Downloading the list of games…"
            let list = try await GameListSource.fetch()

            status = "Checking which games you own…"
            let owned = try await Task.detached(priority: .userInitiated) {
                try Self.findOwnedGames(in: list)
            }.value

            games = owned.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            status = "\(games.count) games with achievements"
        } catch {
            errorMessage = error.localizedDescription
            status = "Couldn't load your games"
        }
    }

    /// Blocking: checks every listed app against your account. Run off the main thread.
    nonisolated static func findOwnedGames(in list: [(id: UInt32, kind: GameKind)]) throws -> [Game] {
        let connection = try SteamClientConnection()
        defer { connection.close() }

        var found: [Game] = []
        for entry in list where connection.isSubscribed(entry.id) {
            let name = connection.name(of: entry.id)
            found.append(Game(id: entry.id, name: name ?? "App \(entry.id)", kind: entry.kind, hasName: name != nil))
        }

        // Steam fills in names it hasn't cached yet shortly after being asked, so ask again a few times.
        for _ in 0..<5 where found.contains(where: { !$0.hasName }) {
            Thread.sleep(forTimeInterval: 1)
            for index in found.indices where !found[index].hasName {
                if let name = connection.name(of: found[index].id) {
                    found[index].name = name
                    found[index].hasName = true
                }
            }
        }
        return found
    }

    /// Whether the signed-in account owns an app (used for manually entered App IDs).
    func owns(_ appId: UInt32) async -> (owned: Bool, name: String?) {
        await Task.detached { () -> (Bool, String?) in
            guard let connection = try? SteamClientConnection() else { return (false, nil) }
            defer { connection.close() }
            return (connection.isSubscribed(appId), connection.name(of: appId))
        }.value
    }
}
