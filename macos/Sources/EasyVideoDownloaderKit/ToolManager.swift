import Darwin
import Foundation

public actor ToolManager {
    public static let minimumDenoVersion = "2.3.0"

    private struct FFMpegReleaseInfo {
        let tag: String
        let downloadURLs: [String: URL]
        let sha256: [String: String]
    }

    public let paths: AppPaths
    private let store: SettingsStore
    private var isMutatingTools = false

    public init(paths: AppPaths = AppPaths(rootDirectory: AppPaths.defaultRootDirectory())) {
        self.paths = paths
        self.store = SettingsStore(paths: paths)
    }

    // MARK: - Detection

    public func detectTools(savedSettings: AppSettings) async -> ToolSetupSnapshot {
        recoverInterruptedInstallations()
        let searchDirs = standardSearchDirectories()
        let proxy = savedSettings.proxyConfig

        let ytCandidates = fileCandidates(savedSettings.ytDlpPath, extra: [paths.toolsDirectory.appendingPathComponent("yt-dlp")]) + searchDirs.map { $0.appendingPathComponent("yt-dlp") }
        let ytFound = await firstValid(kind: .ytDlp, urls: ytCandidates, proxy: proxy)

        let ffCandidates = fileCandidates(savedSettings.ffmpegPath, extra: [paths.toolsDirectory.appendingPathComponent("ffmpeg")]) + searchDirs.map { $0.appendingPathComponent("ffmpeg") }
        let pair = await firstValidFFmpegPair(urls: ffCandidates, proxy: proxy)

        var denoCandidates = fileCandidates(savedSettings.denoPath, extra: [paths.toolsDirectory.appendingPathComponent("deno")])
        if let ytFound {
            let ytDir = ytFound.url.deletingLastPathComponent()
            denoCandidates.append(ytDir.appendingPathComponent("deno"))
            let parent = ytDir.deletingLastPathComponent()
            if let siblings = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for sibling in siblings.sorted(by: { $0.path < $1.path }) where sibling.lastPathComponent.lowercased().hasPrefix("deno") {
                    denoCandidates.append(sibling.appendingPathComponent("deno"))
                }
            }
        }
        denoCandidates += searchDirs.map { $0.appendingPathComponent("deno") }
        let denoFound = await firstValid(kind: .deno, urls: denoCandidates, proxy: proxy)

        return makeSnapshot(yt: ytFound, ffmpeg: pair?.ffmpeg, ffprobeURL: pair?.ffprobeURL, deno: denoFound)
    }

    public func findTools(in directory: URL, current: ToolSetupSnapshot, proxy: ProxyConfig) async -> ToolSetupSnapshot {
        recoverInterruptedInstallations()
        let foundFiles = recursivelyLocateToolBinaries(in: directory)
        let proxyEnv = proxy

        var ytCandidate = current.ytDlpPath
        if let found = await firstMatchingBinary(named: "yt-dlp", in: foundFiles, proxy: proxyEnv) {
            ytCandidate = found.url.path
        }
        var ffCandidate = current.ffmpegPath
        if let found = await firstMatchingBinary(named: "ffmpeg", in: foundFiles, proxy: proxyEnv) {
            ffCandidate = found.url.path
        }
        var denoCandidate = current.denoPath
        if let found = await firstMatchingBinary(named: "deno", in: foundFiles, proxy: proxyEnv) {
            denoCandidate = found.url.path
        }

        let fallbackDirs = standardSearchDirectories()
        let yt = await firstValid(kind: .ytDlp, urls: fileCandidates(ytCandidate, extra: fallbackDirs.map { $0.appendingPathComponent("yt-dlp") }), proxy: proxy)
        let ffExtra = [paths.toolsDirectory.appendingPathComponent("ffmpeg")] + fallbackDirs.map { $0.appendingPathComponent("ffmpeg") }
        let pair = await firstValidFFmpegPair(urls: fileCandidates(ffCandidate, extra: ffExtra), proxy: proxy)
        let deno = await firstValid(kind: .deno, urls: fileCandidates(denoCandidate, extra: fallbackDirs.map { $0.appendingPathComponent("deno") }), proxy: proxy)
        return makeSnapshot(yt: yt, ffmpeg: pair?.ffmpeg, ffprobeURL: pair?.ffprobeURL, deno: deno)
    }

    // MARK: - Install missing

    public func installMissingTools(current: ToolSetupSnapshot, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async throws {
        guard !isMutatingTools else { throw ToolError.toolsBusy }
        isMutatingTools = true
        defer { isMutatingTools = false }
        recoverInterruptedInstallations()

        try FileManager.default.createDirectory(at: paths.toolsDirectory, withIntermediateDirectories: true)
        if current.ytDlpPath.isEmpty {
            _ = try await installYTDlp(proxy: proxy, progress: progress)
        }
        if current.ffmpegPath.isEmpty || current.ffprobePath.isEmpty {
            _ = try await installFFmpegPair(proxy: proxy, progress: progress)
        }
        if current.denoPath.isEmpty {
            _ = try await installDeno(proxy: proxy, progress: progress)
        }
    }

    // MARK: - Update app-managed tools only

    public func updateAppManagedTools(current: ToolSetupSnapshot, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async -> [ToolUpdateResult] {
        guard !isMutatingTools else {
            return [ToolUpdateResult(tool: .ytDlp, status: .failed, detail: "另一项工具任务正在进行中")]
        }
        isMutatingTools = true
        defer { isMutatingTools = false }
        recoverInterruptedInstallations()

        let ytResult = await updateYTDlp(current: current, proxy: proxy, progress: progress)
        let denoResult = await updateDeno(current: current, proxy: proxy, progress: progress)
        let ffmpegResult = await updateFFmpeg(current: current, proxy: proxy, progress: progress)
        await progress("更新检查完成")
        return [ytResult, denoResult, ffmpegResult]
    }

    public nonisolated static func formatUpdateSummary(_ results: [ToolUpdateResult]) -> String {
        let updated = results.filter { $0.status == .updated }.map { "\($0.tool.displayName) \($0.detail)" }
        let failed = results.filter { $0.status == .failed }.map { $0.tool.displayName }
        var parts: [String] = []
        if !updated.isEmpty { parts.append("已更新：" + updated.joined(separator: "、")) }
        if !failed.isEmpty { parts.append("更新失败：" + failed.joined(separator: "、")) }
        if parts.isEmpty {
            let nonSkipped = results.filter { $0.status != .skipped }
            return nonSkipped.isEmpty ? "本机管理的工具保持不变，无需自动更新。" : "所有应用管理的工具都是最新版本。"
        }
        return parts.joined(separator: "；") + "。"
    }

    private func updateYTDlp(current: ToolSetupSnapshot, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async -> ToolUpdateResult {
        guard !current.ytDlpPath.isEmpty else { return ToolUpdateResult(tool: .ytDlp, status: .skipped, detail: "未安装") }
        guard paths.isAppManagedPath(current.ytDlpPath) else {
            return ToolUpdateResult(tool: .ytDlp, status: .skipped, detail: "本机管理，保持不变")
        }
        do {
            await progress("正在检查 yt-dlp 更新…")
            let localVersion = current.item(for: .ytDlp)?.version ?? "0"
            if let remoteURL = await NetworkClient(proxy: proxy).finalURLAfterRedirects(
                from: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest")!
            ), remoteURL.lastPathComponent != "latest", !VersionCompare.components(remoteURL.lastPathComponent).isEmpty,
               !VersionCompare.isNewer(remoteURL.lastPathComponent, than: localVersion) {
                return ToolUpdateResult(tool: .ytDlp, status: .current, detail: localVersion)
            }

            let temp = newTempDirectory()
            defer { try? FileManager.default.removeItem(at: temp) }
            let downloaded = try await downloadVerifiedYTDlp(into: temp, proxy: proxy, progress: progress)
            guard VersionCompare.isNewer(downloaded.version, than: localVersion) else {
                return ToolUpdateResult(tool: .ytDlp, status: .current, detail: localVersion)
            }
            try await replaceSingleBinary(from: downloaded.url, to: URL(fileURLWithPath: current.ytDlpPath), kind: .ytDlp, proxy: proxy)
            return ToolUpdateResult(tool: .ytDlp, status: .updated, detail: "\(localVersion) → \(downloaded.version)")
        } catch {
            return ToolUpdateResult(tool: .ytDlp, status: .failed, detail: Self.errorText(error))
        }
    }

    private func updateDeno(current: ToolSetupSnapshot, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async -> ToolUpdateResult {
        guard !current.denoPath.isEmpty else { return ToolUpdateResult(tool: .deno, status: .skipped, detail: "未安装") }
        guard paths.isAppManagedPath(current.denoPath) else {
            return ToolUpdateResult(tool: .deno, status: .skipped, detail: "本机管理，保持不变")
        }
        do {
            await progress("正在检查 Deno 更新…")
            let latestRaw = try await NetworkClient(proxy: proxy).fetchString(from: URL(string: "https://dl.deno.land/release-latest.txt")!, timeout: 30)
            let latest = latestRaw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard !VersionCompare.components(latest).isEmpty else {
                throw ToolError.invalidHTTPResponse("无法识别 Deno 最新版本号：\(latestRaw)")
            }
            let localVersion = current.item(for: .deno)?.version ?? ""
            guard VersionCompare.isNewer(latest, than: localVersion) else {
                return ToolUpdateResult(tool: .deno, status: .current, detail: localVersion)
            }

            await progress("正在下载 Deno \(latest)…")
            let temp = newTempDirectory()
            defer { try? FileManager.default.removeItem(at: temp) }
            _ = try await downloadDenoArchive(fromVersionURL: nil, intoTemp: temp, proxy: proxy)
            let extracted = try locateBinary(named: "deno", under: temp.appendingPathComponent("extract"))
            let staged = temp.appendingPathComponent("staged-deno")
            try moveOrCopy(from: extracted, to: staged)
            try makeExecutable(staged)
            guard await self.probe(kind: .deno, url: staged, proxy: proxy) != nil else {
                throw ToolError.verificationFailed("Deno", "新版本无法启动")
            }
            try await replaceSingleBinary(from: staged, to: URL(fileURLWithPath: current.denoPath), kind: .deno, proxy: proxy)
            return ToolUpdateResult(tool: .deno, status: .updated, detail: "\(localVersion) → \(latest)")
        } catch {
            return ToolUpdateResult(tool: .deno, status: .failed, detail: Self.errorText(error))
        }
    }

    private func updateFFmpeg(current: ToolSetupSnapshot, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async -> ToolUpdateResult {
        guard !current.ffmpegPath.isEmpty else { return ToolUpdateResult(tool: .ffmpeg, status: .skipped, detail: "未安装") }
        guard paths.isAppManagedPath(current.ffmpegPath) else {
            return ToolUpdateResult(tool: .ffmpeg, status: .skipped, detail: "本机管理，保持不变")
        }
        do {
            await progress("正在检查 FFmpeg 更新…")
            let release = try await fetchFFmpegRelease(proxy: proxy)
            let currentTag = store.loadManagedMetadata().ffmpegReleaseTag
            guard release.tag != currentTag || currentTag.isEmpty else {
                return ToolUpdateResult(tool: .ffmpeg, status: .current, detail: currentTag)
            }
            let temp = newTempDirectory()
            defer { try? FileManager.default.removeItem(at: temp) }
            let pair = try await downloadVerifiedFFmpegPair(release: release, into: temp, proxy: proxy, progress: progress)
            try await replaceFFmpegPair(stagedFFmpeg: pair.ffmpeg, stagedFFprobe: pair.ffprobe, proxy: proxy)
            try? store.saveManagedMetadata(ManagedToolMetadata(ffmpegReleaseTag: release.tag))
            return ToolUpdateResult(tool: .ffmpeg, status: .updated, detail: release.tag)
        } catch {
            return ToolUpdateResult(tool: .ffmpeg, status: .failed, detail: Self.errorText(error))
        }
    }

    // MARK: - yt-dlp install helpers

    private func installYTDlp(proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async throws -> URL {
        let temp = newTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let downloaded = try await downloadVerifiedYTDlp(into: temp, proxy: proxy, progress: progress)
        let target = paths.toolsDirectory.appendingPathComponent("yt-dlp")
        try await replaceSingleBinary(from: downloaded.url, to: target, kind: .ytDlp, proxy: proxy)
        return target
    }

    private func downloadVerifiedYTDlp(into temp: URL, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async throws -> (url: URL, version: String) {
        await progress("正在下载 yt-dlp（macOS 通用版）…")
        let binaryTemp = temp.appendingPathComponent("download-yt-dlp")
        let sumsTemp = temp.appendingPathComponent("SHA2-256SUMS")
        let client = NetworkClient(proxy: proxy)

        async let binaryDL: Void = client.downloadFile(from: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!, to: binaryTemp, label: "yt-dlp")
        async let sumsDL: Void = client.downloadFile(from: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS")!, to: sumsTemp, label: "yt-dlp 校验文件")
        _ = try await (binaryDL, sumsDL)

        await progress("正在校验 yt-dlp 的 SHA-256…")
        let sumsText = try String(contentsOf: sumsTemp, encoding: .utf8)
        guard let expected = ChecksumVerifier.extractSHA256(from: sumsText, assetName: "yt-dlp_macos") else {
            throw ToolError.invalidHTTPResponse("SHA2-256SUMS 中找不到 yt-dlp_macos")
        }
        let actual = try ChecksumVerifier.sha256Hex(ofFile: binaryTemp)
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw ToolError.checksumMismatch("yt-dlp_macos")
        }

        try makeExecutable(binaryTemp)
        await progress("正在验证 yt-dlp…")
        guard let probed = await probe(kind: .ytDlp, url: binaryTemp, proxy: proxy) else {
            throw ToolError.verificationFailed("yt-dlp", "下载后的程序无法运行")
        }
        return (binaryTemp, probed.version)
    }

    // MARK: - Deno install helpers

    private func installDeno(proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async throws -> URL {
        let temp = newTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let target = paths.toolsDirectory.appendingPathComponent("deno")
        _ = try await downloadDenoArchive(fromVersionURL: nil, intoTemp: temp, proxy: proxy)
        let extracted = try locateBinary(named: "deno", under: temp.appendingPathComponent("extract"))
        let staged = temp.appendingPathComponent("staged-deno")
        try moveOrCopy(from: extracted, to: staged)
        try makeExecutable(staged)
        await progress("正在验证 Deno…")
        guard await self.probe(kind: .deno, url: staged, proxy: proxy) != nil else {
            throw ToolError.verificationFailed("Deno", "下载后的程序无法运行")
        }
        try await replaceVerifiedStagedFile(staged: staged, target: target, kind: .deno, proxy: proxy)
        return target
    }

    @discardableResult
    private func downloadDenoArchive(fromVersionURL versionURL: String?, intoTemp temp: URL, proxy: ProxyConfig) async throws -> URL {
        let assetBase = "deno-\(SystemArchitecture.denoTargetTriple)"
        let zipName = "\(assetBase).zip"
        let prefix = versionURL ?? "https://github.com/denoland/deno/releases/latest/download"
        let zipTemp = temp.appendingPathComponent(zipName)
        let sumTemp = temp.appendingPathComponent(zipName + ".sha256sum")
        let client = NetworkClient(proxy: proxy)

        async let zipDL: Void = client.downloadFile(from: URL(string: "\(prefix)/\(zipName)")!, to: zipTemp, label: "Deno")
        async let sumDL: Void = client.downloadFile(from: URL(string: "\(prefix)/\(zipName).sha256sum")!, to: sumTemp, label: "Deno 校验文件")
        _ = try await (zipDL, sumDL)

        let sumText = try String(contentsOf: sumTemp, encoding: .utf8)
        guard let expected = ChecksumVerifier.extractSHA256(from: sumText, assetName: zipName) else {
            throw ToolError.invalidHTTPResponse("Deno 校验文件中找不到有效 SHA-256")
        }
        let actual = try ChecksumVerifier.sha256Hex(ofFile: zipTemp)
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw ToolError.checksumMismatch(zipName)
        }
        try await ArchiveExtractor.extractZip(at: zipTemp, to: temp.appendingPathComponent("extract"), proxy: proxy)
        return temp.appendingPathComponent("extract")
    }

    // MARK: - FFmpeg install helpers

    private static let pinnedFFmpegTag = "b6.1.1"
    private static let pinnedFFmpegSHA256: [String: String] = [
        "ffmpeg-darwin-arm64.gz": "8923876afa8db5585022d7860ec7e589af192f441c56793971276d450ed3bbfa",
        "ffprobe-darwin-arm64.gz": "d986a8ec7b030899fe66a8a288ed809a3543338705a3ce178cfb85869c5d80be",
        "ffmpeg-darwin-x64.gz": "929b375c1182d956c51f7ac25e0b2b0411fb01f6f407aa15c9758efeb4242106",
        "ffprobe-darwin-x64.gz": "d4da574d6e2e197bd259b47d69cf262df9e312af24ad960444f6d806d3d4c186",
    ]

    private func ffmpegAssetNames() -> (ffmpeg: String, ffprobe: String) {
        SystemArchitecture.isARM64 ? ("ffmpeg-darwin-arm64.gz", "ffprobe-darwin-arm64.gz") : ("ffmpeg-darwin-x64.gz", "ffprobe-darwin-x64.gz")
    }

    private func installFFmpegPair(proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async throws -> URL {
        let release = try await fetchFFmpegRelease(proxy: proxy)
        let temp = newTempDirectory()
        defer { try? FileManager.default.removeItem(at: temp) }
        let pair = try await downloadVerifiedFFmpegPair(release: release, into: temp, proxy: proxy, progress: progress)
        try await replaceFFmpegPair(stagedFFmpeg: pair.ffmpeg, stagedFFprobe: pair.ffprobe, proxy: proxy)
        try? store.saveManagedMetadata(ManagedToolMetadata(ffmpegReleaseTag: release.tag))
        return paths.toolsDirectory.appendingPathComponent("ffmpeg")
    }

    private func fetchFFmpegRelease(proxy: ProxyConfig) async throws -> FFMpegReleaseInfo {
        let names = ffmpegAssetNames()
        let client = NetworkClient(proxy: proxy)
        if let release = try? await client.downloadJSONRelease(from: "https://api.github.com/repos/eugeneware/ffmpeg-static/releases/latest") {
            var urls: [String: URL] = [:]
            var hashes: [String: String] = [:]
            for asset in release.assets {
                urls[asset.name] = URL(string: asset.browserDownloadURL)
                if let digest = asset.digest, digest.lowercased().hasPrefix("sha256:") {
                    hashes[asset.name] = String(digest.dropFirst(7)).lowercased()
                }
            }
            if let u1 = urls[names.ffmpeg], let u2 = urls[names.ffprobe],
               hashes[names.ffmpeg] != nil, hashes[names.ffprobe] != nil {
                return FFMpegReleaseInfo(tag: release.tagName, downloadURLs: [names.ffmpeg: u1, names.ffprobe: u2], sha256: hashes)
            }
        }

        let base = "https://github.com/eugeneware/ffmpeg-static/releases/download/\(Self.pinnedFFmpegTag)"
        return FFMpegReleaseInfo(
            tag: Self.pinnedFFmpegTag,
            downloadURLs: [
                names.ffmpeg: URL(string: "\(base)/\(names.ffmpeg)")!,
                names.ffprobe: URL(string: "\(base)/\(names.ffprobe)")!,
            ],
            sha256: Self.pinnedFFmpegSHA256
        )
    }

    private func downloadVerifiedFFmpegPair(release: FFMpegReleaseInfo, into temp: URL, proxy: ProxyConfig, progress: @escaping @Sendable (String) async -> Void) async throws -> (ffmpeg: URL, ffprobe: URL) {
        let names = ffmpegAssetNames()
        guard let ffmpegURL = release.downloadURLs[names.ffmpeg], let ffprobeURL = release.downloadURLs[names.ffprobe],
              let ffmpegHash = release.sha256[names.ffmpeg], let ffprobeHash = release.sha256[names.ffprobe] else {
            throw ToolError.invalidHTTPResponse("FFmpeg 下载信息不完整")
        }
        let ffmpegGz = temp.appendingPathComponent("ffmpeg-download.gz")
        let ffprobeGz = temp.appendingPathComponent("ffprobe-download.gz")
        let client = NetworkClient(proxy: proxy)

        await progress("正在下载 FFmpeg 与 ffprobe…")
        async let ffmpegDL: Void = client.downloadFile(from: ffmpegURL, to: ffmpegGz, label: "FFmpeg")
        async let ffprobeDL: Void = client.downloadFile(from: ffprobeURL, to: ffprobeGz, label: "ffprobe")
        _ = try await (ffmpegDL, ffprobeDL)

        await progress("正在校验 FFmpeg 与 ffprobe 的 SHA-256…")
        let actualFF = try ChecksumVerifier.sha256Hex(ofFile: ffmpegGz)
        let actualProbe = try ChecksumVerifier.sha256Hex(ofFile: ffprobeGz)
        guard actualFF.caseInsensitiveCompare(ffmpegHash) == .orderedSame else {
            throw ToolError.checksumMismatch("FFmpeg")
        }
        guard actualProbe.caseInsensitiveCompare(ffprobeHash) == .orderedSame else {
            throw ToolError.checksumMismatch("ffprobe")
        }

        await progress("正在解压 FFmpeg…")
        let ffmpegBin = temp.appendingPathComponent("ffmpeg-staged")
        let ffprobeBin = temp.appendingPathComponent("ffprobe-staged")
        try await ArchiveExtractor.gunzip(archive: ffmpegGz, to: ffmpegBin)
        try await ArchiveExtractor.gunzip(archive: ffprobeGz, to: ffprobeBin)
        try makeExecutable(ffmpegBin)
        try makeExecutable(ffprobeBin)

        let ffmpegVersionResult = try await ProcessRunner.run(executableURL: ffmpegBin, arguments: ["-version"], environment: proxy.childEnvironment(), timeout: 20)
        let probeVersionResult = try await ProcessRunner.run(executableURL: ffprobeBin, arguments: ["-version"], environment: proxy.childEnvironment(), timeout: 20)
        guard ffmpegVersionResult.exitCode == 0, probeVersionResult.exitCode == 0 else {
            throw ToolError.verificationFailed("FFmpeg", "下载后的程序无法运行")
        }
        let encoders = try await ProcessRunner.run(executableURL: ffmpegBin, arguments: ["-hide_banner", "-encoders"], environment: proxy.childEnvironment(), timeout: 30)
        guard encoders.exitCode == 0, Self.hasEncoder(encoders.stdout, named: "libmp3lame") else {
            throw ToolError.verificationFailed("FFmpeg", "该构建缺少 MP3 编码器 libmp3lame")
        }
        return (ffmpegBin, ffprobeBin)
    }

    // MARK: - Replacement with rollback

    func replaceSingleBinary(from staged: URL, to target: URL, kind: ToolKind, proxy: ProxyConfig) async throws {
        let directory = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = try stageInSameDirectory(from: staged, targetDirectory: directory, name: target.lastPathComponent)
        defer { try? FileManager.default.removeItem(at: staging) }

        guard await probe(kind: kind, url: staging, proxy: proxy) != nil else {
            throw ToolError.verificationFailed(kind.displayName, "新版本无法运行，已保留原有文件")
        }

        let backup = target.appendingPathExtension("old")
        try? FileManager.default.removeItem(at: backup)
        if FileManager.default.fileExists(atPath: target.path) {
            try writeAtomicBackup(of: target, to: backup)
        }

        do {
            try atomicRename(from: staging, to: target)
        } catch {
            throw error
        }
        try? FileManager.default.removeItem(at: backup)
    }

    private func replaceVerifiedStagedFile(staged: URL, target: URL, kind: ToolKind, proxy: ProxyConfig) async throws {
        try await replaceSingleBinary(from: staged, to: target, kind: kind, proxy: proxy)
    }

    static let ffmpegPairTransactionFileName = ".ffmpeg-pair-transaction"

    nonisolated var ffmpegPairTransactionURL: URL {
        paths.toolsDirectory.appendingPathComponent(Self.ffmpegPairTransactionFileName)
    }

    nonisolated func writeFFmpegPairTransactionMarker(hadFF: Bool, hadProbe: Bool) throws {
        let content = "\(hadFF ? "1" : "0")\n\(hadProbe ? "1" : "0")\n"
        try Data(content.utf8).write(to: ffmpegPairTransactionURL, options: .atomic)
    }

    func replaceFFmpegPair(stagedFFmpeg: URL, stagedFFprobe: URL, proxy: ProxyConfig) async throws {
        let directory = paths.toolsDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        recoverFFmpegPairTransactionIfNeeded()

        let ffTarget = directory.appendingPathComponent("ffmpeg")
        let probeTarget = directory.appendingPathComponent("ffprobe")
        let ffBackup = ffTarget.appendingPathExtension("old")
        let probeBackup = probeTarget.appendingPathExtension("old")

        let ffStaging = try stageInSameDirectory(from: stagedFFmpeg, targetDirectory: directory, name: "ffmpeg")
        defer { try? FileManager.default.removeItem(at: ffStaging) }
        let probeStaging = try stageInSameDirectory(from: stagedFFprobe, targetDirectory: directory, name: "ffprobe")
        defer { try? FileManager.default.removeItem(at: probeStaging) }

        guard await probe(kind: .ffmpeg, url: ffStaging, proxy: proxy) != nil,
              await probeFFprobe(url: probeStaging, proxy: proxy) != nil else {
            throw ToolError.verificationFailed("FFmpeg", "新版本无法完整运行（需要 ffmpeg、ffprobe 与 libmp3lame），已保留原有文件")
        }

        let hadFF = FileManager.default.fileExists(atPath: ffTarget.path)
        let hadProbe = FileManager.default.fileExists(atPath: probeTarget.path)
        for url in [ffBackup, probeBackup] { try? FileManager.default.removeItem(at: url) }

        try writeFFmpegPairTransactionMarker(hadFF: hadFF, hadProbe: hadProbe)
        do {
            if hadFF { try writeAtomicBackup(of: ffTarget, to: ffBackup) }
            if hadProbe { try writeAtomicBackup(of: probeTarget, to: probeBackup) }
            try atomicRename(from: ffStaging, to: ffTarget)
            try atomicRename(from: probeStaging, to: probeTarget)
        } catch {
            try? rollbackFFmpegPairTransaction(hadFF: hadFF, hadProbe: hadProbe)
            try? FileManager.default.removeItem(at: ffmpegPairTransactionURL)
            throw error
        }

        // Commit marker removal happens before backup removal so a crash here never mixes old backups with new targets.
        try? FileManager.default.removeItem(at: ffmpegPairTransactionURL)
        try? FileManager.default.removeItem(at: ffBackup)
        try? FileManager.default.removeItem(at: probeBackup)
    }

    private func rollbackFFmpegPairTransaction(hadFF: Bool, hadProbe: Bool) throws {
        let directory = paths.toolsDirectory
        let pairs: [(target: URL, backup: URL, hadExisting: Bool)] = [
            (directory.appendingPathComponent("ffmpeg"), directory.appendingPathComponent("ffmpeg.old"), hadFF),
            (directory.appendingPathComponent("ffprobe"), directory.appendingPathComponent("ffprobe.old"), hadProbe),
        ]
        for entry in pairs {
            if entry.hadExisting {
                if FileManager.default.fileExists(atPath: entry.backup.path) {
                    try restoreFromBackup(backup: entry.backup, target: entry.target)
                }
            } else if FileManager.default.fileExists(atPath: entry.target.path) {
                try FileManager.default.removeItem(at: entry.target)
            }
        }
    }

    private func recoverFFmpegPairTransactionIfNeeded() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: ffmpegPairTransactionURL.path) else { return }
        let lines = ((try? String(contentsOf: ffmpegPairTransactionURL, encoding: .utf8)) ?? "")
            .components(separatedBy: .newlines)
        let hadFF = lines.count > 0 ? lines[0] != "0" : true
        let hadProbe = lines.count > 1 ? lines[1] != "0" : true
        try? rollbackFFmpegPairTransaction(hadFF: hadFF, hadProbe: hadProbe)
        try? fm.removeItem(at: ffmpegPairTransactionURL)
    }

    private func stageInSameDirectory(from source: URL, targetDirectory: URL, name: String) throws -> URL {
        let staging = targetDirectory.appendingPathComponent(".\(name).staging-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: source, to: staging)
            try makeExecutable(staging)
            return staging
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private func writeAtomicBackup(of target: URL, to backup: URL) throws {
        let directory = target.deletingLastPathComponent()
        let tempBackup = directory.appendingPathComponent(".\(backup.lastPathComponent).tmp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempBackup) }
        try FileManager.default.copyItem(at: target, to: tempBackup)
        try atomicRename(from: tempBackup, to: backup)
    }

    private func atomicRename(from source: URL, to target: URL) throws {
        if Darwin.rename(source.path, target.path) != 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
                NSLocalizedDescriptionKey: "替换 \(target.lastPathComponent) 失败：\(String(cString: strerror(code)))",
            ])
        }
    }

    private func restoreFromBackup(backup: URL, target: URL) throws {
        if Darwin.rename(backup.path, target.path) != 0 {
            try FileManager.default.moveItem(at: backup, to: target)
        }
        try makeExecutable(target)
    }

    func recoverInterruptedInstallations() {
        recoverFFmpegPairTransactionIfNeeded()
        let fm = FileManager.default
        let directory = paths.toolsDirectory
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: []) else { return }

        for name in ["yt-dlp", "deno", "ffmpeg", "ffprobe"] {
            let target = directory.appendingPathComponent(name)
            let backup = target.appendingPathExtension("old")
            let targetExists = fm.fileExists(atPath: target.path)
            let backupExists = fm.fileExists(atPath: backup.path)
            if !targetExists, backupExists {
                try? restoreFromBackup(backup: backup, target: target)
            } else if targetExists, backupExists {
                try? fm.removeItem(at: backup)
            }
        }

        let now = Date()
        for url in entries where url.lastPathComponent.contains(".staging-") || url.lastPathComponent.contains(".old.tmp-") {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date = modified, now.timeIntervalSince(date) < 600 { continue }
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Probing & helpers

    private func probe(kind: ToolKind, url: URL, proxy: ProxyConfig) async -> (url: URL, version: String)? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
              fm.isExecutableFile(atPath: url.path) else {
            return nil
        }
        let arguments: [String]
        switch kind {
        case .ytDlp: arguments = ["--version"]
        case .ffmpeg: arguments = ["-version"]
        case .deno: arguments = ["--version"]
        }
        guard let result = try? await ProcessRunner.run(
            executableURL: url,
            arguments: arguments,
            environment: proxy.childEnvironment(),
            timeout: 15
        ), result.exitCode == 0 else {
            return nil
        }

        switch kind {
        case .ytDlp:
            guard let line = firstNonEmptyLine(result.stdout) else { return nil }
            guard !VersionCompare.components(line).isEmpty else { return nil }
            return (url.standardizedFileURL, line)
        case .ffmpeg:
            let banner = firstNonEmptyLine(result.stdout) ?? result.stderr
            guard let range = banner.range(of: #"ffmpeg version ([^\s]+)"#, options: .regularExpression) else { return nil }
            let matched = String(banner[range])
            let version = String(matched.dropFirst("ffmpeg version ".count))
            guard !version.isEmpty else { return nil }
            guard let encoders = try? await ProcessRunner.run(
                executableURL: url,
                arguments: ["-hide_banner", "-encoders"],
                environment: proxy.childEnvironment(),
                timeout: 15
            ), encoders.exitCode == 0, Self.hasEncoder(encoders.stdout, named: "libmp3lame") else {
                return nil
            }
            return (url.standardizedFileURL, version)
        case .deno:
            let text = result.combinedOutput
            guard let regex = try? NSRegularExpression(pattern: #"deno\s+(\d+\.\d+\.\d+)"#),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else {
                return nil
            }
            let version = String(text[range])
            guard VersionCompare.compare(version, Self.minimumDenoVersion) != .orderedAscending else { return nil }
            return (url.standardizedFileURL, version)
        }
    }

    private static func hasEncoder(_ output: String, named name: String) -> Bool {
        for line in output.components(separatedBy: .newlines) {
            let tokens = line.split(whereSeparator: { $0.isWhitespace })
            if tokens.contains(where: { String($0) == name }) { return true }
        }
        return false
    }

    private func probeFFprobe(url: URL, proxy: ProxyConfig) async -> URL? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
              fm.isExecutableFile(atPath: url.path) else {
            return nil
        }
        guard let result = try? await ProcessRunner.run(
            executableURL: url,
            arguments: ["-version"],
            environment: proxy.childEnvironment(),
            timeout: 15
        ), result.exitCode == 0, firstNonEmptyLine(result.stdout) != nil else {
            return nil
        }
        return url.standardizedFileURL
    }

    private func firstValidFFmpegPair(urls: [URL], proxy: ProxyConfig) async -> (ffmpeg: (url: URL, version: String), ffprobeURL: URL)? {
        var seen: Set<String> = []
        for url in urls {
            let normalized = url.standardizedFileURL.path
            if seen.contains(normalized) { continue }
            seen.insert(normalized)
            guard let ffmpeg = await probe(kind: .ffmpeg, url: url, proxy: proxy) else { continue }
            let besideProbe = ffmpeg.url.deletingLastPathComponent().appendingPathComponent("ffprobe")
            if let probeURL = await probeFFprobe(url: besideProbe, proxy: proxy) {
                return (ffmpeg, probeURL)
            }
        }
        return nil
    }

    internal func installManagedFFmpeg(proxy: ProxyConfig) async throws {
        guard !isMutatingTools else { throw ToolError.toolsBusy }
        isMutatingTools = true
        defer { isMutatingTools = false }
        recoverInterruptedInstallations()
        try FileManager.default.createDirectory(at: paths.toolsDirectory, withIntermediateDirectories: true)
        _ = try await installFFmpegPair(proxy: proxy) { _ in }
    }

    private func firstValid(kind: ToolKind, urls: [URL], proxy: ProxyConfig) async -> (url: URL, version: String)? {
        var seen: Set<String> = []
        for url in urls {
            let normalized = url.standardizedFileURL.path
            if seen.contains(normalized) { continue }
            seen.insert(normalized)
            if let probed = await probe(kind: kind, url: url, proxy: proxy) {
                return probed
            }
        }
        return nil
    }

    private func standardSearchDirectories() -> [URL] {
        var strings = ["/opt/homebrew/bin", "/usr/local/bin"]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            strings += path.split(separator: ":").map(String.init)
        }
        strings += ["/usr/bin", "/bin"]
        var urls: [URL] = []
        var seen: Set<String> = []
        for string in strings where !string.isEmpty {
            let url = URL(fileURLWithPath: string, isDirectory: true).standardizedFileURL
            if !seen.contains(url.path) {
                seen.insert(url.path)
                urls.append(url)
            }
        }
        return urls
    }

    private func fileCandidates(_ savedPath: String, extra: [URL]) -> [URL] {
        var result: [URL] = []
        if !savedPath.isEmpty { result.append(URL(fileURLWithPath: savedPath)) }
        result.append(contentsOf: extra)
        return result
    }

    private func makeSnapshot(yt: (url: URL, version: String)?, ffmpeg: (url: URL, version: String)?, ffprobeURL: URL?, deno: (url: URL, version: String)?) -> ToolSetupSnapshot {
        ToolSetupSnapshot(
            ytDlpPath: yt?.url.path ?? "",
            ffmpegPath: ffmpeg?.url.path ?? "",
            ffprobePath: ffprobeURL?.path ?? "",
            denoPath: deno?.url.path ?? "",
            items: [
                makeItem(kind: .ytDlp, found: yt),
                makeItem(kind: .ffmpeg, found: ffmpeg),
                makeItem(kind: .deno, found: deno),
            ]
        )
    }

    private func makeItem(kind: ToolKind, found: (url: URL, version: String)?) -> ToolStatusItem {
        guard let found else {
            return ToolStatusItem(kind: kind, path: "", version: "", isAppManaged: false)
        }
        return ToolStatusItem(kind: kind, path: found.url.path, version: found.version, isAppManaged: paths.isAppManagedPath(found.url.path))
    }

    private func recursivelyLocateToolBinaries(in directory: URL) -> [URL] {
        let fm = FileManager.default
        let wanted: Set<String> = ["yt-dlp", "ffmpeg", "ffprobe", "deno"]
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        var found: [URL] = []
        for case let url as URL in enumerator {
            if enumerator.level > 6 { enumerator.skipDescendants(); continue }
            if wanted.contains(url.lastPathComponent) {
                found.append(url)
                if found.count >= 500 { break }
            }
        }
        return found.sorted {
            $0.pathComponents.count == $1.pathComponents.count ? $0.path < $1.path : $0.pathComponents.count < $1.pathComponents.count
        }
    }

    private func firstMatchingBinary(named name: String, in urls: [URL], proxy: ProxyConfig) async -> (url: URL, version: String)? {
        let kind: ToolKind = name == "yt-dlp" ? .ytDlp : (name == "ffmpeg" ? .ffmpeg : .deno)
        return await firstValid(kind: kind, urls: urls.filter { $0.lastPathComponent == name }, proxy: proxy)
    }

    private func locateBinary(named name: String, under directory: URL) throws -> URL {
        let direct = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            throw ToolError.invalidArchive("压缩包解压失败：找不到目录")
        }
        for case let url as URL in enumerator where url.lastPathComponent == name {
            return url
        }
        throw ToolError.invalidArchive("压缩包中缺少 \(name)")
    }

    private func makeExecutable(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: url.path)
    }

    private func moveOrCopy(from source: URL, to destination: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    private func newTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("EasyVideoDownloader-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func firstNonEmptyLine(_ text: String) -> String? {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private static func errorText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
