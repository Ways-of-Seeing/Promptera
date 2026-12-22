import Foundation
import Observation

/// Modifier keys for a global shortcut, independent of AppKit/Carbon.
public struct ShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = ShortcutModifiers(rawValue: 1 << 0)
    public static let shift = ShortcutModifiers(rawValue: 1 << 1)
    public static let option = ShortcutModifiers(rawValue: 1 << 2)
    public static let control = ShortcutModifiers(rawValue: 1 << 3)
}

/// Global hotkey presets that toggle the Promptera window from anywhere.
public enum GlobalShortcut: String, CaseIterable, Identifiable, Codable, Sendable {
    case commandShiftP
    case optionCommandP
    case controlOptionP

    public var id: String { rawValue }

    /// Virtual key code for the "P" key (`kVK_ANSI_P`).
    public var keyCode: UInt32 { 0x23 }

    public var modifiers: ShortcutModifiers {
        switch self {
        case .commandShiftP: return [.command, .shift]
        case .optionCommandP: return [.option, .command]
        case .controlOptionP: return [.control, .option]
        }
    }

    public var displayName: String {
        switch self {
        case .commandShiftP: return "⌘⇧P"
        case .optionCommandP: return "⌥⌘P"
        case .controlOptionP: return "⌃⌥P"
        }
    }
}

/// Persists the user's global shortcut preference and broadcasts changes so the
/// menu bar controller can re-register the hotkey immediately.
@Observable
public final class ShortcutStore {
    public static let shared = ShortcutStore()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let enabledKey = "promptera_shortcut_enabled"
    @ObservationIgnored private let shortcutKey = "promptera_shortcut"

    public var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: enabledKey)
            broadcastChange()
        }
    }

    public var shortcut: GlobalShortcut {
        didSet {
            defaults.set(shortcut.rawValue, forKey: shortcutKey)
            broadcastChange()
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: enabledKey) as? Bool ?? true
        self.shortcut = defaults.string(forKey: shortcutKey)
            .flatMap(GlobalShortcut.init(rawValue:)) ?? .commandShiftP
    }

    private func broadcastChange() {
        NotificationCenter.default.post(name: .prompteraShortcutDidChange, object: nil)
    }
}

public extension Notification.Name {
    static let prompteraShortcutDidChange = Notification.Name("prompteraShortcutDidChange")
}
