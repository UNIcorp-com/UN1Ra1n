import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct XRa1nApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var monitor: DeviceMonitor
    @StateObject private var runner = ProcessRunner()

    init() {
        let resolved = Self.resolveRepoRoot()
        _monitor = StateObject(wrappedValue: DeviceMonitor(repoRoot: resolved))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(monitor: monitor, runner: runner)
                .frame(minWidth: 880, minHeight: 680)
                .preferredColorScheme(.dark)
                .tint(XR.mint)
                .onAppear {
                    appDelegate.onTerminate = {
                        runner.cancel()
                        monitor.stop()
                    }
                    NSApplication.shared.activate()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1024, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }

    private static func resolveRepoRoot() -> URL {
        let fm = FileManager.default
        if let saved = UserDefaults.standard.string(forKey: "XRa1nRepoRootPath"),
           fm.fileExists(atPath: URL(fileURLWithPath: saved).appendingPathComponent("run_normal_boot.py").path) {
            return URL(fileURLWithPath: saved)
        }
        if let configured = Bundle.main.object(forInfoDictionaryKey: "XRa1nRepoRoot") as? String,
           fm.fileExists(atPath: URL(fileURLWithPath: configured).appendingPathComponent("run_normal_boot.py").path) {
            return URL(fileURLWithPath: configured)
        }
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent()
        if fm.fileExists(atPath: bundleParent.appendingPathComponent("run_normal_boot.py").path) {
            return bundleParent
        }
        return bundleParent
    }
}
