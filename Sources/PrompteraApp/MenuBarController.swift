import AppKit
import SwiftUI
import Combine
import PrompteraKit

/// Owns the menu bar status item and the popover hosting `MainMenuView`.
///
/// Replaces SwiftUI's `MenuBarExtra`, which cannot be opened/closed
/// programmatically — required so a global hotkey can toggle the window.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let state: PrompteraState
    private let hotkeyManager = GlobalHotkeyManager()
    private let shortcutStore = ShortcutStore.shared
    private var cancellables = Set<AnyCancellable>()
    private var shortcutObserver: NSObjectProtocol?

    init(state: PrompteraState) {
        self.state = state
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        configureStatusItem()
        configurePopover()
        observeGenerationState()
        configureShortcut()
        observeShortcutChanges()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.image = MenuBarIcon.image(generating: false)
        button.image?.isTemplate = true
        button.imagePosition = .imageOnly
        button.toolTip = "Promptera"
        button.target = self
        button.action = #selector(togglePopover)
        button.sendAction(on: [.leftMouseUp])
    }

    private func configurePopover() {
        popover.contentViewController = NSHostingController(rootView: MainMenuView(state: state))
        popover.contentSize = NSSize(width: 600, height: 640)
        popover.behavior = .transient
        popover.animates = true
    }

    /// Keeps the menu bar icon in sync with the "generating" state.
    private func observeGenerationState() {
        state.$isGenerating
            .receive(on: RunLoop.main)
            .sink { [weak self] generating in
                self?.statusItem.button?.image = MenuBarIcon.image(generating: generating)
            }
            .store(in: &cancellables)
    }

    private func observeShortcutChanges() {
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: .prompteraShortcutDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.configureShortcut() }
        }
    }

    private func configureShortcut() {
        hotkeyManager.unregister()
        guard shortcutStore.isEnabled else { return }
        hotkeyManager.register(shortcutStore.shortcut) { [weak self] in
            self?.togglePopover()
        }
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
