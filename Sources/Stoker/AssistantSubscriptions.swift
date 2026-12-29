import Foundation

/// A vendor's own command line tool, used to reach models that are part of a
/// subscription. Stoker starts the unmodified program. The user signs in there,
/// and Stoker never reads or stores those credentials.
enum SubscriptionTool: CaseIterable {
    case claude, codex

    struct Status: Equatable {
        enum Account: Equatable { case signedOut, subscription, other }
        let account: Account
        var plan = ""
    }

    var name: String { self == .claude ? "Claude Code" : "Codex" }
    var command: String { self == .claude ? "claude" : "codex" }
    var vendor: String { self == .claude ? "Anthropic" : "OpenAI" }
    var signIn: String { self == .claude ? "claude auth login" : "codex login" }
    var setupGuide: URL {
        URL(string: self == .claude ? "https://code.claude.com/docs/en/setup" : "https://learn.chatgpt.com/docs/codex/cli")!
    }

    /// Apps started from Finder don't get the shell's PATH.
    var candidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return (["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            + (self == .claude ? ["\(home)/.claude/local"] : [])
            + ["\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin"]).map { $0 + "/" + command }
    }

    func locate(_ path: String, candidates: [String]? = nil) throws -> URL {
        func usable(_ path: String) -> Bool {
            var folder: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue
                && FileManager.default.isExecutableFile(atPath: path)
        }
        let chosen = (path.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        if !chosen.isEmpty {
            guard chosen.hasPrefix("/"), usable(chosen) else {
                throw AssistantIssue("Unter „\(chosen)“ liegt kein ausführbares Programm.", "There is no executable program at “\(chosen)”.")
            }
            return URL(fileURLWithPath: chosen)
        }
        guard let found = (candidates ?? self.candidates).first(where: usable) else {
            throw AssistantIssue("\(name) wurde nicht gefunden. Installiere es oder gib in den Modelleinstellungen den Pfad zum Programm an.",
                "\(name) wasn’t found. Install it or enter the path to the program in Model Settings.")
        }
        return URL(fileURLWithPath: found)
    }

    /// Checked before sending. The value becomes a command line argument.
    static func validModel(_ model: String) -> Bool {
        model.isEmpty || model.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:/\[\]-]*$"#, options: .regularExpression) != nil
    }

    // MARK: Questions

    /// Codex features that could run commands, read files or load personal add-ons.
    static let blockedFeatures = ["shell_tool", "unified_exec", "code_mode", "code_mode_host", "hooks", "plugins", "apps",
                                  "browser_use", "computer_use", "in_app_browser", "image_generation", "view_image",
                                  "goals", "sleep_tool", "multi_agent", "memories"]

    static let claudeLimits = ["--tools", "", "--safe-mode", "--restricted", "--strict-mcp-config",
                               "--disable-slash-commands", "--no-session-persistence"]

    /// Service definitions are untrusted text, so the model gets no tools and none
    /// of the user's add-ons. `--restricted` also matters without tools: Claude Code
    /// attaches files that are mentioned as @path, and it limits this to the working
    /// folder, which is empty.
    func arguments(model: String, guidance: String, features: Set<String> = []) throws -> [String] {
        guard Self.validModel(model) else {
            throw AssistantIssue("Ungültiger Modellname.", "Invalid model name.")
        }
        switch self {
        case .claude:
            return ["-p", "--output-format", "json"] + Self.claudeLimits + ["--system-prompt", guidance]
                + (model.isEmpty ? [] : ["--model", model])
        case .codex:
            // Without this switch, the model could read files on this Mac.
            guard features.contains("shell_tool") else { throw outdated }
            return ["exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check",
                    "--sandbox", "read-only", "--web-search", "disabled", "-c", "approval_policy=\"never\""]
                + Self.blockedFeatures.filter(features.contains).flatMap { ["--disable", $0] }
                + (model.isEmpty ? [] : ["--model", model]) + ["-"]
        }
    }

    static func features(from output: String) -> Set<String> {
        Set(output.split(separator: "\n").compactMap { line in
            line.contains(" removed ") ? nil : line.split(separator: " ").first.map(String.init)
        })
    }

