import XCTest
@testable import Stoker

final class AssistantSubscriptionTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AssistantSubscriptionTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Stands in for the real tools, so tests never contact a provider.
    private func program(_ name: String = "tool", _ script: String) throws -> URL {
        let file = folder.appendingPathComponent(name)
        try ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    private func result(_ output: String, errors: String = "", status: Int32 = 0) -> ToolResult {
        ToolResult(status: status, output: output, errors: errors)
    }

    private func message(_ body: () throws -> Void) -> String {
        var text = ""
        XCTAssertThrowsError(try body()) { text = $0.localizedDescription }
        return text
    }

    // MARK: Safety

    func testClaudeGetsNoToolsAndNoPersonalAddOns() throws {
        let arguments = try SubscriptionTool.claude.arguments(model: "sonnet", guidance: "Guidance")
        let tools = try XCTUnwrap(arguments.firstIndex(of: "--tools"))
        XCTAssertEqual(arguments[tools + 1], "")
        for flag in ["--safe-mode", "--restricted", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"] {
            XCTAssertTrue(arguments.contains(flag), flag)
        }
        XCTAssertEqual(Array(arguments.suffix(2)), ["--model", "sonnet"])
        XCTAssertFalse(try SubscriptionTool.claude.arguments(model: "", guidance: "Guidance").contains("--model"))
    }

    func testCodexDisablesKnownFeaturesOnly() throws {
        let features = SubscriptionTool.features(from: """
        shell_tool     stable             true
        hooks          stable             true
        goals          removed            true
        """)
        XCTAssertEqual(features, ["shell_tool", "hooks"])
        let arguments = try SubscriptionTool.codex.arguments(model: "", guidance: "", features: features)
        let disabled = zip(arguments, arguments.dropFirst()).filter { $0.0 == "--disable" }.map(\.1)
        XCTAssertEqual(disabled, ["shell_tool", "hooks"])
        for flag in ["--ephemeral", "--ignore-user-config", "--ignore-rules", "read-only"] {
            XCTAssertTrue(arguments.contains(flag), flag)
        }
        XCTAssertEqual(arguments.last, "-")
    }

    func testCodexIsNotUsedIfItsShellCannotBeDisabled() {
        XCTAssertThrowsError(try SubscriptionTool.codex.arguments(model: "", guidance: "", features: ["hooks"]))
    }

    func testModelNamesCannotBecomeOptions() {
        for name in ["sonnet", "gpt-6.3-astra", "claude-sonnet-5-6[1m]", ""] { XCTAssertTrue(SubscriptionTool.validModel(name), name) }
        for name in ["--tools=default", "-m", "a b", "a\nb"] { XCTAssertFalse(SubscriptionTool.validModel(name), name) }
    }

    func testQuestionTravelsThroughStandardInputOnly() async throws {
        let tool = try program("claude", """
        input=$(cat)
        case "$*" in *secret-value*) leaked=yes ;; *) leaked=no ;; esac
        case "$input" in *secret-value*) received=yes ;; *) received=no ;; esac
        printf '{"is_error":false,"result":"leaked=%s received=%s files=%s"}' "$leaked" "$received" "$(ls -A | wc -l | tr -d ' ')"
        """)
        let call = SubscriptionCall(tool: .claude, program: tool, model: "sonnet", guidance: "Guidance", input: "secret-value")
        let answer = try await call.send()
        XCTAssertEqual(answer, "leaked=no received=yes files=0")
    }

    func testAPIKeysAreNotPassedOn() async throws {
        setenv("ANTHROPIC_API_KEY", "secret-value", 1)
        defer { unsetenv("ANTHROPIC_API_KEY") }
        let output = try await ToolRunner.run(program("tool", "/usr/bin/env"), [], timeout: 10).output
        XCTAssertTrue(output.contains("HOME="))
        XCTAssertFalse(output.contains("secret-value"))
    }

    func testReviewShowsInstructionsAddedByCodex() throws {
        XCTAssertNil(SubscriptionTool.codex.personalInstructions(folder: folder))
        try "General".write(to: folder.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(SubscriptionTool.codex.personalInstructions(folder: folder)?.text, "General")
        try "Override".write(to: folder.appendingPathComponent("AGENTS.override.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(SubscriptionTool.codex.personalInstructions(folder: folder)?.text, "Override")
        XCTAssertNil(SubscriptionTool.claude.personalInstructions(folder: folder))
    }

    // MARK: Running programs

    func testLargeInputAndOutputDoNotBlock() async throws {
        let text = String(repeating: "0123456789abcdef", count: 40_000)
        let echoed = try await ToolRunner.run(program("tool", "tee /dev/stderr"), [], input: text, timeout: 20)
        XCTAssertEqual(echoed.output, text)
        XCTAssertEqual(echoed.errors, text)
    }

    func testProgramThatIgnoresItsInput() async throws {
        let ended = try await ToolRunner.run(program("tool", "exec 0<&-; exit 3"), [], input: String(repeating: "x", count: 500_000), timeout: 10)
        XCTAssertEqual(ended.status, 3)
    }

    func testTimeLimitAndCancelEndTheProgram() async throws {
        let slow = try program("tool", "exec /bin/sleep 30")
        let start = Date()
        do {
            _ = try await ToolRunner.run(slow, [], timeout: 0.3)
            XCTFail("The time limit had no effect")
        } catch { XCTAssertTrue(error is AssistantIssue) }

        let task = Task { try await ToolRunner.run(slow, [], timeout: 30) }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Canceling had no effect")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    func testFindingTheProgram() throws {
        let tool = try program("codex", "exit 0")
        XCTAssertEqual(try SubscriptionTool.codex.locate("", candidates: ["/sample/codex", folder.path, tool.path]).path, tool.path)
        XCTAssertEqual(try SubscriptionTool.codex.locate(" \(tool.path) ").path, tool.path)
        XCTAssertThrowsError(try SubscriptionTool.codex.locate("", candidates: ["/sample/codex"]))
        XCTAssertThrowsError(try SubscriptionTool.codex.locate("/sample/codex"))
        XCTAssertThrowsError(try SubscriptionTool.codex.locate("codex"))
    }

    // MARK: Output

    func testClaudeAnswers() throws {
        XCTAssertEqual(try SubscriptionTool.claude.answer(from: result(#"{"is_error":false,"result":"Hello"}"#)), "Hello")
        let limit = message { _ = try SubscriptionTool.claude.answer(from: result(#"{"is_error":true,"result":"Usage limit reached"}"#, status: 1)) }
        XCTAssertTrue(limit.contains("Usage limit reached"))
        let login = message { _ = try SubscriptionTool.claude.answer(from: result(#"{"is_error":true,"result":"Not logged in · Please run /login"}"#, status: 1)) }
        XCTAssertTrue(login.contains("claude auth login"))
        let old = message { _ = try SubscriptionTool.claude.answer(from: result("", errors: "error: unknown option '--restricted'", status: 1)) }
        XCTAssertTrue(old.contains(L("Aktualisiere", "Update")))
    }

    func testCodexAnswers() throws {
        let events = """
        {"type":"item.completed","item":{"type":"error","message":"Code Mode is unavailable","severity":"warning"}}
        {"type":"item.completed","item":{"type":"agent_message","text":"I’ll check that."}}
        {"type":"item.completed","item":{"type":"agent_message","text":"Hello"}}
        {"type":"turn.completed"}
        """
        XCTAssertEqual(try SubscriptionTool.codex.answer(from: result(events)), "Hello")
        let failed = message {
            _ = try SubscriptionTool.codex.answer(from: result(#"{"type":"turn.failed","error":{"message":"Model not supported"}}"#, status: 1))
        }
        XCTAssertTrue(failed.contains("Model not supported"))
        let login = message { _ = try SubscriptionTool.codex.answer(from: result("", errors: "Error: Not logged in. Run `codex login`", status: 1)) }
        XCTAssertTrue(login.contains(L("nicht angemeldet", "isn’t signed in")))
        XCTAssertThrowsError(try SubscriptionTool.codex.answer(from: result("")))
    }

    func testAccountStatus() throws {
        let claude = SubscriptionTool.claude, codex = SubscriptionTool.codex
        XCTAssertEqual(try claude.status(from: result(#"{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"max"}"#)),
                       .init(account: .subscription, plan: "Max"))
        XCTAssertEqual(try claude.status(from: result(#"{"loggedIn":true,"authMethod":"api_key"}"#)).account, .other)
        XCTAssertEqual(try claude.status(from: result(#"{"loggedIn":false,"authMethod":"none"}"#, status: 1)).account, .signedOut)
        XCTAssertEqual(try codex.status(from: result("", errors: "Logged in using ChatGPT")).account, .subscription)
        XCTAssertEqual(try codex.status(from: result("", errors: "Logged in using an API key - sk-…")).account, .other)
        XCTAssertEqual(try codex.status(from: result("", errors: "Not logged in", status: 1)).account, .signedOut)
        XCTAssertThrowsError(try codex.status(from: result("", errors: "Broken", status: 2)))
    }

    func testCodexModelsLeaveOutHiddenOnes() throws {
        let catalog = """
        {"models":[{"slug":"gpt-b","display_name":"GPT-B","visibility":"list"},{"slug":"gpt-hidden","visibility":"hide"},
        {"slug":"gpt-a","visibility":"list"},{"slug":"--option","visibility":"list"}]}
        """
        XCTAssertEqual(try SubscriptionTool.codex.models(from: catalog),
                       [SubscriptionModel(id: "gpt-b", name: "GPT-B"), SubscriptionModel(id: "gpt-a", name: "gpt-a")])
        XCTAssertThrowsError(try SubscriptionTool.codex.models(from: "{}"))
    }

    private let claudeModels = """
    {"type":"control_response","response":{"subtype":"success","request_id":"models","response":{"models":[\
    {"value":"default","resolvedModel":"claude-opus-9","displayName":"Default"},\
    {"value":"opus","resolvedModel":"claude-opus-9","displayName":"Opus 9"},\
    {"value":"sonnet","resolvedModel":"claude-sonnet-9","displayName":"Sonnet 9"},\
    {"value":"claude-opus-8","resolvedModel":"claude-opus-8","displayName":"Opus 8","overflow":true}]}}}
    """

    func testClaudeModels() throws {
        XCTAssertEqual(try SubscriptionTool.claude.models(from: "Notice\n" + claudeModels), [
            SubscriptionModel(id: "opus", name: "Opus 9", standard: true),
            SubscriptionModel(id: "sonnet", name: "Sonnet 9"),
            SubscriptionModel(id: "claude-opus-8", name: "Opus 8", additional: true)
        ])
        XCTAssertThrowsError(try SubscriptionTool.claude.models(from: ""))
    }

    @MainActor func testSessionLoadsModelsOnceAndKeepsTheSelection() async throws {
        let suite = "AssistantSubscriptionTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tool = try program("claude", "cat > /dev/null\necho run >> '\(folder.path)/runs'\ncat <<'END'\n\(claudeModels)\nEND\n")
        let session = AssistantSession(defaults: defaults, keys: AssistantKeyStore(read: { _ in nil }, write: { _, _ in }))
        session.provider = .claudeCode
        session.profile.server = tool.path
        session.profile.model = "claude-opus-8"
        XCTAssertEqual(session.title(of: session.profile), "claude-opus-8")
        await session.loadModels()
        await session.loadModels()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("runs"), encoding: .utf8), "run\n")
        XCTAssertEqual(session.profile.model, "claude-opus-8")
        XCTAssertEqual(session.title(of: session.profile), "Opus 8")
        XCTAssertEqual(session.profile.choices, ["opus", "sonnet"])
        session.profile.model = ""
        XCTAssertEqual(session.title(of: session.profile), L("Standardmodell", "Default model") + " (Opus 9)")
        XCTAssertNil(session.notice)

        // Another program may offer other models.
        session.profile.server = "/sample/claude"
        XCTAssertEqual(session.models(of: session.profile).map(\.name), ["opus", "sonnet"])
        await session.loadModels()
        XCTAssertNil(session.notice)
        await session.loadModels(again: true)
        XCTAssertNotNil(session.notice)
    }

    @MainActor func testMissingProgramIsReportedUntilItIsInstalled() async throws {
        let suite = "AssistantSubscriptionTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = AssistantSession(defaults: defaults, keys: AssistantKeyStore(read: { _ in nil }, write: { _, _ in }))
        session.provider = .ollama
        XCTAssertNil(session.missingProgram)
        for provider in [AssistantProvider.claudeCode, .chatGPT] {
            let file = folder.appendingPathComponent("later-" + provider.rawValue)
            session.provider = provider
            session.profile.server = file.path
            XCTAssertTrue(try XCTUnwrap(session.missingProgram).message.contains(file.path))
            let waiting = Task { await session.waitForProgram(checkEvery: 0.02) }
            try await Task.sleep(nanoseconds: 60_000_000)
            _ = try program(file.lastPathComponent, "exit 0\n")
            await waiting.value
            XCTAssertNil(session.missingProgram)
        }
    }

    // MARK: Session

    @MainActor func testSettingsSurviveRelaunchAndNeedNoKey() async throws {
        let suite = "AssistantSubscriptionTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keys = AssistantKeyStore(read: { _ in XCTFail("The keychain was read"); return nil }, write: { _, _ in })
        var session = AssistantSession(defaults: defaults, keys: keys)
        session.provider = .claudeCode
        XCTAssertEqual(session.profile.model, "sonnet")
        session.profile.server = "/sample/claude"
        session.profile.model = ""

        session = AssistantSession(defaults: defaults, keys: keys)
        await session.loadKey()
        XCTAssertEqual(session.provider, .claudeCode)
        XCTAssertEqual(session.profile.server, "/sample/claude")
        XCTAssertEqual(session.profile.model, "")
        XCTAssertEqual(session.title(of: session.profile), L("Standardmodell", "Default model"))
    }

    func testEveryProviderCanBeSelected() {
        let listed = AssistantProvider.groups.flatMap(\.providers)
        XCTAssertEqual(Set(listed), Set(AssistantProvider.allCases))
        XCTAssertEqual(listed.count, AssistantProvider.allCases.count)
    }
}
