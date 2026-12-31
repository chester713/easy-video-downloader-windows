import Foundation

public struct ProgressUpdate: Equatable, Sendable {
    public let percent: Double
    public let detail: String
    public let status: String

    public init(percent: Double, detail: String, status: String) {
        self.percent = percent
        self.detail = detail
        self.status = status
    }
}

public enum DownloadEvent: Equatable, Sendable {
    case progress(ProgressUpdate)
    case postprocessing
    case fileCompleted(String)
}

public enum ProgressParser {
    public static func parse(line: String) -> DownloadEvent? {
        if line.hasPrefix("EVDFILE|") {
            return .fileCompleted(String(line.dropFirst("EVDFILE|".count)))
        }
        if line.hasPrefix("EVDPOST") {
            return .postprocessing
        }
        let parts = line.components(separatedBy: "|")
        guard parts.count == 7, parts[0] == "EVD" else { return nil }

        var numbers: [Double] = []
        for part in parts[1...5] {
            numbers.append(Double(part) ?? 0)
        }
        let downloaded = numbers[0]
        let totalBytes = numbers[1]
        let estimatedBytes = numbers[2]
        let speed = numbers[3]
        let eta = numbers[4]
        let total = totalBytes > 0 ? totalBytes : estimatedBytes
        let percent = total > 0 ? min(100, 100 * downloaded / total) : -1

        var details: [String] = []
        if total > 0 {
            details.append("\(FormatLogic.byteSizeText(Int64(downloaded))) / \(FormatLogic.byteSizeText(Int64(total)))")
        } else if downloaded > 0 {
            details.append(FormatLogic.byteSizeText(Int64(downloaded)))
        }
        if speed > 0 { details.append("\(FormatLogic.byteSizeText(Int64(speed)))/s") }
        if eta > 0 { details.append("剩余 \(FormatLogic.formatDuration(eta))") }

        return .progress(ProgressUpdate(
            percent: percent,
            detail: details.joined(separator: "  ·  "),
            status: parts[6] == "none" ? "正在下载音频…" : "正在下载视频…"
        ))
    }
}

public final class DownloadSession: @unchecked Sendable {
    public let processHandle = ProcessHandle()
    public private(set) var isCancelled = false

    public init() {}

    public func cancel() {
        isCancelled = true
        processHandle.cancel()
    }
}

public enum DownloadError: LocalizedError, Equatable {
    case invalidConfiguration(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let detail): return detail
        case .failed(let detail): return detail
        }
    }
}

public struct DownloadService: Sendable {
    private let lineRunner: @Sendable (_ executable: URL, _ arguments: [String], _ proxy: ProxyConfig, _ handle: ProcessHandle, _ onLine: @escaping @Sendable (String) async -> Void) async throws -> ProcessResult

    public init(runner: (@Sendable (_ executable: URL, _ arguments: [String], _ proxy: ProxyConfig, _ handle: ProcessHandle, _ onLine: @escaping @Sendable (String) async -> Void) async throws -> ProcessResult)? = nil) {
        self.lineRunner = runner ?? { executable, arguments, proxy, handle, onLine in
            try await ProcessRunner.runStreaming(
                executableURL: executable,
                arguments: arguments,
                environment: proxy.childEnvironment(),
                handle: handle,
                onStdoutLine: onLine
            )
        }
    }

    public func download(
        configuration: ToolConfiguration,
        url: String,
        selector: String,
        extraArgs: [String],
        allParts: Bool,
        session: DownloadSession,
        onProgress: @escaping @Sendable (ProgressUpdate) async -> Void
    ) async throws -> String {
        guard FormatLogic.isValidHTTPURL(url) else { throw DownloadError.invalidConfiguration("视频链接无效。") }
        if let proxyError = configuration.proxy.validationError { throw DownloadError.invalidConfiguration(proxyError) }
        guard !configuration.ytDlpPath.isEmpty, !configuration.ffmpegPath.isEmpty else {
            throw DownloadError.invalidConfiguration("yt-dlp 或 FFmpeg 路径未配置。")
        }
        guard !configuration.downloadDirectory.isEmpty else {
            throw DownloadError.invalidConfiguration("下载目录未设置。")
        }

        let outputDir = URL(fileURLWithPath: configuration.downloadDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        var resolvedConfiguration = configuration
        resolvedConfiguration.proxy = await configuration.proxy.resolved(for: URL(string: url))
        let arguments = Self.makeDownloadArguments(configuration: resolvedConfiguration, url: url, selector: selector, extraArgs: extraArgs, allParts: allParts)
        let state = DownloadOutputState()

        do {
            let result = try await lineRunner(
                URL(fileURLWithPath: resolvedConfiguration.ytDlpPath),
                arguments,
                resolvedConfiguration.proxy,
                session.processHandle
            ) { line in
                guard let event = ProgressParser.parse(line: line) else { return }
                switch event {
                case .fileCompleted(let path):
                    state.setFilePath(path)
                case .postprocessing:
                    await onProgress(ProgressUpdate(percent: -1, detail: "", status: "正在合并与封装文件…"))
                case .progress(let update):
                    await onProgress(update)
                }
            }
            if session.isCancelled || session.processHandle.isCancelled || Task.isCancelled {
                throw CancellationError()
            }
            guard result.exitCode == 0 else {
                let friendly = FormatLogic.friendlyError(from: result.stderr)
                if !friendly.isEmpty { throw DownloadError.failed(friendly) }
                let fallback = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).last ?? ""
                if !fallback.isEmpty { throw DownloadError.failed(fallback) }
                throw DownloadError.failed("下载未完成（yt-dlp 退出码 \(result.exitCode)）。")
            }

            let path = state.filePath
            if !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                return path
            }
            return findMostRecentFile(in: outputDir) ?? path
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if session.isCancelled || Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    public static func makeDownloadArguments(configuration: ToolConfiguration, url: String, selector: String, extraArgs: [String], allParts: Bool) -> [String] {
        var arguments: [String] = [
            "--encoding", "utf-8",
            "--newline",
            "--progress",
            "--progress-template", "download:EVD|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.vcodec)s",
            "--progress-template", "postprocess:EVDPOST",
            "--no-simulate",
            "--print", "after_move:EVDFILE|%(filepath)s",
        ]
        arguments += extraArgs
        if !configuration.denoPath.isEmpty {
            arguments.append("--ignore-config")
        }
        arguments += [
            "--no-playlist",
            "--ffmpeg-location", configuration.ffmpegDirectory,
            "--paths", configuration.downloadDirectory,
            "--output", "%(title).180B [%(id)s].%(ext)s",
            "--format", selector,
        ]
        if !allParts {
            arguments += ["--playlist-items", "1"]
        }
        arguments += configuration.proxy.ytDlpProxyArguments()
        if !configuration.denoPath.isEmpty {
            arguments += ["--js-runtimes", "deno:\(configuration.denoPath)"]
        }
        arguments += ["--", url]
        return arguments
    }

    private func findMostRecentFile(in directory: URL) -> String? {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let candidates = urls.filter { !$0.lastPathComponent.hasSuffix(".part") && !$0.lastPathComponent.hasSuffix(".ytdl") }
        return candidates.max { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l < r
        }?.path
    }
}

private final class DownloadOutputState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedPath = ""

    var filePath: String {
        lock.lock()
        defer { lock.unlock() }
        return storedPath
    }

    func setFilePath(_ value: String) {
        lock.lock()
        storedPath = value
        lock.unlock()
    }
}
