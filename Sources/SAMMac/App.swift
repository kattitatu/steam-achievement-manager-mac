import AppKit
import SwiftUI

/// The app runs in one of two modes. Steam identifies a process by game, so each game's achievements are
/// managed by a separate copy of this app started with `--manage <appId>`.
enum LaunchMode {
    case picker
    case manager(appId: UInt32, name: String)

    static let current: LaunchMode = {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let flag = arguments.firstIndex(of: "--manage"),
              flag + 1 < arguments.count,
              let appId = UInt32(arguments[flag + 1]) else { return .picker }
        var name = "App \(appId)"
        if let nameFlag = arguments.firstIndex(of: "--name"), nameFlag + 1 < arguments.count {
            name = arguments[nameFlag + 1]
        }
        return .manager(appId: appId, name: name)
    }()
}

/// Starts a new copy of the app to manage one game.
enum ManagerLauncher {
    static func open(appId: UInt32, name: String) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--manage", String(appId), "--name", name]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                DispatchQueue.main.async {
                    let alert = NSAlert(error: error)
                    alert.messageText = "Couldn't open the achievement manager"
                    alert.informativeText = "Run the app from the built \"Steam Achievement Manager.app\" (see Scripts/build_app.sh). \(error.localizedDescription)"
                    alert.runModal()
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Disconnect so Steam stops showing you as playing the game.
        GameSession.current?.close()
    }
}

@main
struct SteamAchievementManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            switch LaunchMode.current {
            case .picker:
                PickerView()
                    .frame(minWidth: 640, minHeight: 480)
            case .manager(let appId, let name):
                ManagerView(appId: appId, gameName: name)
                    .frame(minWidth: 620, minHeight: 460)
            }
        }
        .defaultSize(width: 900, height: 640)
        .commands {
            // One window per process; opening more would just duplicate the game.
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About Steam Achievement Manager for Mac") {
                    showAboutPanel()
                }
            }
        }
    }

    private func showAboutPanel() {
        let credits = NSMutableAttributedString(
            string: """
            A Mac version of Steam Achievement Manager, inspired by SAM by Rick "Gibbed" Gibbed \
            (github.com/gibbed/SteamAchievementManager).

            Not affiliated with or endorsed by Valve. Changing achievements can't be undone by this app \
            for protected games, and Steam shows you as playing a game while its manager window is open.
            """,
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
