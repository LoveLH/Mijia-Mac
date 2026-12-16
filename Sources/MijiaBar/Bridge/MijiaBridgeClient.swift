import Foundation

enum BridgeError: LocalizedError {
    case pythonNotFound(String)
    case bridgeScriptNotFound(String)
    case processNotRunning
    case invalidResponse
    case remote(String)

    var errorDescription: String? {
        switch self {
        case .pythonNotFound(let msg),
             .bridgeScriptNotFound(let msg),
             .remote(let msg):
            return msg
        case .processNotRunning:
            return "HomePulse 本地服务进程未运行"
        case .invalidResponse:
            return "HomePulse 本地服务返回格式异常"
        }
    }
}

final class MijiaBridgeClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.mijiabar.bridge", qos: .userInitiated)
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var readBuffer = Data()
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var isTerminating = false

    func start() throws {
        try queue.sync {
            if process?.isRunning == true {
                return
            }
            try launchProcessLocked()
        }
    }

    func shutdown() {
        queue.sync {
            isTerminating = true
            failAllPendingLocked(error: BridgeError.processNotRunning)
            stdinHandle?.closeFile()
            stdinHandle = nil
            if let proc = process, proc.isRunning {
                proc.terminate()
            }
            process = nil
        }
    }

    func call(method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.isTerminating {
                    continuation.resume(throwing: BridgeError.processNotRunning)
                    return
                }
                if self.process?.isRunning != true {
                    do {
                        try self.launchProcessLocked()
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                }
                let id = UUID().uuidString
                let payload: [String: Any] = [
                    "id": id,
                    "method": method,
                    "params": params
                ]
                guard let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: []),
                      let handle = self.stdinHandle else {
                    continuation.resume(throwing: BridgeError.processNotRunning)
                    return
                }
                var lineData = jsonData
                lineData.append(0x0A)
                self.pending[id] = continuation
                do {
                    try handle.write(contentsOf: lineData)
                } catch {
                    self.pending.removeValue(forKey: id)
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func launchProcessLocked() throws {
        let pythonURL = try resolvePythonURL()
        let scriptURL = try resolveBridgeScriptURL()

        let proc = Process()
        proc.executableURL = pythonURL
        proc.arguments = ["-B", "-u", scriptURL.path]

        var env = ProcessInfo.processInfo.environment
        env["PYTHONIOENCODING"] = "utf-8"
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        proc.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        readBuffer.removeAll(keepingCapacity: false)

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            self.queue.async {
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    return
                }
                self.consumeStdoutLocked(chunk)
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            _ = handle.availableData
        }

        proc.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                self.process = nil
                self.stdinHandle = nil
                self.failAllPendingLocked(error: BridgeError.processNotRunning)
            }
        }

        try proc.run()
        self.process = proc
        self.stdinHandle = stdinPipe.fileHandleForWriting
    }

    private func consumeStdoutLocked(_ chunk: Data) {
        readBuffer.append(chunk)
        while let newlineRange = readBuffer.firstRange(of: Data([0x0A])) {
            let lineData = readBuffer.subdata(in: 0..<newlineRange.lowerBound)
            readBuffer.removeSubrange(0...newlineRange.lowerBound)
            guard !lineData.isEmpty else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let id = obj["id"] as? String else {
                continue
            }
            guard let continuation = pending.removeValue(forKey: id) else {
                continue
            }
            if let errorObj = obj["error"] as? [String: Any] {
                let msg = errorObj["message"] as? String ?? "未知错误"
                continuation.resume(throwing: BridgeError.remote(msg))
            } else if let result = obj["result"] as? [String: Any] {
                continuation.resume(returning: result)
            } else {
                continuation.resume(throwing: BridgeError.invalidResponse)
            }
        }
    }

    private func failAllPendingLocked(error: Error) {
        let items = pending
        pending.removeAll()
        for (_, continuation) in items {
            continuation.resume(throwing: error)
        }
    }

    private func resolvePythonURL() throws -> URL {
        let fm = FileManager.default
        var candidates: [String] = []
        if let custom = ProcessInfo.processInfo.environment["HOMEPULSE_PYTHON"], !custom.isEmpty {
            candidates.append(custom)
        }
        if let custom = ProcessInfo.processInfo.environment["MIJIABAR_PYTHON"], !custom.isEmpty {
            candidates.append(custom)
        }
        if let resourcePath = Bundle.main.resourceURL {
            let pathHint = resourcePath.appendingPathComponent("python_path.txt")
            if let rawHint = try? String(contentsOf: pathHint, encoding: .utf8) {
                let trimmed = rawHint.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    candidates.append(trimmed)
                }
            }
            candidates.append(resourcePath.appendingPathComponent("venv/bin/python").path)
        }
        if let execURL = Bundle.main.executableURL {
            var dir = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                candidates.append(dir.appendingPathComponent(".venv/bin/python").path)
                dir.deleteLastPathComponent()
            }
        }
        let cwd = fm.currentDirectoryPath
        candidates.append(URL(fileURLWithPath: cwd).appendingPathComponent(".venv/bin/python").path)
        candidates.append("/opt/homebrew/bin/python3")
        candidates.append("/usr/local/bin/python3")
        candidates.append("/usr/bin/python3")

        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        throw BridgeError.pythonNotFound("未找到 Python 虚拟环境 (.venv/bin/python)")
    }

    private func resolveBridgeScriptURL() throws -> URL {
        let fm = FileManager.default
        var candidates: [String] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("backend/mijia_bridge.py").path)
        }
        if let execURL = Bundle.main.executableURL {
            var dir = execURL.deletingLastPathComponent()
            for _ in 0..<6 {
                candidates.append(dir.appendingPathComponent("backend/mijia_bridge.py").path)
                dir.deleteLastPathComponent()
            }
        }
        let cwd = fm.currentDirectoryPath
        candidates.append(URL(fileURLWithPath: cwd).appendingPathComponent("backend/mijia_bridge.py").path)

        for path in candidates {
            if fm.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        throw BridgeError.bridgeScriptNotFound("未找到 backend/mijia_bridge.py")
    }
}
