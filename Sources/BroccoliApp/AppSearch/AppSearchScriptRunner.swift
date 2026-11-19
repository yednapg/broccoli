import Foundation
import Darwin

/// A disposable process bounds blocking Apple Events. Script/query text travels on
/// stdin, never in process arguments, temporary files, diagnostics, or preferences.
enum AppSearchScriptRunner {
    static func run(_ script: String, timeout: TimeInterval = 10,
                    onLine: (@Sendable (Data) throws -> Void)? = nil) async throws -> Data {
        let work = Task.detached(priority: .userInitiated) {
            try runSynchronously(script, timeout: timeout, onLine: onLine)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func runSynchronously(_ script: String, timeout: TimeInterval,
                                         onLine: (@Sendable (Data) throws -> Void)?) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-"]
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try Task.checkCancellation()
        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                // Only the worker created by this request may be killed.
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            process.waitUntilExit()
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            try? errors.fileHandleForReading.close()
        }
        try input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
        try input.fileHandleForWriting.close()
        let outFD = output.fileHandleForReading.fileDescriptor
        let errFD = errors.fileHandleForReading.fileDescriptor
        _ = fcntl(outFD, F_SETFL, O_NONBLOCK)
        _ = fcntl(errFD, F_SETFL, O_NONBLOCK)
        var data = Data()
        var errorData = Data()
        let deadline = Date().addingTimeInterval(timeout)
        func drain(_ fd: Int32, into data: inout Data) throws {
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fd, &bytes, bytes.count)
                if count <= 0 { return }
                guard data.count + count <= 1_048_576 else { throw AppSearchError.invalidResponse }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        func deliverLines() throws {
            guard let onLine else { return }
            while let newline = data.firstIndex(of: 10) {
                let line = Data(data[..<newline])
                data.removeSubrange(...newline)
                if !line.allSatisfy({ $0 == 13 || $0 == 32 || $0 == 9 }) { try onLine(line) }
            }
        }
        func drainOutput() throws {
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(outFD, &bytes, bytes.count)
                if count <= 0 { return }
                try Task.checkCancellation()
                guard Date() < deadline else { throw AppSearchError.timeout }
                guard data.count + count <= 1_048_576 else { throw AppSearchError.invalidResponse }
                data.append(contentsOf: bytes.prefix(count))
                // Consume packets while draining, so a large header snapshot does
                // not trip the single-response bound or block its writer.
                try deliverLines()
            }
        }
        while process.isRunning {
            try Task.checkCancellation()
            guard Date() < deadline else { throw AppSearchError.timeout }
            try drainOutput()
            try drain(errFD, into: &errorData)
            try deliverLines()
            // Keep Foundation Process launch/reaping on one thread. Suspending
            // here can resume on another executor thread and strand waitUntilExit.
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        try drainOutput()
        try drain(errFD, into: &errorData)
        try deliverLines()
        guard process.terminationStatus == 0 else {
            // Never forward stderr: scripts may include private source content.
            if String(data: errorData, encoding: .utf8)?.contains("-1743") == true {
                throw AppSearchError.permissionDenied
            }
            throw AppSearchError.unavailable
        }
        return data
    }

    static func literal(_ value: String) -> String {
        // JSON strings are data in JavaScript, never executable interpolation.
        String(decoding: try! JSONEncoder().encode(value), as: UTF8.self)
    }
}
