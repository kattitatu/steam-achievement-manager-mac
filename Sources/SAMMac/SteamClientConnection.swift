import Foundation

/// A connection to the running Steam client that doesn't pretend to be any game, so Steam doesn't show
/// you as "playing" anything. Used by the game picker to check ownership and look up game names.
///
/// Not thread safe: use each instance from one thread/queue at a time.
final class SteamClientConnection {
    private let client: SteamPtr
    private let pipe: Int32
    private let user: Int32
    private let apps: SteamPtr
    private let legacyApps: SteamPtr?
    private let isSubscribedFn: IsSubscribedFn
    private let getAppDataFn: GetAppDataFn?
    private let releaseUserFn: ReleaseUserFn
    private let releasePipeFn: ReleasePipeFn
    private var isClosed = false

    init() throws {
        let library = try SteamLibrary()
        let createInterface = try SteamLibrary.loadClientInterfaceFactory()

        let createPipe: CreatePipeFn = try library.symbol("SteamAPI_ISteamClient_CreateSteamPipe")
        let connectUser: ConnectUserFn = try library.symbol("SteamAPI_ISteamClient_ConnectToGlobalUser")
        let getApps: GetAppsFn = try library.symbol("SteamAPI_ISteamClient_GetISteamApps")
        let releaseUser: ReleaseUserFn = try library.symbol("SteamAPI_ISteamClient_ReleaseUser")
        let releasePipe: ReleasePipeFn = try library.symbol("SteamAPI_ISteamClient_BReleaseSteamPipe")
        let isSubscribed: IsSubscribedFn = try library.symbol("SteamAPI_ISteamApps_BIsSubscribedApp")

        var returnCode: Int32 = 0
        guard let client = createInterface("SteamClient023", &returnCode) else { throw SteamError.notRunning }

        let pipe = createPipe(client)
        guard pipe != 0 else { throw SteamError.notRunning }
        let user = connectUser(client, pipe)
        guard user != 0 else {
            _ = releasePipe(client, pipe)
            throw SteamError.notRunning
        }
        guard let apps = getApps(client, user, pipe, "STEAMAPPS_INTERFACE_VERSION009") else {
            releaseUser(client, pipe, user)
            _ = releasePipe(client, pipe)
            throw SteamError.notRunning
        }

        // Game names come from an old interface that has no flat-API wrapper. Its first method is
        // GetAppData(appId, key, buffer, bufferSize), which is also what the original SAM uses.
        var legacyApps: SteamPtr?
        var getAppData: GetAppDataFn?
        if let object = getApps(client, user, pipe, "STEAMAPPS_INTERFACE_VERSION001") {
            let vtable = object.load(as: UnsafeMutableRawPointer.self)
            let firstMethod = vtable.load(as: UnsafeMutableRawPointer.self)
            getAppData = unsafeBitCast(firstMethod, to: GetAppDataFn.self)
            legacyApps = object
        }

        self.client = client
        self.pipe = pipe
        self.user = user
        self.apps = apps
        self.legacyApps = legacyApps
        self.getAppDataFn = getAppData
        self.isSubscribedFn = isSubscribed
        self.releaseUserFn = releaseUser
        self.releasePipeFn = releasePipe
    }

    deinit {
        close()
    }

    /// Whether the signed-in account owns the app.
    func isSubscribed(_ appId: UInt32) -> Bool {
        isSubscribedFn(apps, appId)
    }

    /// The app's display name, if Steam knows it yet.
    func name(of appId: UInt32) -> String? {
        guard let getAppDataFn, let legacyApps else { return nil }
        var buffer = [CChar](repeating: 0, count: 1024)
        let length = getAppDataFn(legacyApps, appId, "name", &buffer, Int32(buffer.count))
        guard length > 0 else { return nil }
        let name = String(cString: buffer)
        return name.isEmpty ? nil : name
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        releaseUserFn(client, pipe, user)
        _ = releasePipeFn(client, pipe)
    }
}
