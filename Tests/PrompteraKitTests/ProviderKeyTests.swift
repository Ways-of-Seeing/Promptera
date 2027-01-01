import XCTest
@testable import PrompteraKit

final class ProviderKeyTests: XCTestCase {
    private let local = URL(string: "http://127.0.0.1:8000")!
    private let other = URL(string: "http://127.0.0.1:9000")!

    func testEndpointChangeDropsExplicitAuthorization() async throws {
        let client = OpenAICompatibleClient(baseURL: local, apiKey: "sample")
        let first = try await client.makeRequest(path: "v1/models")
        XCTAssertEqual(first.value(forHTTPHeaderField: "Authorization"), "Bearer sample")
        await client.setBaseURL(other)
        let second = try await client.makeRequest(path: "v1/chat/completions")
        XCTAssertNil(second.value(forHTTPHeaderField: "Authorization"))
    }
}

private actor MemoryKeys: ProviderKeyStore {
    private var keys: [URL: String] = [:]
    func read(for endpoint: URL) -> String? { keys[endpoint] }
    func write(_ value: String?, for endpoint: URL) { keys[endpoint] = value }
}

extension ProviderKeyTests {
    func testKeySurvivesClientRecreationAndCanBeReplacedAndRemoved() async throws {
        let store = MemoryKeys()
        let client = OpenAICompatibleClient(baseURL: local, keyStore: store)
        try await client.updateKey(" example ", for: local)
        let restored = OpenAICompatibleClient(baseURL: local, keyStore: store)
        let models = try await restored.makeRequest(path: "v1/models")
        XCTAssertEqual(models.value(forHTTPHeaderField: "Authorization"), "Bearer example")
        try await restored.updateKey("changed", for: local)
        let chat = try await client.makeRequest(path: "v1/chat/completions")
        XCTAssertEqual(chat.value(forHTTPHeaderField: "Authorization"), "Bearer changed")
        try await client.updateKey(nil, for: local)
        let empty = try await restored.makeRequest(path: "v1/models")
        XCTAssertNil(empty.value(forHTTPHeaderField: "Authorization"))
    }

    func testKeysStayWithExactEndpointAndProvider() async throws {
        let store = MemoryKeys()
        let client = OpenAICompatibleClient(baseURL: local, keyStore: store)
        try await client.updateKey("sample", for: local)
        for url in [other, local.appendingPathComponent("other")] {
            await client.setBaseURL(url)
            let request = try await client.makeRequest(path: "v1/models")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
        do {
            try await client.updateKey("stale", for: local)
            XCTFail("The editor still points at the previous endpoint")
        } catch ProviderKeyError.unsupportedEndpoint {}
        let lmStudio = OpenAICompatibleClient(baseURL: local)
        let plain = try await lmStudio.makeRequest(path: "v1/models")
        XCTAssertNil(plain.value(forHTTPHeaderField: "Authorization"))
        await client.setBaseURL(local)
        let original = try await client.makeRequest(path: "v1/models")
        XCTAssertEqual(original.value(forHTTPHeaderField: "Authorization"), "Bearer sample")
    }

    func testInvalidValuesNeverReplaceAStoredKey() async throws {
        let store = MemoryKeys()
        let client = OpenAICompatibleClient(baseURL: local, keyStore: store)
        try await client.updateKey("sample", for: local)
        for invalid in ["  ", "two words", "first\nsecond"] {
            do {
                try await client.updateKey(invalid, for: local)
                XCTFail("Expected invalid input")
            } catch ProviderKeyError.invalidKey {}
        }
        let saved = await store.read(for: local)
        XCTAssertEqual(saved, "sample")
    }

    func testOnlyHTTPSAndLocalHTTPAcceptKeys() throws {
        for value in ["http://localhost:8080", "http://[::1]:9000", "https://example.org/api"] {
            XCTAssertTrue(OpenAICompatibleClient.supportsKey(try XCTUnwrap(URL(string: value))))
        }
        for value in ["http://example.org", "https://user@localhost", "https://example.org/?x=1",
                      "https://example.org/#frag", "file:///some/path"] {
            XCTAssertFalse(OpenAICompatibleClient.supportsKey(try XCTUnwrap(URL(string: value))))
        }
    }
}
