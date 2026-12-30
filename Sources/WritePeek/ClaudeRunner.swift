import Foundation

/// Runs the `claude` command with the person's own Claude Code sign-in.
/// One process is started ahead of time while the buttons are on screen, so
/// that a press does not wait for it to start. It is sent nothing until then.
@MainActor
final class ClaudeRunner {
    private final class Session: @unchecked Sendable { // used on the main thread only
        let process = Process()
        let input = Pipe(), output = Pipe(), errors = Pipe()
        let model: ClaudeModel
        var parser = StreamParser()
        var stderr = ""
        var onEvent: ((StreamParser.Event) -> Void)?
        var ended = false

        init(model: ClaudeModel) { self.model = model }
    }

    private var spare: Session?
    private var spareTimer: Timer?
    private var current: Session?
    private var timeout: Timer?
    private static var found: URL?

    // MARK: Finding claude

    static func locate() -> URL? {
        if let found, FileManager.default.isExecutableFile(atPath: found.path) { return found }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let node = "\(home)/.nvm/versions/node"
        let versions = ((try? FileManager.default.contentsOfDirectory(atPath: node)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        let places = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude",
                      "\(home)/.npm-global/bin/claude", "\(home)/.volta/bin/claude", "\(home)/.bun/bin/claude"] + versions.map { "\(node)/\($0)/bin/claude" }
        found = places.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
        return found
    }

    private static let workFolder: URL = {
        // An empty folder of its own, so that no project's files or instructions are picked up.
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WritePeek/work", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    // MARK: Starting

    private func launch(_ model: ClaudeModel) throws -> Session {
        guard let claude = Self.locate() else { throw RewriteError.missing }
        let session = Session(model: model)
        let process = session.process
        process.executableURL = claude
        var arguments = [
            "-p", "--model", model.rawValue, "--system-prompt", Prompt.system,
            "--safe-mode", "--tools", "", "--strict-mcp-config", "--no-session-persistence",
            "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
        ]
        if model != .haiku { arguments += ["--effort", "low"] }
        process.arguments = arguments
        process.currentDirectoryURL = Self.workFolder
        let own = ProcessInfo.processInfo.environment
        var environment = ["PATH": "\(claude.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        for key in ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG"] { environment[key] = own[key] }
        process.environment = environment
        process.standardInput = session.input
        process.standardOutput = session.output
        process.standardError = session.errors

        session.output.fileHandleForReading.readabilityHandler = { [weak self, weak session] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                guard let self, let session else { return }
                if data.isEmpty {
                    // The error text comes through another pipe and may be a moment behind.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.ended(session) }
                } else { session.parser.feed(data).forEach { session.onEvent?($0) } }
            }
        }
        session.errors.fileHandleForReading.readabilityHandler = { [weak session] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { session?.stderr += String(decoding: data, as: UTF8.self) }
        }
        try process.run()
        return session
    }

    /// Output closed. If no result came, the error text is all there is to go by.
    private func ended(_ session: Session) {
        guard !session.ended else { return }
        session.ended = true
        if spare === session { spare = nil }
        session.onEvent?(.finished(.failure(.from(status: nil, detail: session.stderr))))
    }

    private func stop(_ session: Session?) {
        guard let session else { return }
        session.onEvent = nil
        session.ended = true
        try? session.input.fileHandleForWriting.close()
        if session.process.isRunning { session.process.terminate() }
    }

    func warmUp(_ model: ClaudeModel) {
        spareTimer?.invalidate()
        spareTimer = Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.coolDown() }
        }
        if let spare, spare.model == model, spare.process.isRunning { return }
        stop(spare)
        spare = try? launch(model)
    }

    func coolDown() {
        spareTimer?.invalidate()
        stop(spare)
        spare = nil
    }

    // MARK: Rewriting

    /// `onText` gets the whole answer so far. `onEnd` is called once, or never if this is cancelled.
    func rewrite(message: String, model: ClaudeModel, onText: @escaping (String) -> Void, onEnd: @escaping (Result<String, RewriteError>) -> Void) {
        cancel()
        let session: Session
        do {
            if let ready = spare, ready.model == model, ready.process.isRunning { session = ready } else { session = try launch(model) }
        } catch let error as RewriteError { return onEnd(.failure(error)) } catch { return onEnd(.failure(.failed(error.localizedDescription))) }
        if spare === session { spare = nil } // each process answers once, so no text carries over to the next
        current = session

        var soFar = ""
        session.onEvent = { [weak self, weak session] event in
            switch event {
            case .text(let more):
                soFar += more
                onText(soFar)
            case .retrying(let attempt, let status):
                // Left alone, Claude Code keeps trying for minutes.
                guard attempt >= 3, status == nil, let self, let session, self.current === session else { return }
                self.cancel()
                onEnd(.failure(.failed("")))
            case .finished(let result):
                guard let self, let session, self.current === session else { return }
                self.current = nil
                self.timeout?.invalidate()
                self.stop(session)
                onEnd(result)
            }
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.current === session else { return }
                self.cancel()
                onEnd(.failure(.timedOut))
            }
        }
        let line: [String: Any] = ["type": "user", "message": ["role": "user", "content": message]]
        guard var data = try? JSONSerialization.data(withJSONObject: line) else { return }
        data.append(0x0A)
        let writer = session.input.fileHandleForWriting
        DispatchQueue.global(qos: .userInitiated).async {
            try? writer.write(contentsOf: data)
            try? writer.close()
        }
    }

    func cancel() {
        timeout?.invalidate()
        stop(current)
        current = nil
    }
}
