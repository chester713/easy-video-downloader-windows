import Darwin
import Foundation

public struct ProcessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var combinedOutput: String {
        stderr.isEmpty ? stdout : (stdout.isEmpty ? stderr : stdout + "\n" + stderr)
    }
}

public enum ProcessRunnerError: LocalizedError, Equatable {
    case launchFailed(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let detail): return "无法启动程序：\(detail)"
        case .timedOut: return "程序运行超时。"
        }
    }
}

public final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var pid: Int32 = 0
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func attach(pid: Int32) {
        lock.lock()
        let shouldCancel = cancelled
        self.pid = pid
        lock.unlock()
        if shouldCancel {
            DispatchQueue.global(qos: .userInitiated).async {
                ProcessTreeKiller.terminateTree(rootPID: pid)
            }
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let currentPID = pid
        lock.unlock()
        if currentPID > 1 {
            DispatchQueue.global(qos: .userInitiated).async {
                ProcessTreeKiller.terminateTree(rootPID: currentPID)
            }
        }
    }
}

final class ActiveProcessRegistry: @unchecked Sendable {
    static let shared = ActiveProcessRegistry()

    private let lock = NSLock()
    private var processes: [Int32: Process] = [:]

    func add(_ process: Process) {
        lock.lock()
        processes[process.processIdentifier] = process
        lock.unlock()
    }

    func remove(_ process: Process) {
        lock.lock()
        processes.removeValue(forKey: process.processIdentifier)
        lock.unlock()
    }

    func terminateAll() {
        lock.lock()
        let active = Array(processes.values)
        lock.unlock()
        for process in active where process.isRunning {
            ProcessTreeKiller.terminateTree(rootPID: process.processIdentifier, gracePeriod: 0.5)
        }
    }
}

public enum ProcessTreeKiller {
    public static func descendants(of rootPID: Int32, in entries: [(pid: Int32, ppid: Int32)]) -> [Int32] {
        var childrenByParent: [Int32: [Int32]] = [:]
        for entry in entries where entry.ppid > 0 {
            childrenByParent[entry.ppid, default: []].append(entry.pid)
        }
        var result: [Int32] = []
        var queue = [rootPID]
        var visited: Set<Int32> = [rootPID]
        while let current = queue.popLast() {
            for child in childrenByParent[current] ?? [] where !visited.contains(child) {
                visited.insert(child)
                result.append(child)
                queue.append(child)
            }
        }
        return result
    }

    public static func terminateTree(rootPID: Int32, gracePeriod: TimeInterval = 1.2) {
        guard rootPID > 1, rootPID != getpid() else { return }
        let entries = snapshotProcessTable()
        let descendants = descendants(of: rootPID, in: entries)
        let targets = descendants + [rootPID]

        for pid in targets { _ = kill(pid, SIGTERM) }

        let deadline = Date().addingTimeInterval(max(0, gracePeriod))
        while Date() < deadline {
            let anyAlive = targets.contains { isAliveNonZombie($0) }
            if !anyAlive { return }
            usleep(50_000)
        }
        for pid in targets where isAliveNonZombie(pid) {
            _ = kill(pid, SIGKILL)
        }
    }

    static func snapshotProcessTable() -> [(pid: Int32, ppid: Int32)] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size: size_t = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }

        let capacity = size + size / 2 + 4096
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(capacity), alignment: MemoryLayout<kinfo_proc>.alignment)
        defer { buffer.deallocate() }

        var actualSize = capacity
        guard sysctl(&mib, 4, buffer, &actualSize, nil, 0) == 0 else { return [] }

        let stride = MemoryLayout<kinfo_proc>.stride
        guard stride > 0 else { return [] }
        let count = Int(actualSize) / stride
        var result: [(Int32, Int32)] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let entry = buffer.advanced(by: index * stride).assumingMemoryBound(to: kinfo_proc.self).pointee
            result.append((entry.kp_proc.p_pid, entry.kp_eproc.e_ppid))
        }
        return result
    }

    private static func isAliveNonZombie(_ pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = size_t(MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
        return Int32(info.kp_proc.p_stat) != Int32(SZOMB)
    }
}

