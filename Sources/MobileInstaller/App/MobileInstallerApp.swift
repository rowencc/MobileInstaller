import SwiftUI
import AppKit

/// 应用入口。
@main
struct MobileInstallerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("手机包安装器") {
            ContentView()
                .environmentObject(appState)
        }
        .defaultSize(width: Theme.defaultWindowWidth, height: Theme.defaultWindowHeight)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button("刷新设备") {
                    Task { await appState.refreshDevices(detailed: true) }
                }
                .keyboardShortcut("r", modifiers: [.command])
                Button("重新探测工具链") {
                    Task { await appState.refreshTools() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
        }
    }
}

/// 应用代理：设为常规应用并保证窗口置前。
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
