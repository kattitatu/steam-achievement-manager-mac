import AppKit
import Foundation

struct Achievement: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let hidden: Bool
    let achieved: Bool
    let unlockDate: Date?
}

enum ManagerState: Equatable {
    case loading
    case ready
    case failed(String)
}

/// Loads a game's achievements and tracks the changes you've queued up before you apply them.
@MainActor
final class AchievementStore: ObservableObject {
    let appId: UInt32

    @Published private(set) var state: ManagerState = .loading
    @Published private(set) var achievements: [Achievement] = []
    @Published private(set) var icons: [String: NSImage] = [:]
    /// Changes you've made but not applied yet: achievement id -> wanted state.
    @Published private(set) var pending: [String: Bool] = [:]
    @Published private(set) var isBusy = false
    /// False if Steam never confirmed it had loaded this game's stats (the achievements shown are still Steam's data).
    @Published private(set) var statsConfirmed = true
    /// A result message to show after applying.
    @Published var notice: String?

    private var session: GameSession?

    init(appId: UInt32) {
        self.appId = appId
    }

    var unlockedCount: Int { achievements.filter { wantedState(of: $0) }.count }

    /// Number of queued changes that actually differ from what's on Steam.
    var pendingCount: Int { achievements.filter { pending[$0.id] != nil && pending[$0.id] != $0.achieved }.count }

    func wantedState(of achievement: Achievement) -> Bool {
        pending[achievement.id] ?? achievement.achieved
    }

    // MARK: - Loading

    func start() async {
        guard session == nil else { return }
        do {
            let appId = appId
            let session = try await Task.detached(priority: .userInitiated) { try GameSession(appId: appId) }.value
            session.onIcon = { [weak self] id, pixels in
                guard let image = pixels.makeImage() else { return }
                Task { @MainActor in self?.icons[id] = image }
            }
            self.session = session

            // Steam normally announces when a game's stats are ready, but for some games it never does even
            // though the achievements can be read. So read them regardless, and only give up if there are none.
            var confirmed = await session.waitForStats(timeout: 6)
            await reload()
            if achievements.isEmpty && !confirmed {
                confirmed = await session.waitForStats(timeout: 6)
                await reload()
            }
            guard confirmed || !achievements.isEmpty else {
                state = .failed("Steam reports no achievements for this game. Some games, like Dota 2, don't have any on Steam. If you expected some, close this window and try again in a moment.")
                return
            }
            statsConfirmed = confirmed
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func reload() async {
        guard let session else { return }
        let raw = await session.achievements()
        achievements = raw.map {
            Achievement(
                id: $0.id,
                title: $0.title,
                detail: $0.detail,
                hidden: $0.hidden,
                achieved: $0.achieved,
                unlockDate: $0.achieved && $0.unlockTime > 0 ? Date(timeIntervalSince1970: TimeInterval($0.unlockTime)) : nil
            )
        }
    }

    // MARK: - Editing (nothing reaches Steam until `apply`)

    func setWanted(_ wanted: Bool, for achievement: Achievement) {
        if wanted == achievement.achieved {
            pending[achievement.id] = nil
        } else {
            pending[achievement.id] = wanted
        }
    }

    func setWanted(_ wanted: Bool, for targets: [Achievement]) {
        targets.forEach { setWanted(wanted, for: $0) }
    }

    func revert() {
        pending.removeAll()
    }

    /// What applying will do, for the confirmation dialog.
    var plannedChanges: (unlock: Int, lock: Int) {
        let changes = achievements.filter { pending[$0.id] != nil && pending[$0.id] != $0.achieved }
        let unlock = changes.filter { pending[$0.id] == true }.count
        return (unlock, changes.count - unlock)
    }

    // MARK: - Applying

    func apply() async {
        guard let session, !isBusy else { return }
        let wanted = achievements.reduce(into: [String: Bool]()) { result, achievement in
            if let value = pending[achievement.id], value != achievement.achieved { result[achievement.id] = value }
        }
        guard !wanted.isEmpty else { return }

        isBusy = true
        defer { isBusy = false }

        let confirmed = await session.apply(wanted)
        await reload()

        // Check what actually changed: a game can refuse changes to achievements it protects.
        let refused = achievements.filter { wanted[$0.id] != nil && $0.achieved != wanted[$0.id] }
        pending.removeAll()

        if !confirmed {
            notice = "Steam didn't confirm the changes. Check that the game isn't running and try again."
        } else if refused.isEmpty {
            notice = "Applied \(wanted.count) change\(wanted.count == 1 ? "" : "s"). Steam may take a moment to show them on your profile."
        } else {
            let names = refused.prefix(3).map(\.title).joined(separator: ", ")
            let more = refused.count > 3 ? " and \(refused.count - 3) more" : ""
            notice = "\(wanted.count - refused.count) of \(wanted.count) changes were applied. The game didn't allow: \(names)\(more)."
        }
    }
}

extension IconPixels {
    /// Convert Steam's RGBA pixels into an image.
    func makeImage() -> NSImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
    }
}