public enum ProcessRunner {
    public static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectoryURL: URL? = nil,
        timeout: TimeInterval? = nil,
        handle: ProcessHandle? = nil
    ) async throws -> ProcessResult {
        let process = makeProcess(executableURL: executableURL, arguments: arguments, environment: environment, currentDirectoryURL: currentDirectoryURL)
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed("\(executableURL.lastPathComponent) — \(error.localizedDescription)")
        }

        handle?.attach(pid: process.processIdentifier)
        ActiveProcessRegistry.shared.add(process)
        defer { ActiveProcessRegistry.shared.remove(process) }

        let outTask = Task.detached(priority: .userInitiated) {
            stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        }
        let errTask = Task.detached(priority: .userInitiated) {
            stderrPipe.fileHandleForReading.readDataToEndOfFile()
        }

        do {
            try await waitForExit(process, timeout: timeout)
        } catch {
            handle?.cancel()
            if process.isRunning {
                let pid = process.processIdentifier
                DispatchQueue.global(qos: .userInitiated).async {
                    ProcessTreeKiller.terminateTree(rootPID: pid, gracePeriod: 0.3)
                }
            }
            await waitUntilStoppedIgnoringCancellation(process, limit: 4.0)
            _ = await outTask.value
            _ = await errTask.value
            throw error
        }

        let outData = await outTask.value
        let errData = await errTask.value
        if handle?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        }
        return ProcessResult(
            exitCode: process.terminationReason == .exit ? process.terminationStatus : -process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    public static func runStreaming(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval? = nil,
        handle: ProcessHandle? = nil,
        onStdoutLine: @escaping @Sendable (String) async -> Void
    ) async throws -> ProcessResult {
        let process = makeProcess(executableURL: executableURL, arguments: arguments, environment: environment, currentDirectoryURL: nil)
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed("\(executableURL.lastPathComponent) — \(error.localizedDescription)")
        }

        handle?.attach(pid: process.processIdentifier)
        ActiveProcessRegistry.shared.add(process)
        defer { ActiveProcessRegistry.shared.remove(process) }

        let stdoutTask = Task.detached(priority: .userInitiated) { () -> Void in
            do {
                for try await line in stdoutPipe.fileHandleForReading.bytes.lines {
                    await onStdoutLine(line)
                }
            } catch {
                // Pipe closes on process termination or cancellation.
            }
        }
        let errTask = Task.detached(priority: .userInitiated) {
            stderrPipe.fileHandleForReading.readDataToEndOfFile()
        }

        do {
            try await waitForExit(process, timeout: timeout)
        } catch {
            handle?.cancel()
            if process.isRunning {
                let pid = process.processIdentifier
                DispatchQueue.global(qos: .userInitiated).async {
                    ProcessTreeKiller.terminateTree(rootPID: pid, gracePeriod: 0.3)
                }
            }
            await waitUntilStoppedIgnoringCancellation(process, limit: 4.0)
            await stdoutTask.value
            _ = await errTask.value
            throw error
        }

        await stdoutTask.value
        if handle?.isCancelled == true || Task.isCancelled {
            throw CancellationError()
        }
        let errData = await errTask.value
        return ProcessResult(
            exitCode: process.terminationReason == .exit ? process.terminationStatus : -process.terminationStatus,
            stdout: "",
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    public static func runToFile(
        executableURL: URL,
        arguments: [String],
        outputFileURL: URL,
        environment: [String: String]? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ProcessResult {
        try? FileManager.default.removeItem(at: outputFileURL)
        guard FileManager.default.createFile(atPath: outputFileURL.path, contents: nil) else {
            throw ProcessRunnerError.launchFailed("无法创建输出文件：\(outputFileURL.path)")
        }
        let outputHandle = try FileHandle(forWritingTo: outputFileURL)
        defer { try? outputHandle.close() }

        let process = makeProcess(executableURL: executableURL, arguments: arguments, environment: environment, currentDirectoryURL: nil)
        let stderrPipe = Pipe()
        process.standardOutput = outputHandle
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed("\(executableURL.lastPathComponent) — \(error.localizedDescription)")
        }

        ActiveProcessRegistry.shared.add(process)
        defer { ActiveProcessRegistry.shared.remove(process) }

        let errTask = Task.detached(priority: .userInitiated) {
            stderrPipe.fileHandleForReading.readDataToEndOfFile()
        }

        do {
            try await waitForExit(process, timeout: timeout)
        } catch {
            if process.isRunning {
                let pid = process.processIdentifier
                ProcessTreeKiller.terminateTree(rootPID: pid, gracePeriod: 0.3)
            }
            await waitUntilStoppedIgnoringCancellation(process, limit: 4.0)
            _ = await errTask.value
            throw error
        }

        let errData = await errTask.value
        return ProcessResult(
            exitCode: process.terminationReason == .exit ? process.terminationStatus : -process.terminationStatus,
            stdout: "",
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    public static func terminateAllActiveProcesses() {
        ActiveProcessRegistry.shared.terminateAll()
    }

    private static func makeProcess(executableURL: URL, arguments: [String], environment: [String: String]?, currentDirectoryURL: URL?) -> Process {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }
        process.environment = environment ?? ProxySupport.childEnvironment()
        return process
    }

    private static func waitForExit(_ process: Process, timeout: TimeInterval?) async throws {
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while process.isRunning {
            if Task.isCancelled { throw CancellationError() }
            if let deadline, Date() >= deadline {
                throw ProcessRunnerError.timedOut
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private static func waitUntilStoppedIgnoringCancellation(_ process: Process, limit: TimeInterval) async {
        let deadline = Date().addingTimeInterval(limit)
        while process.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
