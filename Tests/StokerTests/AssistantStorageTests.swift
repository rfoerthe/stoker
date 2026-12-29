import AppKit
import XCTest
@testable import Stoker

final class AssistantStorageTests: XCTestCase {
    /// Stands in for the login keychain.
    private final class FakeKeychain: @unchecked Sendable {
        var items = [String: AssistantKey]()
        var reads = [String]()
        var failure: Error?

        var store: AssistantKeyStore {
            AssistantKeyStore(read: { provider in
                self.reads.append(provider)
                if let failure = self.failure { throw failure }
                return self.items[provider]
            }, write: { key, provider in
                if let failure = self.failure { throw failure }
                self.items[provider] = key
            })
        }
    }

    private var suite = ""
    private var defaults: UserDefaults!
    private let keychain = FakeKeychain()

    override func setUpWithError() throws {
        suite = "AssistantStorageTests." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    /// Each session represents a new launch of the app.
    @MainActor private func launch() -> AssistantSession {
        AssistantSession(defaults: defaults, keys: keychain.store)
    }

    @MainActor func testSettingsSurviveRelaunchPerProvider() async {
        var session = launch()
        XCTAssertEqual(session.provider, .ollama)
        XCTAssertEqual(session.profile.server, "http://localhost:11434/api")
        session.profile.server = "http://localhost:9999/api"
        session.profile.choices = ["llama", "mistral"]
        session.profile.model = "mistral"
        session.provider = .custom
        session.profile.server = "https://models.example/v1"
        session.profile.model = "example"
        session.profile.key = "secret-value"
        session.saveKeys()

        session = launch()
        XCTAssertEqual(session.provider, .custom)
        XCTAssertEqual(session.profile.server, "https://models.example/v1")
        XCTAssertEqual(session.profile.model, "example")
        XCTAssertTrue(keychain.reads.isEmpty)
        await session.loadKey()
        XCTAssertEqual(session.profile.key, "secret-value")
        session.provider = .ollama
        XCTAssertEqual(session.profile.server, "http://localhost:9999/api")
        XCTAssertEqual(session.profile.choices, ["llama", "mistral"])
        XCTAssertEqual(session.profile.model, "mistral")
    }

    @MainActor func testKeyNeverReachesPreferences() {
        let session = launch()
        session.provider = .openAI
        session.profile.key = "secret-value"
        session.profile.model = "example"
        session.saveKeys()
        XCTAssertEqual(keychain.items["OpenAI"]?.key, "secret-value")
        let stored = defaults.persistentDomain(forName: suite) ?? [:]
        XCTAssertNotNil(stored[AssistantPreferences.profilesKey])
        XCTAssertFalse(String(describing: stored).contains("secret-value"))
    }

    @MainActor func testKeyIsNotUsedForAnotherServer() async {
        var session = launch()
        session.provider = .custom
        session.profile.server = "https://models.example/v1"
        session.profile.key = "secret-value"
        session.saveKeys()
        // The address was saved, but the app stopped before the key was updated.
        session.profile.server = "https://other.example/v1"

        session = launch()
        await session.loadKey()
        XCTAssertEqual(session.profile.server, "https://other.example/v1")
        XCTAssertEqual(session.profile.key, "")
    }

    @MainActor func testHostedProviderKeepsItsOfficialAddress() {
        defaults.set("OpenAI", forKey: AssistantPreferences.providerKey)
        defaults.set(["OpenAI": ["server": "https://other.example", "model": "example"]], forKey: AssistantPreferences.profilesKey)
        let session = launch()
        XCTAssertEqual(session.profile.server, "https://api.openai.com/v1")
        XCTAssertEqual(session.profile.model, "example")
    }

    @MainActor func testInvalidPreferencesFallBackToDefaults() {
        defaults.set("Unknown", forKey: AssistantPreferences.providerKey)
        defaults.set(["Ollama": "invalid", "Perplexity": ["choices": 7]] as Fields, forKey: AssistantPreferences.profilesKey)
        let session = launch()
        XCTAssertEqual(session.provider, .ollama)
        XCTAssertEqual(session.profile.server, "http://localhost:11434/api")
        session.provider = .perplexity
        XCTAssertEqual(session.profile.model, "sonar")
    }

    @MainActor func testRemovingAKeyAndQuittingWithAnOpenSheet() async {
        let session = launch()
        session.provider = .google
        session.profile.key = "secret-value"
        XCTAssertNil(keychain.items["Gemini"])
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(keychain.items["Gemini"]?.key, "secret-value")
        session.profile.key = ""
        session.saveKeys()
        XCTAssertNil(keychain.items["Gemini"])
    }

    @MainActor func testKeychainFailureKeepsTheKeyAndAsksOnlyOnce() async {
        keychain.items["OpenAI"] = AssistantKey(server: "https://api.openai.com/v1", key: "secret-value")
        keychain.failure = Problem("Access denied")
        let session = launch()
        session.provider = .openAI
        await session.loadKey()
        await session.loadKey()
        XCTAssertEqual(keychain.reads, ["OpenAI"])
        XCTAssertTrue(session.notice?.message.contains("Access denied") == true)
        session.saveKeys()
        XCTAssertNotNil(keychain.items["OpenAI"])
        // A failed save stays pending, so the next attempt can succeed.
        session.profile.key = "new-value"
        session.saveKeys()
        XCTAssertEqual(session.profile.key, "new-value")
        keychain.failure = nil
        session.saveKeys()
        XCTAssertEqual(keychain.items["OpenAI"]?.key, "new-value")
    }

    @MainActor func testLoadingDoesNotReplaceANewlyEnteredKey() async {
        keychain.items["OpenAI"] = AssistantKey(server: "https://api.openai.com/v1", key: "old-value")
        let session = launch()
        session.provider = .openAI
        session.profile.key = "new-value"
        await session.loadKey()
        XCTAssertEqual(session.profile.key, "new-value")
        session.profile.key = ""
        await session.loadKey()
        XCTAssertEqual(session.profile.key, "")
    }
}
