import Foundation
import Darwin

public enum BinaryLocator {
    public static func locate(_ name: String, override: String = "", environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if !override.trimmingCharacters(in: .whitespaces).isEmpty {
            let path = (override as NSString).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        let directories = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for directory in directories {
            let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }
    public static func require(_ name: String, override: String = "") throws -> URL {
        guard let url = locate(name, override: override) else { throw SwiftTuneError.message("未找到 \(name)，请在设置中指定路径，或运行 brew install yt-dlp ffmpeg。") }
        return url
    }
}

public struct ProcessResult: Sendable {
    public var stdout: String
    public var stderr: String
    public var status: Int32
}

private final class ProcessBox: @unchecked Sendable {
    let lock = NSLock()
    var process: Process?
    var cancelled = false
    private var timedOut = false
    var didTimeOut: Bool { lock.lock(); defer { lock.unlock() }; return timedOut }
    func install(_ process: Process) throws {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { throw CancellationError() }
        self.process = process
        try process.run()
    }
    func cancel(timeout: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        if timeout, process?.isRunning != true { return }
        cancelled = true
        timedOut = timeout
        if let process, process.isRunning {
            process.interrupt()
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
    }
}
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) { lock.lock(); defer { lock.unlock() }; if data.count < 16 * 1024 * 1024 { data.append(chunk) } }
    var string: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

/// Executes argument vectors directly, drains both pipes concurrently, and terminates on task cancellation.
public enum ProcessRunner {
    public static func run(executable: URL, arguments: [String], directory: URL? = nil,
                           timeout: TimeInterval? = nil,
                           progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> ProcessResult {
        let box = ProcessBox()
        return try await withTaskCancellationHandler(operation: {
            try Task.checkCancellation()
            let result: ProcessResult = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process(), out = Pipe(), err = Pipe()
                    process.executableURL = executable; process.arguments = arguments
                    process.currentDirectoryURL = directory
                    var environment = ProcessInfo.processInfo.environment
                    environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (environment["PATH"] ?? "")
                    environment["LC_ALL"] = "en_US.UTF-8"
                    process.environment = environment; process.standardOutput = out; process.standardError = err
                    let stdout = OutputBuffer(), stderr = OutputBuffer(), group = DispatchGroup()
                    do { try box.install(process) } catch { continuation.resume(throwing: error); return }
                    let deadline = DispatchWorkItem { box.cancel(timeout: true) }
                    if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + max(0.01, timeout), execute: deadline) }
                    defer { deadline.cancel() }
                    for (pipe, buffer) in [(out, stdout), (err, stderr)] {
                        group.enter()
                        DispatchQueue.global(qos: .utility).async {
                            var pending = Data()
                            while true {
                                let chunk = pipe.fileHandleForReading.availableData
                                if chunk.isEmpty { break }
                                buffer.append(chunk); pending.append(chunk)
                                while let newline = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                                    progress(String(decoding: pending[..<newline], as: UTF8.self))
                                    pending.removeSubrange(...newline)
                                }
                                if pending.count > 65536 { pending.removeAll(keepingCapacity: true) }
                            }
                            if !pending.isEmpty { progress(String(decoding: pending, as: UTF8.self)) }
                            try? pipe.fileHandleForReading.close(); group.leave()
                        }
                    }
                    process.waitUntilExit(); group.wait()
                    continuation.resume(returning: ProcessResult(stdout: stdout.string, stderr: stderr.string, status: process.terminationStatus))
                }
            }
            try Task.checkCancellation()
            if box.didTimeOut { throw SwiftTuneError.message("操作超时，请重试或更换搜索关键词。") }
            guard result.status == 0 else { throw SwiftTuneError.message(String(result.stderr.suffix(1600)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "进程退出：\(result.status)" : String(result.stderr.suffix(1600))) }
            return result
        }, onCancel: { box.cancel() })
    }
}
