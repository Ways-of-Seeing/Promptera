import XCTest
@testable import PrompteraKit

final class LLMProviderKindTests: XCTestCase {
    func testAllKindsHaveDistinctDefaultURLs() {
        let urls = Set(LLMProviderKind.allCases.map { $0.defaultBaseURL.absoluteString })
        XCTAssertEqual(urls.count, LLMProviderKind.allCases.count)
    }

    func testExpectedDefaultURLs() {
        XCTAssertEqual(LLMProviderKind.ollama.defaultBaseURL.absoluteString, "http://127.0.0.1:11434")
        XCTAssertEqual(LLMProviderKind.lmStudio.defaultBaseURL.absoluteString, "http://127.0.0.1:1234")
        XCTAssertEqual(LLMProviderKind.openAICompatible.defaultBaseURL.absoluteString, "http://127.0.0.1:8000")
    }

    func testOnlyOllamaSupportsModelPull() {
        XCTAssertTrue(LLMProviderKind.ollama.supportsModelPull)
        XCTAssertFalse(LLMProviderKind.lmStudio.supportsModelPull)
        XCTAssertFalse(LLMProviderKind.openAICompatible.supportsModelPull)
    }

    func testDisplayNamesAreNonEmpty() {
        for kind in LLMProviderKind.allCases {
            XCTAssertFalse(kind.displayName.isEmpty)
            XCTAssertFalse(kind.helpText.isEmpty)
        }
    }
}

final class GlobalShortcutTests: XCTestCase {
    func testAllShortcutsUsePKeyAndHaveDisplayName() {
        for shortcut in GlobalShortcut.allCases {
            XCTAssertEqual(shortcut.keyCode, 0x23)
            XCTAssertFalse(shortcut.displayName.isEmpty)
            XCTAssertFalse(shortcut.modifiers.isEmpty)
        }
    }

    func testCommandShiftPModifiers() {
        let modifiers = GlobalShortcut.commandShiftP.modifiers
        XCTAssertTrue(modifiers.contains(.command))
        XCTAssertTrue(modifiers.contains(.shift))
        XCTAssertFalse(modifiers.contains(.option))
        XCTAssertEqual(GlobalShortcut.commandShiftP.displayName, "⌘⇧P")
    }

    func testShortcutStorePersistsChoices() {
        let suiteName = "promptera.tests.shortcut.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ShortcutStore(defaults: defaults)
        XCTAssertTrue(store.isEnabled)
        XCTAssertEqual(store.shortcut, .commandShiftP)

        store.isEnabled = false
        store.shortcut = .controlOptionP

        let reloaded = ShortcutStore(defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertEqual(reloaded.shortcut, .controlOptionP)
    }
}

final class OpenAICompatibleClientTests: XCTestCase {
    func testSetAndReadBaseURL() async {
        let client = OpenAICompatibleClient(baseURL: URL(string: "http://127.0.0.1:1234")!)
        let initial = await client.currentBaseURL()
        XCTAssertEqual(initial.absoluteString, "http://127.0.0.1:1234")

        await client.setBaseURL(URL(string: "http://127.0.0.1:9999")!)
        let updated = await client.currentBaseURL()
        XCTAssertEqual(updated.absoluteString, "http://127.0.0.1:9999")
    }

    func testConformsToLLMProvider() {
        let client = OpenAICompatibleClient(baseURL: URL(string: "http://127.0.0.1:1234")!)
        let provider: any LLMProvider = client
        XCTAssertNotNil(provider)
    }
}

@MainActor
final class PrompteraStateProviderTests: XCTestCase {
    func testDefaultProviderIsOllama() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "promptera_provider_kind")

        let client = OllamaClient(baseURL: URL(string: "http://127.0.0.1:11434")!)
        let state = PrompteraState(ollamaClient: client, autoRefresh: false)

        XCTAssertEqual(state.providerKind, .ollama)
        XCTAssertTrue(state.activeProvider is OllamaClient)
    }

    func testPersistedProviderIsLoaded() {
        let defaults = UserDefaults.standard
        defaults.set(LLMProviderKind.lmStudio.rawValue, forKey: "promptera_provider_kind")
        defer { defaults.removeObject(forKey: "promptera_provider_kind") }

        let client = OllamaClient(baseURL: URL(string: "http://127.0.0.1:11434")!)
        let state = PrompteraState(ollamaClient: client, autoRefresh: false)

        XCTAssertEqual(state.providerKind, .lmStudio)
        XCTAssertTrue(state.activeProvider is OpenAICompatibleClient)
    }
}
