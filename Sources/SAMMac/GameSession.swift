import Foundation

/// One achievement as reported by Steam.
struct RawAchievement {
    let id: String
    let title: String
    let detail: String
    let hidden: Bool
    let achieved: Bool
    /// Unix time the achievement was unlocked, or 0.
    let unlockTime: UInt32
}

/// Raw RGBA pixels of an achievement icon.
struct IconPixels {
    let width: Int
    let height: Int
    let rgba: [UInt8]
}

/// A connection to Steam that identifies as one specific game (that's how Steam decides whose achievements
/// you can read and change). Steam identifies a process by its app ID, so there is one session per process and
/// the app launches a separate copy of itself for each game you manage.
///
/// While a session is open, Steam shows you as playing the game.
final class GameSession: @unchecked Sendable {
    /// The active session, so it can be shut down cleanly when the app quits.
    private(set) static var current: GameSession?

    let appId: UInt32

    /// Called (on the session's queue) when an icon becomes available.
    var onIcon: ((String, IconPixels) -> Void)?

    private let queue = DispatchQueue(label: "sam.game-session")
    private var timer: DispatchSourceTimer?
    private var isClosed = false

    private let pipe: Int32
    private let userStats: SteamPtr
    private let utils: SteamPtr

    private let shutdownFn: VoidFn
    private let runFrameFn: RunFrameFn
    private let nextCallbackFn: NextCallbackFn
    private let freeCallbackFn: FreeCallbackFn
    private let countFn: CountFn
    private let nameAtIndexFn: NameAtIndexFn
    private let attributeFn: AttributeFn
    private let achievementTimeFn: AchievementTimeFn
    private let setAchievementFn: AchievementFlagFn
    private let clearAchievementFn: AchievementFlagFn
    private let storeStatsFn: StoreStatsFn
    private let iconFn: IconFn
    private let imageSizeFn: ImageSizeFn
    private let imageRGBAFn: ImageRGBAFn

    // State below is only touched on `queue`.
    private var statsResult: Int32?
    private var statsWaiters: [Waiter] = []
    private var storeWaiter: Waiter?

    /// Connect to Steam as the given game. Blocks briefly.
    init(appId: UInt32) throws {
        self.appId = appId

        // Steam reads the app ID from these environment variables, so they must be set before connecting.
        setenv("SteamAppId", String(appId), 1)
        setenv("SteamGameId", String(appId), 1)

        let library = try SteamLibrary()
        let initFlat: InitFlatFn = try library.symbol("SteamAPI_InitFlat")
        let manualDispatchInit: VoidFn = try library.symbol("SteamAPI_ManualDispatch_Init")
        let getPipe: HandleFn = try library.symbol("SteamAPI_GetHSteamPipe")
        let getUserStats: InterfaceFn = try library.symbol("SteamAPI_SteamUserStats_v013")
        let getUtils: InterfaceFn = try library.symbol("SteamAPI_SteamUtils_v011")

        var message = [CChar](repeating: 0, count: 1024)
        let result = initFlat(&message)
        guard result == 0 else {
            throw result == 2 ? SteamError.notRunning : SteamError.initFailed(String(cString: message))
        }

        manualDispatchInit()
        guard let userStats = getUserStats(), let utils = getUtils() else {
            throw SteamError.initFailed("Steam's stats service isn't available")
        }

        self.pipe = getPipe()
        self.userStats = userStats
        self.utils = utils
        self.shutdownFn = try library.symbol("SteamAPI_Shutdown")
        self.runFrameFn = try library.symbol("SteamAPI_ManualDispatch_RunFrame")
        self.nextCallbackFn = try library.symbol("SteamAPI_ManualDispatch_GetNextCallback")
        self.freeCallbackFn = try library.symbol("SteamAPI_ManualDispatch_FreeLastCallback")
        self.countFn = try library.symbol("SteamAPI_ISteamUserStats_GetNumAchievements")
        self.nameAtIndexFn = try library.symbol("SteamAPI_ISteamUserStats_GetAchievementName")
        self.attributeFn = try library.symbol("SteamAPI_ISteamUserStats_GetAchievementDisplayAttribute")
        self.achievementTimeFn = try library.symbol("SteamAPI_ISteamUserStats_GetAchievementAndUnlockTime")
        self.setAchievementFn = try library.symbol("SteamAPI_ISteamUserStats_SetAchievement")
        self.clearAchievementFn = try library.symbol("SteamAPI_ISteamUserStats_ClearAchievement")
        self.storeStatsFn = try library.symbol("SteamAPI_ISteamUserStats_StoreStats")
        self.iconFn = try library.symbol("SteamAPI_ISteamUserStats_GetAchievementIcon")
        self.imageSizeFn = try library.symbol("SteamAPI_ISteamUtils_GetImageSize")
        self.imageRGBAFn = try library.symbol("SteamAPI_ISteamUtils_GetImageRGBA")

        GameSession.current = self
        startPumping()
    }

    deinit {
        close()
    }

    // MARK: - Public API