    func answer(from result: ToolResult) throws -> String {
        var text: String?
        var failure: String?
        switch self {
        case .claude:
            let object = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? Fields
            if object?["is_error"] as? Bool == false { text = object?["result"] as? String }
            else { failure = object?["result"] as? String }
        case .codex:
            for line in result.output.split(separator: "\n") {
                guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? Fields else { continue }
                if let item = event["item"] as? Fields, item["type"] as? String == "agent_message" {
                    // Progress messages come first. The last message is the answer.
                    text = item["text"] as? String
                } else if event["type"] as? String == "turn.failed" {
                    failure = (event["error"] as? Fields)?["message"] as? String
                }
            }
        }
        if result.status == 0, failure == nil, let text, !text.isEmpty { return text }
        throw issue(failure ?? (result.status == 0 ? "" : result.errors))
    }

    private var outdated: AssistantIssue {
        AssistantIssue("Diese Version von \(name) wird nicht unterstützt. Aktualisiere das Programm und versuche es erneut.",
            "This version of \(name) isn’t supported. Update the program and try again.")
    }

    private func issue(_ text: String) -> AssistantIssue {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.localizedCaseInsensitiveContains("not logged in") {
            return AssistantIssue("\(name) ist nicht angemeldet. Führe im Terminal „\(signIn)“ aus.",
                "\(name) isn’t signed in. Run “\(signIn)” in Terminal.")
        }
        if ["unknown option", "unexpected argument", "unknown feature"].contains(where: text.lowercased().contains) { return outdated }
        if text.isEmpty { return AssistantIssue("Das Modell hat keinen Antworttext geliefert.", "The model returned no response text.") }
        return AssistantIssue("\(name) meldet: \(text.suffix(600))", "\(name) reports: \(text.suffix(600))")
    }

    // MARK: Account and models

    var statusArguments: [String] { self == .claude ? ["auth", "status"] : ["login", "status"] }

    func status(from result: ToolResult) throws -> Status {
        switch self {
        case .claude:
            guard let object = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? Fields,
                  let signedIn = object["loggedIn"] as? Bool else { throw issue(result.errors) }
            guard signedIn else { return Status(account: .signedOut) }
            guard object["authMethod"] as? String == "claude.ai" else { return Status(account: .other) }
            return Status(account: .subscription, plan: (object["subscriptionType"] as? String ?? "").capitalized)
        case .codex:
            let text = result.output + result.errors
            if text.localizedCaseInsensitiveContains("not logged in") { return Status(account: .signedOut) }
            guard result.status == 0 else { throw issue(text) }
            return Status(account: text.contains("ChatGPT") ? .subscription : .other)
        }
    }

    /// Lists the models of the signed-in account without asking any of them a question.
    func models(_ program: URL) async throws -> [SubscriptionModel] {
        switch self {
        case .claude:
            // The start request that Anthropic's Agent SDK uses as well.
            let request = #"{"type":"control_request","request_id":"models","request":{"subtype":"initialize"}}"# + "\n"
            let arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose"] + Self.claudeLimits
            return try models(from: await ToolRunner.run(program, arguments, input: request, timeout: 30).output)
        case .codex:
            return try models(from: await ToolRunner.run(program, ["debug", "models"], timeout: 30).output)
        }
    }

    func models(from output: String) throws -> [SubscriptionModel] {
        func object(_ text: some StringProtocol) -> Fields? {
            try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Fields
        }
        var models = [SubscriptionModel]()
        switch self {
        case .claude:
            let reply = output.split(separator: "\n").lazy.compactMap { object($0) }.first { $0["type"] as? String == "control_response" }
            let entries = ((reply?["response"] as? Fields)?["response"] as? Fields)?["models"] as? [Fields] ?? []
            let standard = entries.first { $0["value"] as? String == "default" }?["resolvedModel"] as? String
            for entry in entries {
                guard let id = entry["value"] as? String, id != "default" else { continue }
                models.append(SubscriptionModel(id: id, name: entry["displayName"] as? String ?? id,
                                                additional: entry["overflow"] as? Bool == true,
                                                standard: standard != nil && entry["resolvedModel"] as? String == standard))
            }
        case .codex:
            for entry in object(output)?["models"] as? [Fields] ?? [] where entry["visibility"] as? String == "list" {
                guard let id = entry["slug"] as? String else { continue }
                models.append(SubscriptionModel(id: id, name: entry["display_name"] as? String ?? id))
            }
        }
        models.removeAll { !Self.validModel($0.id) }
        guard !models.isEmpty else {
            throw AssistantIssue("\(name) hat keine Modellliste geliefert. Aktualisiere das Programm und versuche es erneut.",
                "\(name) didn’t return a list of models. Update the program and try again.")
        }
        return models
    }

