import AppKit
import Foundation

public enum MessageStyle: Equatable, Sendable {
    case info
    case neutral
    case error
}

@MainActor
public final class AppViewModel: ObservableObject {
    @Published public var urlText: String = ""
    @Published public var setup: ToolSetupSnapshot = .empty
    @Published public var settings: AppSettings
    @Published public var preferences: GUIPreferences

    @Published public var isCheckingTools: Bool = true
    @Published public var isBusy: Bool = false
    @Published public var isDownloading: Bool = false
    @Published public var isCancelling: Bool = false
    @Published public var isUpdatingTools: Bool = false

    @Published public var progressStatus: String = ""
    @Published public var progressDetail: String = ""
    @Published public var progressPercent: Double = -1

    @Published public var message: String = ""
    @Published public var messageStyle: MessageStyle = .info

    @Published public var video: VideoInfo?
    @Published public var playlistNotice: String = ""
    @Published public var qualityChoices: [QualityChoice] = []
    @Published public var selectedQualityID: String = ""
    @Published public var exactFormats: [FormatChoice] = []
    @Published public var selectedExactFormatID: String?
    @Published public var exactFormatsExpanded: Bool = false

    @Published public var lastFilePath: String = ""
    @Published public var downloadCompleted: Bool = false

    @Published public var toolStatusText: String = "正在检查工具…"
    @Published public var toolStatusDetail: String = ""
    @Published public var showNetworkSettings: Bool = false

    private let store: SettingsStore
    private let toolManager: ToolManager
    private let ytDlpService: YtDlpService
    private let downloadService: DownloadService

    private var lifecycleTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var activeActionHandle: ProcessHandle?
    private var activeDownloadSession: DownloadSession?
    private var operationGeneration = 0

