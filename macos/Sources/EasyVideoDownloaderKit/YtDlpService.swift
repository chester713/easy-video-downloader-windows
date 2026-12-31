import Foundation

public struct VideoFetchOutcome: Equatable, Sendable {
    public let info: VideoInfo
    public let isPlaylist: Bool
    public let playlistEntryCount: Int

    public init(info: VideoInfo, isPlaylist: Bool, playlistEntryCount: Int) {
        self.info = info
        self.isPlaylist = isPlaylist
        self.playlistEntryCount = playlistEntryCount
    }
}

public enum VideoFetchError: LocalizedError, Equatable {
    case invalidURL
    case toolMissing(String)
    case extractionFailed(String)
    case emptyResponse
    case emptyPlaylist
    case liveStream

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "请输入以 https:// 或 http:// 开头的完整视频链接。"
        case .toolMissing(let name): return "缺少 \(name)，请先完成工具设置。"
        case .extractionFailed(let detail): return detail
        case .emptyResponse: return "yt-dlp 没有返回视频信息，请检查链接后重试。"
        case .emptyPlaylist: return "这个播放列表里没有可下载的视频。"
        case .liveStream: return "这是一场正在进行的直播，请等直播结束后再试。"
        }
    }
}

public struct YtDlpService: Sendable {
    public typealias Runner = @Sendable (_ arguments: [String], _ proxy: ProxyConfig, _ handle: ProcessHandle?) async throws -> ProcessResult

    private let customRunner: Runner?

    public init(runner: Runner? = nil) {
        self.customRunner = runner
    }

    public func fetchVideoInfo(urlString rawURL: String, configuration: ToolConfiguration, handle: ProcessHandle? = nil) async throws -> VideoFetchOutcome {
        guard FormatLogic.isValidHTTPURL(rawURL) else { throw VideoFetchError.invalidURL }
        if let proxyError = configuration.proxy.validationError { throw VideoFetchError.extractionFailed(proxyError) }
        let url = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuration.ytDlpPath.isEmpty else { throw VideoFetchError.toolMissing("yt-dlp") }
        guard !configuration.ffmpegPath.isEmpty else { throw VideoFetchError.toolMissing("FFmpeg") }

        var resolvedConfiguration = configuration
        resolvedConfiguration.proxy = await configuration.proxy.resolved(for: URL(string: url))
        let baseArguments = makeBaseInfoArguments(configuration: resolvedConfiguration)
        let probeArgs = baseArguments + [
            "--dump-single-json", "--no-playlist", "--flat-playlist", "--playlist-items", "1:2", "--", url,
        ]
        let probe = try await invoke(arguments: probeArgs, configuration: resolvedConfiguration, handle: handle)
        guard probe.exitCode == 0 else { throw mapProcessFailure(probe) }

        let first = try decodeVideo(probe.stdout)
        if first.type != "playlist" {
            if first.isLive == true { throw VideoFetchError.liveStream }
            return VideoFetchOutcome(info: first, isPlaylist: false, playlistEntryCount: 0)
        }

        let entries = first.entries ?? []
        guard !entries.isEmpty else { throw VideoFetchError.emptyPlaylist }

        if let firstEntryURL = resolveEntryURL(entries[0]), firstEntryURL != url {
            var current = try await fetchSingleURL(firstEntryURL, configuration: configuration, handle: handle)
            var depth = 0
            while current.type == "playlist", let nested = current.entries?.first, depth < 4 {
                if let nestedURL = resolveEntryURL(nested) {
                    current = try await fetchSingleURL(nestedURL, configuration: configuration, handle: handle)
                } else {
                    break
                }
                depth += 1
            }
            if current.isLive == true { throw VideoFetchError.liveStream }
            return VideoFetchOutcome(info: current, isPlaylist: true, playlistEntryCount: entries.count)
        }

        let firstURLArgs = baseArguments + ["--dump-single-json", "--yes-playlist", "--playlist-items", "1", "--", url]
        let firstResult = try await invoke(arguments: firstURLArgs, configuration: resolvedConfiguration, handle: handle)
        guard firstResult.exitCode == 0 else { throw mapProcessFailure(firstResult) }
        var info = try decodeVideo(firstResult.stdout)
        var unwrapDepth = 0
        while info.type == "playlist", let entry = info.entries?.first, unwrapDepth < 4 {
            info = entry
            unwrapDepth += 1
        }
        if info.isLive == true { throw VideoFetchError.liveStream }
        return VideoFetchOutcome(info: info, isPlaylist: true, playlistEntryCount: entries.count)
    }

    public func makeBaseInfoArguments(configuration: ToolConfiguration) -> [String] {
        var args: [String] = []
        if !configuration.denoPath.isEmpty {
            args.append("--ignore-config")
        }
        args.append(contentsOf: [
            "--skip-download", "--no-warnings", "--encoding", "utf-8",
            "--ffmpeg-location", configuration.ffmpegDirectory,
        ])
        args.append(contentsOf: configuration.proxy.ytDlpProxyArguments())
        if !configuration.denoPath.isEmpty {
            args.append(contentsOf: ["--js-runtimes", "deno:\(configuration.denoPath)"])
        }
        return args
    }

    private func fetchSingleURL(_ url: String, configuration: ToolConfiguration, handle: ProcessHandle?) async throws -> VideoInfo {
        var resolvedConfiguration = configuration
        resolvedConfiguration.proxy = await configuration.proxy.resolved(for: URL(string: url))
        let args = makeBaseInfoArguments(configuration: resolvedConfiguration) + ["--dump-single-json", "--no-playlist", "--", url]
        let result = try await invoke(arguments: args, configuration: resolvedConfiguration, handle: handle)
        guard result.exitCode == 0 else { throw mapProcessFailure(result) }
        return try decodeVideo(result.stdout)
    }

    private func invoke(arguments: [String], configuration: ToolConfiguration, handle: ProcessHandle?) async throws -> ProcessResult {
        if let customRunner {
            return try await customRunner(arguments, configuration.proxy, handle)
        }
        return try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: configuration.ytDlpPath),
            arguments: arguments,
            environment: configuration.proxy.childEnvironment(),
            timeout: 180,
            handle: handle
        )
    }

    private func decodeVideo(_ stdout: String) throws -> VideoInfo {
        guard let data = stdout.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8), !data.isEmpty else {
            throw VideoFetchError.emptyResponse
        }
        do {
            return try JSONDecoder().decode(VideoInfo.self, from: data)
        } catch {
            throw VideoFetchError.extractionFailed("无法解析视频信息（JSON）：\(error.localizedDescription)")
        }
    }

    private func resolveEntryURL(_ entry: VideoInfo) -> String? {
        if let web = entry.webpageURL, FormatLogic.isValidHTTPURL(web) { return web }
        if let url = entry.url, FormatLogic.isValidHTTPURL(url) { return url }
        if let id = entry.id, !id.isEmpty, !id.contains("/") {
            return "https://www.youtube.com/watch?v=\(id)"
        }
        return nil
    }

    private func mapProcessFailure(_ result: ProcessResult) -> VideoFetchError {
        let combined = result.stderr + "\n" + result.stdout
        let friendly = FormatLogic.friendlyError(from: combined)
        if !friendly.isEmpty { return .extractionFailed(friendly) }
        let trimmed = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let lastLine = trimmed.components(separatedBy: .newlines).last ?? trimmed
            return .extractionFailed(lastLine)
        }
        return .extractionFailed("yt-dlp 无法读取这个链接（退出码 \(result.exitCode)）。请确认链接有效、网络连接正常，或先更新 yt-dlp。")
    }
}
