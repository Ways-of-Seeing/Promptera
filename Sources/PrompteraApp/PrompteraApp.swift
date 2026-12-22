import SwiftUI
import AppKit
import PrompteraKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var state: PrompteraState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let directory = ScreenshotRenderer.outputDirectory {
            ScreenshotRenderer.run(into: directory)
            NSApp.terminate(nil)
            return
        }
        // Set app as accessory (lives exclusively in the Menu Bar, no dock icon)
        NSApp.setActivationPolicy(.accessory)
        ThemeStore.shared.applyAppearance()
        UpdateController.shared.start()

        // Owned by the delegate (not a SwiftUI view) so clipboard monitoring starts
        // at launch and the popover state survives open/close cycles.
        let state = PrompteraState()
        self.state = state
        self.menuBarController = MenuBarController(state: state)
    }
}

@main
struct PrompteraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // The menu bar UI is provided by `MenuBarController`; this empty Settings
        // scene keeps the SwiftUI `App` lifecycle alive without showing a window.
        Settings { EmptyView() }
    }
}