    /// Wait until Steam has delivered this game's stats and achievements. Returns false on failure or timeout.
    func waitForStats(timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                if let result = self.statsResult {
                    continuation.resume(returning: result == 1)
                } else {
                    self.statsWaiters.append(Waiter(continuation, deadline: Date().addingTimeInterval(timeout)))
                }
            }
        }
    }

    /// The result code Steam gave for the stats request (1 means OK), or nil if no answer has arrived.
    func statsResultCode() async -> Int32? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.statsResult) }
        }
    }

    /// Read all achievements and request their icons (icons arrive through `onIcon`).
    func achievements() async -> [RawAchievement] {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.readAchievements())
            }
        }
    }

    /// Set or clear the given achievements (id -> should be unlocked) and commit them to Steam.
    /// Returns whether Steam confirmed the commit. Individual changes can still be refused by the game,
    /// so callers should read the achievements back afterwards.
    func apply(_ changes: [String: Bool]) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard !self.isClosed else {
                    continuation.resume(returning: false)
                    return
                }
                for (id, unlocked) in changes {
                    _ = id.withCString { unlocked ? self.setAchievementFn(self.userStats, $0) : self.clearAchievementFn(self.userStats, $0) }
                }
                guard self.storeStatsFn(self.userStats) else {
                    continuation.resume(returning: false)
                    return
                }
                self.storeWaiter?.resume(false) // never leave an earlier request hanging
                self.storeWaiter = Waiter(continuation, deadline: Date().addingTimeInterval(20))
            }
        }
    }

    /// Disconnect from Steam so it stops showing you as playing the game.
    func close() {
        queue.sync {
            guard !isClosed else { return }
            isClosed = true
            timer?.cancel()
            timer = nil
            statsWaiters.forEach { $0.resume(false) }
            statsWaiters.removeAll()
            storeWaiter?.resume(false)
            storeWaiter = nil
            shutdownFn()
        }
        if GameSession.current === self { GameSession.current = nil }
    }

    // MARK: - Steam callbacks

    private func startPumping() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.pump() }
        self.timer = timer
        timer.resume()
    }

    /// Poll Steam for callbacks (runs on `queue`).
    private func pump() {
        guard !isClosed else { return }
        runFrameFn(pipe)

        var message = CallbackMsg()
        while nextCallbackFn(pipe, &message) {
            handle(message)
            freeCallbackFn(pipe)
        }

        let now = Date()
        for waiter in statsWaiters where waiter.deadline < now { waiter.resume(false) }
        statsWaiters.removeAll { $0.isFinished }
        if let waiter = storeWaiter, waiter.deadline < now {
            waiter.resume(false)
            storeWaiter = nil
        }
    }

    private func handle(_ message: CallbackMsg) {
        guard let parameters = message.param else { return }
        switch message.callback {
        case 1101: // UserStatsReceived_t
            let result = parameters.load(fromByteOffset: 8, as: Int32.self)
            statsResult = result
            statsWaiters.forEach { $0.resume(result == 1) }
            statsWaiters.removeAll()
        case 1102: // UserStatsStored_t
            let result = parameters.load(fromByteOffset: 8, as: Int32.self)
            storeWaiter?.resume(result == 1)
            storeWaiter = nil
        case 1109: // UserAchievementIconFetched_t
            let name = String(cString: parameters.advanced(by: 8).assumingMemoryBound(to: CChar.self))
            let handle = parameters.load(fromByteOffset: 140, as: Int32.self)
            if handle > 0 { deliverIcon(name: name, handle: handle) }
        default:
            break
        }
    }

    // MARK: - Reading data (runs on `queue`)

    private func readAchievements() -> [RawAchievement] {
        guard !isClosed else { return [] }
        let count = countFn(userStats)
        var result: [RawAchievement] = []
        result.reserveCapacity(Int(count))

        for index in 0..<count {
            guard let namePointer = nameAtIndexFn(userStats, index) else { continue }
            let id = String(cString: namePointer)

            id.withCString { name in
                let title = attributeFn(userStats, name, "name").map { String(cString: $0) } ?? id
                let detail = attributeFn(userStats, name, "desc").map { String(cString: $0) } ?? ""
                let hidden = attributeFn(userStats, name, "hidden").map { String(cString: $0) } == "1"
                var achieved = false
                var unlockTime: UInt32 = 0
                _ = achievementTimeFn(userStats, name, &achieved, &unlockTime)

                result.append(RawAchievement(
                    id: id,
                    title: title.isEmpty ? id : title,
                    detail: detail,
                    hidden: hidden,
                    achieved: achieved,
                    unlockTime: unlockTime
                ))

                // Icons Steam already has come back right away; the rest arrive later as callbacks.
                let handle = iconFn(userStats, name)
                if handle > 0 { deliverIcon(name: id, handle: handle) }
            }
        }
        return result
    }

    private func deliverIcon(name: String, handle: Int32) {
        var width: UInt32 = 0
        var height: UInt32 = 0
        guard imageSizeFn(utils, handle, &width, &height), width > 0, height > 0 else { return }
        var pixels = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        guard imageRGBAFn(utils, handle, &pixels, Int32(pixels.count)) else { return }
        onIcon?(name, IconPixels(width: Int(width), height: Int(height), rgba: pixels))
    }
}

/// Resumes a continuation exactly once.
private final class Waiter {
    let deadline: Date
    private var continuation: CheckedContinuation<Bool, Never>?

    var isFinished: Bool { continuation == nil }

    init(_ continuation: CheckedContinuation<Bool, Never>, deadline: Date) {
        self.continuation = continuation
        self.deadline = deadline
    }

    func resume(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
