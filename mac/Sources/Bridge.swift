import Foundation

private struct Reply<R: Decodable>: Decodable { let result: R }

nonisolated struct BridgeError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the Python core (`signcli/bridge.py`) over JSON lines.
/// The process lives as long as the app; closing its input makes it clean up.
final class Bridge {
    var onEvent: (String, Data) -> Void = { _, _ in }
    var onExit: () -> Void = {}

    var isRunning: Bool { process != nil }
    private var process: Process?
    private var input: FileHandle?
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
    private var nextID = 0

    func start(python: String, developer: String?) throws {
        stop(CancellationError())  // only when switching to another library folder
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(filePath: python)
        process.arguments = ["-B", "-m", "signcli.bridge"]
        process.currentDirectoryURL = Runtime.core
        var environment = ProcessInfo.processInfo.environment
        environment["SIGN_LIBRARY"] = Runtime.library.path
        if let developer { environment["DEVELOPER_DIR"] = developer }
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        self.process = process
        input = stdin.fileHandleForWriting

        let lines = Self.lines(from: stdout.fileHandleForReading)
        Task { [weak self] in
            for await line in lines { self?.receive(line) }
            self?.ended(process)
        }
    }

    func call<T: Decodable>(_ method: String, _ params: [String: Any] = [:], as type: T.Type = T.self) async throws -> T {
        return try JSONDecoder().decode(Reply<T>.self, from: await raw(method, params)).result
    }

    func run(_ method: String, _ params: [String: Any] = [:]) async throws {
        _ = try await raw(method, params)
    }

    private func raw(_ method: String, _ params: [String: Any]) async throws -> Data {
        guard let input else { throw BridgeError(message: "The signing service is not running.") }
        nextID += 1
        let id = nextID
        var data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        data.append(0x0A)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do { try input.write(contentsOf: data) } catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
            }
        }
    }

    private func receive(_ line: Data) {
        struct Head: Decodable { let id: Int?; let error: String?; let event: String? }
        guard let head = try? JSONDecoder().decode(Head.self, from: line) else { return }
        if let event = head.event {
            onEvent(event, line)
        } else if let id = head.id, let waiting = pending.removeValue(forKey: id) {
            if let error = head.error {
                waiting.resume(throwing: BridgeError(message: error))
            } else {
                waiting.resume(returning: line)
            }
        }
    }

    private func ended(_ process: Process) {
        guard self.process === process else { return }
        stop(BridgeError(message: "The signing service stopped."))
        onExit()
    }

    private func stop(_ reason: Error) {
        process = nil
        try? input?.close()
        input = nil
        let waiting = pending.values
        pending = [:]
        waiting.forEach { $0.resume(throwing: reason) }
    }

    private nonisolated static func lines(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            Thread.detachNewThread {
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(of: 0x0A) {
                        continuation.yield(Data(buffer[buffer.startIndex..<end]))
                        buffer.removeSubrange(buffer.startIndex...end)
                    }
                }
                continuation.finish()
            }
        }
    }
}