    public init(
        paths: AppPaths = AppPaths(rootDirectory: AppPaths.defaultRootDirectory()),
        ytDlpService: YtDlpService = YtDlpService(),
        downloadService: DownloadService = DownloadService()
    ) {
        let store = SettingsStore(paths: paths)
        self.store = store
        self.toolManager = ToolManager(paths: paths)
        self.ytDlpService = ytDlpService
        self.downloadService = downloadService

        var loadedSettings = store.loadSettings()
        if loadedSettings.downloadDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            loadedSettings.downloadDirectory = paths.defaultDownloadDirectory.path
        }
        self.settings = loadedSettings
        self.preferences = store.loadPreferences()
    }

    public var toolsDirectoryURL: URL { store.paths.toolsDirectory }

    public var canFindVideo: Bool {
        setup.isReady && !isBusy && !isUpdatingTools
    }

    public var canDownload: Bool {
        setup.isReady && video != nil && !isBusy && !isUpdatingTools
    }

    public func start() {
        guard lifecycleTask == nil else { return }
        lifecycleTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshTools(allowAutoUpdate: true)
        }
    }

    public func refreshTools(allowAutoUpdate: Bool = false) async {
        isCheckingTools = true
        let snapshot = await toolManager.detectTools(savedSettings: settings)
        setup = snapshot
        settings.ytDlpPath = snapshot.ytDlpPath
        settings.ffmpegPath = snapshot.ffmpegPath
        settings.ffprobePath = snapshot.ffprobePath
        settings.denoPath = snapshot.denoPath
        saveSettingsQuietly()
        isCheckingTools = false

        if snapshot.isReady {
            toolStatusText = "工具已就绪"
            if allowAutoUpdate, preferences.isUpdateDue(), !isUpdatingTools, !isBusy {
                startToolUpdate(automatic: true)
            }
        } else {
            let names = snapshot.missingTools.map { $0.displayName }.joined(separator: "、")
            toolStatusText = "还需准备：\(names)"
        }
    }

    public func installMissingTools() {
        guard !isBusy, !isUpdatingTools else { return }
        let proxy = settings.proxyConfig
        let current = setup

        isBusy = true
        isDownloading = false
        isCancelling = false
        message = ""
        progressPercent = -1
        progressDetail = ""
        progressStatus = "正在准备工具安装…"

        actionTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.toolManager.installMissingTools(current: current, proxy: proxy) { text in
                    await MainActor.run {
                        self.progressStatus = text
                    }
                }
                await self.refreshTools(allowAutoUpdate: false)
                self.showMessage("工具安装完成，现在可以粘贴视频链接了。", style: .info)
            } catch is CancellationError {
                await self.refreshTools(allowAutoUpdate: false)
            } catch {
                await self.refreshTools(allowAutoUpdate: false)
                var text = "工具安装未完成：" + Self.describe(error)
                if text.localizedCaseInsensitiveContains("下载") || text.localizedCaseInsensitiveContains("HTTP") {
                    text += "\n如果当前网络直连 GitHub 不稳定，可在下方「网络设置」中填写代理后重试。"
                }
                self.showMessage(text, style: .error)
            }
            self.isBusy = false
        }
    }

    public func locateToolsManually() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "选择包含 yt-dlp、FFmpeg 或 Deno 的文件夹"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        isBusy = true
        isDownloading = false
        message = ""
        progressPercent = -1
        progressDetail = ""
        progressStatus = "正在所选文件夹中查找并验证工具…"
        let current = setup
        let proxy = settings.proxyConfig

        actionTask = Task { [weak self] in
            guard let self else { return }
            let snapshot = await self.toolManager.findTools(in: folder, current: current, proxy: proxy)
            self.setup = snapshot
            self.applyPaths(from: snapshot)
            self.isBusy = false
            if snapshot.isReady {
                self.toolStatusText = "工具已就绪"
                self.showMessage("已使用所选目录中的工具。非本应用下载的工具不会被自动更新。", style: .info)
            } else {
                self.toolStatusText = "工具尚未齐全"
                let names = snapshot.missingTools.map { $0.displayName }.joined(separator: "、")
                self.showMessage("在该目录中未能找到可用的：\(names)。可换个目录，或点击「自动下载安装」补齐。", style: .neutral)
            }
        }
    }

    public func pasteAndFind() {
        let clipboard = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !clipboard.isEmpty else {
            showMessage("剪贴板里没有文字，请先复制一个视频链接。", style: .neutral)
            return
        }
        urlText = clipboard
        findVideo()
    }

    public func findVideo() {
        guard setup.isReady, !isBusy, !isUpdatingTools else { return }
        let url = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FormatLogic.isValidHTTPURL(url) else {
            showMessage(VideoFetchError.invalidURL.localizedDescription, style: .error)
            return
        }

        operationGeneration += 1
        let generation = operationGeneration
        isBusy = true
        isDownloading = false
        isCancelling = false
        message = ""
        video = nil
        playlistNotice = ""
        downloadCompleted = false
        lastFilePath = ""
        selectedExactFormatID = nil
        exactFormatsExpanded = false
        progressPercent = -1
        progressDetail = ""
        progressStatus = "正在读取视频信息和可用格式…"

        let handle = ProcessHandle()
        activeActionHandle = handle
        let configuration = currentToolConfiguration()
        let service = ytDlpService

        actionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let outcome = try await service.fetchVideoInfo(urlString: url, configuration: configuration, handle: handle)
                guard generation == self.operationGeneration, !Task.isCancelled else { return }
                self.video = outcome.info
                self.playlistNotice = outcome.isPlaylist ? "链接中包含多个视频，本次只会下载当前显示的第一个。" : ""
                let qualities = FormatLogic.qualityChoices(for: outcome.info)
                self.qualityChoices = qualities
                self.selectedQualityID = FormatLogic.defaultQualityID(for: qualities)
                self.exactFormats = Array(FormatLogic.formatChoices(for: outcome.info).dropFirst(2).reversed())
                self.selectedExactFormatID = nil
                self.progressDetail = ""
            } catch is CancellationError {
                // Cancelled by user or app termination.
            } catch {
                guard generation == self.operationGeneration else { return }
                self.showMessage(Self.describe(error), style: .error)
            }
            if generation == self.operationGeneration {
                self.isBusy = false
                self.isCancelling = false
                self.activeActionHandle = nil
            }
        }
    }

    public func clearExactFormatSelection() {
        selectedExactFormatID = nil
    }

    public func startDownload() {
        guard let video, setup.isReady, !isBusy, !isUpdatingTools else { return }

        let selector: String
        let extraArgs: [String]
        if let exactID = selectedExactFormatID,
           let exact = exactFormats.first(where: { $0.id == exactID }) {
            selector = exact.selector
            extraArgs = []
        } else if let quality = qualityChoices.first(where: { $0.id == selectedQualityID }) {
            selector = quality.selector
            extraArgs = quality.extraArgs
        } else {
            showMessage("请先选择一个清晰度或精确格式。", style: .neutral)
            return
        }

        let downloadDir = settings.downloadDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !downloadDir.isEmpty else {
            showMessage("请先选择保存文件夹。", style: .error)
            return
        }
        do {
            try FileManager.default.createDirectory(atPath: downloadDir, withIntermediateDirectories: true)
        } catch {
            showMessage("无法创建保存文件夹：\(error.localizedDescription)", style: .error)
            return
        }
        guard FileManager.default.isWritableFile(atPath: downloadDir) else {
            showMessage("保存文件夹不可写入，请换一个目录。", style: .error)
            return
        }

        settings.downloadDirectory = downloadDir
        saveSettingsQuietly()

        operationGeneration += 1
        let generation = operationGeneration
        isBusy = true
        isDownloading = true
        isCancelling = false
        downloadCompleted = false
        lastFilePath = ""
        message = ""
        progressPercent = -1
        progressDetail = ""
        progressStatus = "正在准备下载…"

        let session = DownloadSession()
        activeDownloadSession = session
        let configuration = currentToolConfiguration()
        let service = downloadService
        let url = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        let allParts = video.type == "multi_video"

        actionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let filePath = try await service.download(
                    configuration: configuration,
                    url: url,
                    selector: selector,
                    extraArgs: extraArgs,
                    allParts: allParts,
                    session: session
                ) { update in
                    await MainActor.run {
                        guard generation == self.operationGeneration else { return }
                        self.progressPercent = update.percent
                        self.progressDetail = update.detail
                        self.progressStatus = update.status
                    }
                }
                guard generation == self.operationGeneration, !Task.isCancelled else { return }
                self.lastFilePath = filePath
                self.downloadCompleted = true
                self.message = ""
            } catch is CancellationError {
                guard generation == self.operationGeneration else { return }
                self.showMessage("下载已取消。再次下载同一视频会从断点继续（.part 文件已保留）。", style: .info)
            } catch {
                guard generation == self.operationGeneration else { return }
                self.showMessage("下载失败：" + Self.describe(error), style: .error)
            }
            if generation == self.operationGeneration {
                self.isBusy = false
                self.isDownloading = false
                self.isCancelling = false
                self.activeDownloadSession = nil
            }
        }
    }

    public func cancelCurrentOperation() {
        guard isDownloading, !isCancelling else { return }
        isCancelling = true
        progressStatus = "正在取消下载…"
        activeDownloadSession?.cancel()
        actionTask?.cancel()
    }

    public func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择视频保存位置"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if FileManager.default.fileExists(atPath: settings.downloadDirectory) {
            panel.directoryURL = URL(fileURLWithPath: settings.downloadDirectory, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.downloadDirectory = url.path
        saveSettingsQuietly()
    }

    public func revealInFinder() {
        if !lastFilePath.isEmpty, FileManager.default.fileExists(atPath: lastFilePath) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: lastFilePath)])
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: settings.downloadDirectory, isDirectory: true))
        }
    }

    public func setAutoUpdateTools(_ enabled: Bool) {
        preferences.autoUpdateTools = enabled
        try? store.savePreferences(preferences)
        if enabled, preferences.isUpdateDue(), setup.isReady, !isBusy {
            startToolUpdate(automatic: true)
        }
    }

    public func startToolUpdate(automatic: Bool = false) {
        guard !isUpdatingTools else { return }
        guard !isBusy else {
            if !automatic { showMessage("请等当前任务结束后再检查工具更新。", style: .neutral) }
            return
        }
        guard setup.isReady else {
            if !automatic { showMessage("请先完成工具安装后再更新。", style: .neutral) }
            return
        }

        isUpdatingTools = true
        toolStatusText = "正在检查工具更新…"
        let current = setup
        let proxy = settings.proxyConfig

        Task { [weak self] in
            guard let self else { return }
            let results = await self.toolManager.updateAppManagedTools(current: current, proxy: proxy) { text in
                await MainActor.run {
                    self.toolStatusText = text
                }
            }
            self.toolStatusDetail = results.map {
                "\($0.tool.displayName)：\(self.updateStatusLabel($0.status))（\($0.detail)）"
            }.joined(separator: "\n")

            if results.allSatisfy({ $0.status != .failed }) {
                self.preferences.lastUpdateCheck = Date()
                try? self.store.savePreferences(self.preferences)
            }

            let summary = ToolManager.formatUpdateSummary(results)
            await self.refreshTools(allowAutoUpdate: false)
            self.toolStatusText = summary
            self.isUpdatingTools = false
        }
    }

    public func updateProxy(mode: ProxyMode, manualURL: String) -> Bool {
        let trimmed = manualURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if mode == .manual {
            let normalized = ProxySupport.normalized(trimmed)
            guard !normalized.isEmpty, ProxySupport.isValid(normalized) else { return false }
            settings.proxyMode = mode
            settings.proxyURLString = normalized
        } else {
            settings.proxyMode = mode
            if !trimmed.isEmpty, ProxySupport.isValid(trimmed) {
                settings.proxyURLString = ProxySupport.normalized(trimmed)
            }
        }
        saveSettingsQuietly()
        return true
    }

    public func dismissMessage() {
        message = ""
    }

    public func prepareForTermination() {
        activeDownloadSession?.cancel()
        activeActionHandle?.cancel()
        actionTask?.cancel()
        ProcessRunner.terminateAllActiveProcesses()
    }

    private func currentToolConfiguration() -> ToolConfiguration {
        setup.configuration(downloadDirectory: settings.downloadDirectory, proxy: settings.proxyConfig)
    }

    private func applyPaths(from snapshot: ToolSetupSnapshot) {
        settings.ytDlpPath = snapshot.ytDlpPath
        settings.ffmpegPath = snapshot.ffmpegPath
        settings.ffprobePath = snapshot.ffprobePath
        settings.denoPath = snapshot.denoPath
        saveSettingsQuietly()
    }

    private func saveSettingsQuietly() {
        try? store.saveSettings(settings)
    }

    private func showMessage(_ text: String, style: MessageStyle) {
        message = text
        messageStyle = style
    }

    private func updateStatusLabel(_ status: ToolUpdateStatus) -> String {
        switch status {
        case .updated: return "已更新"
        case .current: return "已是最新"
        case .skipped: return "已跳过"
        case .failed: return "失败"
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
