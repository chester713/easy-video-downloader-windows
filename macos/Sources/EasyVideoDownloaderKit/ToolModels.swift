import Foundation

public enum ToolKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case ytDlp
    case ffmpeg
    case deno

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ytDlp: return "yt-dlp"
        case .ffmpeg: return "FFmpeg"
        case .deno: return "Deno"
        }
    }

    public var binaryName: String {
        switch self {
        case .ytDlp: return "yt-dlp"
        case .ffmpeg: return "ffmpeg"
        case .deno: return "deno"
        }
    }
}

public struct ToolStatusItem: Equatable, Sendable, Identifiable {
    public let kind: ToolKind
    public let path: String
    public let version: String
    public let isAppManaged: Bool

    public var id: String { kind.rawValue }

    public var isReady: Bool { !path.isEmpty && !version.isEmpty }

    public var sourceLabel: String {
        if !isReady { return "未安装" }
        return isAppManaged ? "应用管理，可自动更新" : "本机已有，保持原样"
    }

    public var versionLabel: String {
        isReady ? version : "未找到"
    }
}

public struct ToolSetupSnapshot: Equatable, Sendable {
    public var ytDlpPath: String
    public var ffmpegPath: String
    public var ffprobePath: String
    public var denoPath: String
    public var items: [ToolStatusItem]

    public init(ytDlpPath: String = "", ffmpegPath: String = "", ffprobePath: String = "", denoPath: String = "", items: [ToolStatusItem] = []) {
        self.ytDlpPath = ytDlpPath
        self.ffmpegPath = ffmpegPath
        self.ffprobePath = ffprobePath
        self.denoPath = denoPath
        self.items = items
    }

    public static var empty: ToolSetupSnapshot { ToolSetupSnapshot() }

    public var missingTools: [ToolKind] {
        var missing: [ToolKind] = []
        if ytDlpPath.isEmpty { missing.append(.ytDlp) }
        if ffmpegPath.isEmpty || ffprobePath.isEmpty { missing.append(.ffmpeg) }
        if denoPath.isEmpty { missing.append(.deno) }
        return missing
    }

    public var isReady: Bool { missingTools.isEmpty }

    public func item(for kind: ToolKind) -> ToolStatusItem? {
        items.first { $0.kind == kind }
    }

    public func configuration(downloadDirectory: String, proxy: ProxyConfig = ProxyConfig()) -> ToolConfiguration {
        ToolConfiguration(
            ytDlpPath: ytDlpPath,
            ffmpegPath: ffmpegPath,
            ffprobePath: ffprobePath,
            denoPath: denoPath,
            downloadDirectory: downloadDirectory,
            proxy: proxy
        )
    }
}

public struct ToolConfiguration: Equatable, Sendable {
    public var ytDlpPath: String
    public var ffmpegPath: String
    public var ffprobePath: String
    public var denoPath: String
    public var downloadDirectory: String
    public var proxy: ProxyConfig

    public init(ytDlpPath: String, ffmpegPath: String, ffprobePath: String = "", denoPath: String = "", downloadDirectory: String, proxy: ProxyConfig = ProxyConfig()) {
        self.ytDlpPath = ytDlpPath
        self.ffmpegPath = ffmpegPath
        self.ffprobePath = ffprobePath
        self.denoPath = denoPath
        self.downloadDirectory = downloadDirectory
        self.proxy = proxy
    }

    public var ffmpegDirectory: String {
        URL(fileURLWithPath: ffmpegPath).deletingLastPathComponent().path
    }
}

public enum ToolUpdateStatus: Equatable, Sendable {
    case updated
    case current
    case skipped
    case failed
}

public struct ToolUpdateResult: Equatable, Sendable {
    public let tool: ToolKind
    public let status: ToolUpdateStatus
    public let detail: String

    public init(tool: ToolKind, status: ToolUpdateStatus, detail: String) {
        self.tool = tool
        self.status = status
        self.detail = detail
    }
}

public struct ManagedToolMetadata: Codable, Equatable, Sendable {
    public var ffmpegReleaseTag: String

    public init(ffmpegReleaseTag: String = "") {
        self.ffmpegReleaseTag = ffmpegReleaseTag
    }
}

public enum ToolError: LocalizedError, Equatable {
    case toolsBusy
    case downloadFailed(String)
    case invalidHTTPResponse(String)
    case checksumMismatch(String)
    case invalidArchive(String)
    case verificationFailed(String, String)
    case toolMissing(String)
    case toolNotFoundInFolder(String)
    case invalidProxy(String)

    public var errorDescription: String? {
        switch self {
        case .invalidProxy(let detail):
            return detail
        case .toolsBusy:
            return "工具正在被安装或更新，请稍候。"
        case .downloadFailed(let detail):
            return "工具下载失败：\(detail)"
        case .invalidHTTPResponse(let detail):
            return "服务器返回异常响应：\(detail)"
        case .checksumMismatch(let name):
            return "\(name) 的 SHA-256 校验未通过，已停止安装。"
        case .invalidArchive(let detail):
            return "下载的工具压缩包无效：\(detail)"
        case .verificationFailed(let name, let detail):
            return "\(name) 无法正常运行：\(detail)"
        case .toolMissing(let name):
            return "找不到可用的 \(name)。"
        case .toolNotFoundInFolder(let detail):
            return detail
        }
    }
}