    /// Codex always adds this file to a question, so the review has to show it.
    func personalInstructions(folder: URL? = nil) -> (path: String, text: String)? {
        guard self == .codex else { return nil }
        let folder = folder ?? ToolRunner.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        for name in ["AGENTS.override.md", "AGENTS.md"] {
            let file = folder.appendingPathComponent(name)
            if let text = try? String(contentsOf: file, encoding: .utf8),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (file.path, text) }
        }
        return nil
    }
}

struct SubscriptionModel: Equatable, Identifiable {
    let id: String
    let name: String
    /// Older versions that the vendor's own menu also keeps in a second list.
    var additional = false
    /// The model behind the default of this account, if the tool reveals it.
    var standard = false
}

/// One question to a subscription tool, ready to be sent after the review.
struct SubscriptionCall {
    let tool: SubscriptionTool
    let program: URL
    let model: String
    let guidance: String
    let input: String

    func send() async throws -> String {
        var features = Set<String>()
        if tool == .codex {
            let list = try await ToolRunner.run(program, ["features", "list"], timeout: 20)
            features = SubscriptionTool.features(from: list.output)
        }
        let arguments = try tool.arguments(model: model, guidance: guidance, features: features)
        return try tool.answer(from: await ToolRunner.run(program, arguments, input: input, timeout: 300))
    }
}

struct ToolResult {
    let status: Int32
    let output: String
    let errors: String
}

enum ToolRunner {
    /// API keys from the environment are deliberately not passed on. They would take
    /// precedence over the subscription and cause extra costs.
    static var environment: [String: String] {
        let passed = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "CLAUDE_CONFIG_DIR", "CODEX_HOME",
                      "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY", "SSL_CERT_FILE", "NODE_EXTRA_CA_CERTS"]
        return ProcessInfo.processInfo.environment.filter { passed.contains($0.key) }
    }

    /// Runs in a new, empty folder. Cancelling the task or reaching the time limit
    /// ends the program.
    static func run(_ program: URL, _ arguments: [String], input: String = "", timeout: TimeInterval) async throws -> ToolResult {
        guard !snapshotMode else { throw AssistantIssue("Im Vorschaumodus sind Anfragen deaktiviert.", "Requests are disabled in preview mode.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Stoker-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }

        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = folder
        // Tools installed with npm are scripts that look for Node.js next to them.
        process.environment = environment.merging(["PATH": program.deletingLastPathComponent().path
            + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]) { $1 }
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // A program that exits early must not end Stoker with SIGPIPE.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let stop = ToolStop(process)
        return try await withTaskCancellationHandler {
            let ended = AsyncStream<Void> { done in
                process.terminationHandler = { _ in done.finish() }
            }
            try Task.checkCancellation()
            try process.run()
            stop.started()
            // Read and write at the same time, or full pipes would block both sides.
            async let output = read(stdout)
            async let errors = read(stderr)
            async let written: Void = write(input, to: stdin)
            let limit = Task {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                stop.now(timedOut: true)
            }
            defer { limit.cancel() }
            for await _ in ended {}
            let result = await (output, errors, written)
            try Task.checkCancellation()
            guard !stop.timedOut else {
                throw AssistantIssue("\(program.lastPathComponent) hat nicht rechtzeitig geantwortet.",
                    "\(program.lastPathComponent) didn’t respond in time.")
            }
            return ToolResult(status: process.terminationStatus, output: result.0, errors: result.1)
        } onCancel: {
            stop.now()
        }
    }

    private static func read(_ pipe: Pipe) async -> String {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            }
        }
    }

    private static func write(_ text: String, to pipe: Pipe) async {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                try? pipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
                try? pipe.fileHandleForWriting.close()
                done.resume()
            }
        }
    }
}

/// Ends the process from any thread, even if the request comes before it started.
private final class ToolStop: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var running = false
    private var requested = false
    private var expired = false

    init(_ process: Process) { self.process = process }

    var timedOut: Bool { lock.withLock { expired } }

    func started() {
        let stop = lock.withLock { () -> Bool in
            running = true
            return requested
        }
        if stop { end() }
    }

    func now(timedOut: Bool = false) {
        let stop = lock.withLock { () -> Bool in
            requested = true
            if timedOut { expired = true }
            return running
        }
        if stop { end() }
    }

    private func end() {
        guard process.isRunning else { return }
        process.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}
