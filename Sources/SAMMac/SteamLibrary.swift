import Foundation

// Steam Achievement Manager for Mac.
//
// Inspired by Steam Achievement Manager (SAM) by Rick "Gibbed" Gibbed, https://github.com/gibbed/SteamAchievementManager
// This is an independent Mac implementation written from scratch. It is not affiliated with Valve or Steam.

/// A pointer to a Steam interface object (ISteamApps, ISteamUserStats, ...).
typealias SteamPtr = UnsafeMutableRawPointer

/// Layout of Steam's `CallbackMsg_t`, used with the manual-dispatch callback API.
struct CallbackMsg {
    var user: Int32 = 0
    var callback: Int32 = 0
    var param: UnsafeMutableRawPointer? = nil
    var size: Int32 = 0
}

/// Errors with messages that are meant to be shown to the user.
enum SteamError: LocalizedError {
    case steamNotInstalled
    case libraryLoadFailed(String)
    case symbolMissing(String)
    case notRunning
    case initFailed(String)

    var errorDescription: String? {
        switch self {
        case .steamNotInstalled:
            return "Steam doesn't appear to be installed. It was expected in ~/Library/Application Support/Steam."
        case .libraryLoadFailed(let detail):
            return "Couldn't load Steam's library: \(detail)"
        case .symbolMissing(let name):
            return "Your version of Steam doesn't provide \(name). This app may need an update."
        case .notRunning:
            return "Steam isn't running or you aren't signed in. Start Steam, sign in, then try again."
        case .initFailed(let detail):
            let reason = detail.isEmpty ? "" : " (\(detail))"
            return "Couldn't connect to Steam as this game\(reason). Make sure Steam is running, you own the game, and the game isn't currently running."
        }
    }
}

// MARK: - C function signatures (Steam's flat API)

typealias InitFlatFn = @convention(c) (UnsafeMutablePointer<CChar>) -> Int32
typealias VoidFn = @convention(c) () -> Void
typealias HandleFn = @convention(c) () -> Int32
typealias InterfaceFn = @convention(c) () -> SteamPtr?
typealias RunFrameFn = @convention(c) (Int32) -> Void
typealias NextCallbackFn = @convention(c) (Int32, UnsafeMutableRawPointer) -> Bool
typealias FreeCallbackFn = @convention(c) (Int32) -> Void
typealias CountFn = @convention(c) (SteamPtr?) -> UInt32
typealias NameAtIndexFn = @convention(c) (SteamPtr?, UInt32) -> UnsafePointer<CChar>?
typealias AttributeFn = @convention(c) (SteamPtr?, UnsafePointer<CChar>, UnsafePointer<CChar>) -> UnsafePointer<CChar>?
typealias AchievementTimeFn = @convention(c) (SteamPtr?, UnsafePointer<CChar>, UnsafeMutablePointer<Bool>, UnsafeMutablePointer<UInt32>) -> Bool
typealias AchievementFlagFn = @convention(c) (SteamPtr?, UnsafePointer<CChar>) -> Bool
typealias StoreStatsFn = @convention(c) (SteamPtr?) -> Bool
typealias IconFn = @convention(c) (SteamPtr?, UnsafePointer<CChar>) -> Int32
typealias ImageSizeFn = @convention(c) (SteamPtr?, Int32, UnsafeMutablePointer<UInt32>, UnsafeMutablePointer<UInt32>) -> Bool
typealias ImageRGBAFn = @convention(c) (SteamPtr?, Int32, UnsafeMutablePointer<UInt8>, Int32) -> Bool

typealias CreateInterfaceFn = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<Int32>?) -> SteamPtr?
typealias CreatePipeFn = @convention(c) (SteamPtr?) -> Int32
typealias ConnectUserFn = @convention(c) (SteamPtr?, Int32) -> Int32
typealias GetAppsFn = @convention(c) (SteamPtr?, Int32, Int32, UnsafePointer<CChar>) -> SteamPtr?
typealias ReleaseUserFn = @convention(c) (SteamPtr?, Int32, Int32) -> Void
typealias ReleasePipeFn = @convention(c) (SteamPtr?, Int32) -> Bool
typealias IsSubscribedFn = @convention(c) (SteamPtr?, UInt32) -> Bool
typealias GetAppDataFn = @convention(c) (SteamPtr?, UInt32, UnsafePointer<CChar>, UnsafeMutablePointer<CChar>, Int32) -> Int32

/// Loads the libraries that belong to the user's own Steam installation.
/// Nothing from Valve is bundled with or copied by this app.
final class SteamLibrary {
    static let steamRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Steam")
    private static let macOSFolder = steamRoot.appendingPathComponent("Steam.AppBundle/Steam/Contents/MacOS")
    static let apiLibraryURL = macOSFolder.appendingPathComponent("Frameworks/Steam Helper.app/Contents/MacOS/libsteam_api.dylib")
    static let clientLibraryURL = macOSFolder.appendingPathComponent("steamclient.dylib")

    private let apiHandle: UnsafeMutableRawPointer

    init() throws {
        guard FileManager.default.fileExists(atPath: Self.apiLibraryURL.path) else {
            throw SteamError.steamNotInstalled
        }
        guard let handle = dlopen(Self.apiLibraryURL.path, RTLD_NOW | RTLD_LOCAL) else {
            throw SteamError.libraryLoadFailed(String(cString: dlerror()))
        }
        self.apiHandle = handle
    }

    /// Look up a function exported by `libsteam_api.dylib`.
    func symbol<T>(_ name: String) throws -> T {
        guard let pointer = dlsym(apiHandle, name) else { throw SteamError.symbolMissing(name) }
        return unsafeBitCast(pointer, to: T.self)
    }

    /// Open `steamclient.dylib` and return its `CreateInterface` function.
    static func loadClientInterfaceFactory() throws -> CreateInterfaceFn {
        guard FileManager.default.fileExists(atPath: clientLibraryURL.path) else { throw SteamError.steamNotInstalled }
        guard let handle = dlopen(clientLibraryURL.path, RTLD_NOW | RTLD_LOCAL) else {
            throw SteamError.libraryLoadFailed(String(cString: dlerror()))
        }
        guard let pointer = dlsym(handle, "CreateInterface") else { throw SteamError.symbolMissing("CreateInterface") }
        return unsafeBitCast(pointer, to: CreateInterfaceFn.self)
    }
}
