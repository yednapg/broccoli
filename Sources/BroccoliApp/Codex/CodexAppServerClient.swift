import Foundation

actor CodexAppServerClient {
    nonisolated let events: AsyncStream<CodexJSON>
    private let eventContinuation: AsyncStream<CodexJSON>.Continuation
    private var process: Process?
    private var input: FileHandle?
    private var reader: Task<Void, Never>?
    private var framer = CodexLineFramer()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<CodexJSON, any Error>] = [:]
    private var deadlines: [Int: Task<Void, Never>] = [:]
    private var stopped = false

    init() {
        let stream = AsyncStream<CodexJSON>.makeStream(bufferingPolicy: .bufferingOldest(256))
        events = stream.stream
        eventContinuation = stream.continuation
    }

    static func executableURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        var paths: [String] = []
        if let override = environment["BROCCOLI_CODEX_PATH"], override.hasPrefix("/") { paths.append(override) }
        paths += [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
        ]
        paths += (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/codex" }
        return paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
            .map { URL(fileURLWithPath: $0) }
    }

    func start(executable: URL? = nil, arguments: [String]? = nil) async throws {
        guard process == nil, !stopped else { throw CodexAssistantError.disconnected }
        guard let executable = executable ?? Self.executableURL() else { throw CodexAssistantError.unavailable }
        let child = Process()
        let incoming = Pipe()
        let outgoing = Pipe()
        child.executableURL = executable
        child.arguments = arguments ?? ["app-server", "--listen", "stdio://"]
        child.currentDirectoryURL = FileManager.default.temporaryDirectory
        child.standardInput = outgoing
        child.standardOutput = incoming
        // Diagnostics may contain account context. Do not retain or log them.
        child.standardError = FileHandle.nullDevice
        try child.run()
        process = child
        input = outgoing.fileHandleForWriting
        let handle = incoming.fileHandleForReading
        reader = Task.detached(priority: .userInitiated) { [weak self] in
            defer { try? handle.close() }
            do {
                while !Task.isCancelled {
                    guard let data = try handle.read(upToCount: 65_536), !data.isEmpty else { break }
                    await self?.receive(data)
                }
            } catch { /* Process closure is reported through the same terminal state. */ }
            await self?.stop(error: CodexAssistantError.disconnected)
        }
        _ = try await request("initialize", params: .object([
            "clientInfo": .object(["name": .string("broccoli"), "title": .string("Broccoli"), "version": .string("0.1.0")]),
            "capabilities": .object(["experimentalApi": .bool(true), "explicitGatewayOauth": .bool(true)]),
        ]), timeout: .seconds(15))
        try write(.object(["method": .string("initialized"), "params": .object([:])]))
    }

    func request(_ method: String, params: CodexJSON, timeout: Duration = .seconds(45)) async throws -> CodexJSON {
        try Task.checkCancellation()
        guard !stopped else { throw CodexAssistantError.disconnected }
        nextID += 1
        let id = nextID
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                deadlines[id] = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    await self?.expire(id)
                }
                do {
                    try write(.object(["id": .number(Double(id)), "method": .string(method), "params": params]))
                } catch { finish(id, result: .failure(error)) }
            }
        } onCancel: {
            Task { await self.stop(error: CancellationError()) }
        }
    }

    func respond(to id: CodexJSON, result: CodexJSON) throws {
        try write(.object(["id": id, "result": result]))
    }

    func decline(_ message: CodexJSON) throws {
        if message["method"].string == "mcpServer/elicitation/request" {
            try respond(to: message["id"], result: .object(["action": .string("decline"), "content": .null]))
        } else {
            try write(.object(["id": message["id"], "error": .object([
                "code": .number(-32601), "message": .string("This prototype supports read-only market quotes only."),
            ])]))
        }
    }

    func stop(error: any Error = CancellationError()) {
        guard !stopped else { return }
        stopped = true
        reader?.cancel()
        reader = nil
        try? input?.close()
        input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        for task in deadlines.values { task.cancel() }
        deadlines.removeAll()
        let continuations = pending.values
        pending.removeAll()
        for continuation in continuations { continuation.resume(throwing: error) }
        eventContinuation.finish()
    }

    private func write(_ message: CodexJSON) throws {
        guard let input, !stopped else { throw CodexAssistantError.disconnected }
        var data = try message.encoded()
        data.append(10)
        try input.write(contentsOf: data)
    }

    private func receive(_ data: Data) {
        do {
            for message in try framer.append(data) {
                if let number = message["id"].number, message["method"].string == nil {
                    guard number.isFinite, number >= 0, number < Double(Int.max), number.rounded() == number else {
                        throw CodexAssistantError.invalidResponse
                    }
                    let result: Result<CodexJSON, any Error> = message.object["error"] != nil
                        ? .failure(CodexAssistantError.requestFailed) : .success(message["result"])
                    finish(Int(number), result: result)
                } else if case .dropped = eventContinuation.yield(message) {
                    stop(error: CodexAssistantError.oversizedResponse)
                }
            }
        } catch { stop(error: error) }
    }

    private func finish(_ id: Int, result: Result<CodexJSON, any Error>) {
        deadlines.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func expire(_ id: Int) {
        guard pending[id] != nil else { return }
        stop(error: CodexAssistantError.timedOut)
    }
}
