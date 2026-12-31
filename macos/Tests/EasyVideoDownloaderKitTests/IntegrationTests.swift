import Foundation
import XCTest
@testable import EasyVideoDownloaderKit

/// Real network and tool pipeline checks in isolated temporary folders (never touch real app settings/tools).
/// Enable with:
/// EVD_RUN_INTEGRATION=1 EVD_TEST_PROXY=http://127.0.0.1:7897 swift test --filter IntegrationTests
/// `testExternalToolsAreNeverReplacedByUpdater` is offline and also runs in plain `swift test`.
final class IntegrationTests: XCTestCase {
    private func proxyFromEnv() -> ProxyConfig {
        let raw = ProcessInfo.processInfo.environment["EVD_TEST_PROXY"] ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .system : .manual(raw)
    }

    private func makeIsolatedRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("EVD Integration \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func provisionIsolatedTools(in paths: AppPaths, proxy: ProxyConfig) async throws -> ToolSetupSnapshot {
        let manager = ToolManager(paths: paths)
        try await manager.installMissingTools(current: .empty, proxy: proxy) { _ in }
        let snapshot = await manager.detectTools(savedSettings: AppSettings(proxyMode: proxy.mode, proxyURLString: proxy.manualURL))
        guard snapshot.isReady else {
            throw NSError(domain: "IntegrationTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Tools not ready after isolated install: \(snapshot)"])
        }
        return snapshot
    }

    func testFullAutoInstallFetchDownloadConvertAndUpdateCheck() async throws {
        try await requireIntegration()

        let root = try makeIsolatedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let store = SettingsStore(paths: paths)
        let proxy = proxyFromEnv()

        let manager = ToolManager(paths: paths)
        try await manager.installMissingTools(current: .empty, proxy: proxy) { message in
            print("[setup] \(message)")
        }

        let emptySettings = AppSettings(downloadDirectory: root.appendingPathComponent("downloads with space").path, proxyMode: proxy.mode, proxyURLString: proxy.manualURL)
        let snapshot = await manager.detectTools(savedSettings: emptySettings)
        XCTAssertTrue(snapshot.isReady, "Expected all three tools ready: \(snapshot)")
        XCTAssertTrue(snapshot.item(for: .ytDlp)?.isAppManaged == true)
        XCTAssertTrue(snapshot.item(for: .ffmpeg)?.isAppManaged == true, "Auto-installed FFmpeg should live in app tools dir")
        XCTAssertTrue(snapshot.item(for: .deno)?.isAppManaged == true)

        let ffmpegBinaryURL = URL(fileURLWithPath: snapshot.ffmpegPath)
        let ffmpegMinOS = await MachOCompatibility.minimumMacOSVersion(ofBinaryAt: ffmpegBinaryURL)
        XCTAssertNotNil(ffmpegMinOS, "Auto-installed FFmpeg should report a minimum macOS version")
        if let ffmpegMinOS {
            print("[compat] auto-installed FFmpeg minimum macOS: \(ffmpegMinOS)")
            XCTAssertNotEqual(VersionCompare.compare(ffmpegMinOS, "13.0"), .orderedDescending, "Auto-installed FFmpeg requires macOS \(ffmpegMinOS), above target 13.0")
        }

        let cfg = snapshot.configuration(downloadDirectory: emptySettings.downloadDirectory, proxy: proxy)
        let videoURL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        let service = YtDlpService()
        let fetched = try await service.fetchVideoInfo(urlString: videoURL, configuration: cfg)
        XCTAssertEqual(fetched.info.title, "Me at the zoo")
        XCTAssertFalse(fetched.isPlaylist)
        XCTAssertGreaterThan(fetched.info.formats?.count ?? 0, 0)
        XCTAssertNotNil(FormatLogic.thumbnailURL(for: fetched.info))

        let thumbnailImage = await ThumbnailLoader.loadImage(for: fetched.info, proxy: proxy)
        XCTAssertNotNil(thumbnailImage, "ThumbnailLoader should fall back to an existing thumbnail URL")

        let qualities = FormatLogic.qualityChoices(for: fetched.info)
        let mp4Choice = try XCTUnwrap(qualities.first(where: { $0.label.contains("MP4") }))
        let mp3Choice = try XCTUnwrap(qualities.first(where: { $0.id == "audio-mp3" }))
        let downloader = DownloadService()

        let mp4Path = try await downloader.download(
            configuration: cfg, url: videoURL, selector: mp4Choice.selector, extraArgs: mp4Choice.extraArgs,
            allParts: false, session: DownloadSession(), onProgress: { _ in }
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4Path))
        let mp4Probe = try await runFFprobe(configuration: cfg, file: mp4Path, args: ["-show_entries", "stream=codec_type,codec_name", "-of", "csv=p=0"])
        XCTAssertTrue(mp4Probe.contains("video"), mp4Probe)
        XCTAssertTrue(mp4Probe.contains("audio"), mp4Probe)

        let mp3Path = try await downloader.download(
            configuration: cfg, url: videoURL, selector: mp3Choice.selector, extraArgs: mp3Choice.extraArgs,
            allParts: false, session: DownloadSession(), onProgress: { _ in }
        )
        let mp3Probe = try await runFFprobe(configuration: cfg, file: mp3Path, args: ["-show_entries", "format=format_name", "-of", "default=nw=1"])
        XCTAssertTrue(mp3Probe.contains("mp3"), mp3Probe)

        print("[update] checking updates on freshly installed tools...")
        let updateResults = await manager.updateAppManagedTools(current: snapshot, proxy: proxy) { _ in }
        for result in updateResults {
            print("[update] \(result.tool.displayName): \(result.status) \(result.detail)")
            XCTAssertNotEqual(result.status, .failed, "\(result.tool.displayName) update check failed: \(result.detail)")
            XCTAssertEqual(result.status, .current, "\(result.tool.displayName) just installed, expected current")
        }

        var saved = store.loadSettings()
        saved.proxyMode = proxy.mode
        saved.proxyURLString = proxy.manualURL
        try store.saveSettings(saved)
    }

    func testRealPlaylistFirstVideoInIsolatedEnvironment() async throws {
        try await requireIntegration()
        let root = try makeIsolatedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let proxy = proxyFromEnv()
        let snapshot = try await provisionIsolatedTools(in: paths, proxy: proxy)

        let downloadDir = root.appendingPathComponent("downloads", isDirectory: true).path
        let cfg = snapshot.configuration(downloadDirectory: downloadDir, proxy: proxy)
        let service = YtDlpService()
        let playlistURL = "https://www.youtube.com/playlist?list=PLBCF2DAC6FFB574DE"
        let outcome = try await service.fetchVideoInfo(urlString: playlistURL, configuration: cfg)
        XCTAssertTrue(outcome.isPlaylist)
        XCTAssertGreaterThanOrEqual(outcome.playlistEntryCount, 1)
        XCTAssertNotNil(outcome.info.title)
        XCTAssertFalse((outcome.info.formats ?? []).isEmpty, "First playlist video should have full format list")
        XCTAssertNotEqual(outcome.info.type, "playlist")
    }

    /// Offline check (no requireIntegration): fake external tools outside the app tools folder must always be skipped.
    func testExternalToolsAreNeverReplacedByUpdater() async throws {
        let root = try makeIsolatedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root.appendingPathComponent("appdata", isDirectory: true))
        let externalDir = root.appendingPathComponent("external-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)

        func writeExternal(_ name: String, _ body: String) throws -> String {
            let url = externalDir.appendingPathComponent(name)
            try body.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: url.path)
            return url.path
        }

        let ytPath = try writeExternal("yt-dlp", "#!/bin/sh\necho \"2025.05.05\"\n")
        let denoPath = try writeExternal("deno", "#!/bin/sh\necho \"deno 2.8.0\"\n")
        let ffPath = try writeExternal("ffmpeg", "#!/bin/sh\nfor a in \"$@\"; do if [ \"$a\" = \"-encoders\" ]; then echo \" A....D libmp3lame MP3\"; exit 0; fi; done\necho \"ffmpeg version 8.0-test\"\n")
        let probePath = try writeExternal("ffprobe", "#!/bin/sh\necho \"ffprobe version 8.0-test\"\n")
        let trackedPaths = [ytPath, denoPath, ffPath, probePath]
        let beforeContents = try trackedPaths.map { try String(contentsOfFile: $0, encoding: .utf8) }
        let beforeMTimes = try trackedPaths.map { try FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }

        let manager = ToolManager(paths: paths)
        let snapshot = await manager.detectTools(savedSettings: AppSettings(
            ytDlpPath: ytPath, ffmpegPath: ffPath, ffprobePath: probePath, denoPath: denoPath,
            downloadDirectory: root.path, proxyMode: .direct
        ))
        XCTAssertTrue(snapshot.isReady, "External fake pair should form a ready setup: \(snapshot)")
        XCTAssertFalse(snapshot.item(for: .ffmpeg)?.isAppManaged ?? true)
        XCTAssertFalse(snapshot.item(for: .ytDlp)?.isAppManaged ?? true)
        XCTAssertFalse(snapshot.item(for: .deno)?.isAppManaged ?? true)

        let results = await manager.updateAppManagedTools(current: snapshot, proxy: .manual("http://127.0.0.1:99999")) { _ in }
        XCTAssertEqual(results.count, 3)
        XCTAssertTrue(results.allSatisfy { $0.status == .skipped }, "All external tools must be skipped without touching network: \(results)")

        let afterContents = try trackedPaths.map { try String(contentsOfFile: $0, encoding: .utf8) }
        let afterMTimes = try trackedPaths.map { try FileManager.default.attributesOfItem(atPath: $0)[.modificationDate] as? Date }
        XCTAssertEqual(beforeContents, afterContents)
        XCTAssertEqual(beforeMTimes, afterMTimes)
    }

    func testCancelInFlightDownloadStopsProcessTree() async throws {
        try await requireIntegration()
        let root = try makeIsolatedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let proxy = proxyFromEnv()
        let snapshot = try await provisionIsolatedTools(in: paths, proxy: proxy)
        let downloadDirPath = root.appendingPathComponent("cancel downloads").path
        let cfg = snapshot.configuration(downloadDirectory: downloadDirPath, proxy: proxy)

        let candidates = ["https://www.youtube.com/watch?v=aqz-KE-bpKQ", "https://www.youtube.com/watch?v=eRsGyueVLvQ"]
        var chosenURL = ""
        let service = YtDlpService()
        for candidate in candidates {
            if let _ = try? await service.fetchVideoInfo(urlString: candidate, configuration: cfg) {
                chosenURL = candidate
                break
            }
        }
        XCTAssertFalse(chosenURL.isEmpty, "Could not read a long test video URL")

        let flag = CancelTestFlag()
        let session = DownloadSession()
        let downloader = DownloadService()
        let task = Task<String, Error> {
            try await downloader.download(
                configuration: cfg,
                url: chosenURL,
                selector: "bestvideo+bestaudio/best",
                extraArgs: [],
                allParts: false,
                session: session
            ) { update in
                if update.percent >= 0 || !update.detail.isEmpty {
                    flag.markProgress()
                }
            }
        }

        let waitDeadline = Date().addingTimeInterval(45)
        let downloadDir = URL(fileURLWithPath: downloadDirPath)
        while Date() < waitDeadline && !flag.sawProgress {
            let partials = (try? FileManager.default.contentsOfDirectory(atPath: downloadDir.path).filter { $0.hasSuffix(".part") }) ?? []
            if !partials.isEmpty { break }
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        let cancelStart = Date()
        session.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled download should throw CancellationError")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelStart), 8.0)

        try await Task.sleep(nanoseconds: 300_000_000)
        let ps = try await ProcessRunner.run(executableURL: URL(fileURLWithPath: "/bin/ps"), arguments: ["-axo", "command="], timeout: 10)
        let leftovers = ps.stdout.components(separatedBy: .newlines).filter {
            $0.contains(root.path) && ($0.contains("yt-dlp") || $0.contains("ffmpeg") || $0.contains("deno"))
        }
        XCTAssertTrue(leftovers.isEmpty, "Orphan child processes still running: \(leftovers)")
    }

    func testSystemProxyPropagatesToFFmpegPull() async throws {
        try await requireIntegration()
        let sys = SystemProxyResolver.liveSettings()
        let httpOn = (sys["HTTPEnable"] as? NSNumber)?.intValue == 1
        let httpsOn = (sys["HTTPSEnable"] as? NSNumber)?.intValue == 1
        let socksOn = (sys["SOCKSEnable"] as? NSNumber)?.intValue == 1
        guard httpOn || httpsOn || socksOn else {
            throw XCTSkip("System proxy is not enabled on this Mac; skipping system-proxy FFmpeg test.")
        }

        let root = try makeIsolatedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let snapshot = try await provisionIsolatedTools(in: paths, proxy: proxyFromEnv())

        let videoURL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        let resolvedProxy = await ProxyConfig.system.resolved(for: URL(string: videoURL))
        XCTAssertEqual(resolvedProxy.ytDlpProxyArguments().first, "--proxy")
        XCTAssertEqual(resolvedProxy.ytDlpProxyArguments().count, 2)
        XCTAssertFalse((resolvedProxy.ytDlpProxyArguments().last ?? "").isEmpty)

        var infoArgs = [
            "--ignore-config", "--skip-download", "--no-warnings", "--encoding", "utf-8",
            "--no-playlist", "--dump-single-json",
        ] + resolvedProxy.ytDlpProxyArguments()
        if !snapshot.denoPath.isEmpty {
            infoArgs += ["--js-runtimes", "deno:\(snapshot.denoPath)"]
        }
        infoArgs += ["--", videoURL]

        let ytResult = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: snapshot.ytDlpPath),
            arguments: infoArgs,
            environment: resolvedProxy.childEnvironment(),
            timeout: 150
        )
        guard ytResult.exitCode == 0 else {
            XCTFail("yt-dlp metadata failed under .system: \(ytResult.stderr)")
            return
        }
        let json = try JSONSerialization.jsonObject(with: Data(ytResult.stdout.utf8)) as? [String: Any]
        let formats = (json?["formats"] as? [[String: Any]]) ?? []
        let streamURL = try XCTUnwrap(formats.first(where: {
            let proto = ($0["protocol"] as? String ?? "").lowercased()
            let vcodec = $0["vcodec"] as? String ?? "none"
            return proto.contains("m3u8") && vcodec != "none" && ($0["url"] as? String)?.isEmpty == false
        })?["url"] as? String)

        let ffmpegArgs = ["-hide_banner", "-loglevel", "error", "-t", "1", "-i", streamURL, "-f", "null", "-"]
        let ffmpegResult = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: snapshot.ffmpegPath),
            arguments: ffmpegArgs,
            environment: resolvedProxy.childEnvironment(base: ["PATH": "/usr/bin:/bin"]),
            timeout: 90
        )
        XCTAssertEqual(ffmpegResult.exitCode, 0, "FFmpeg pull under .system env failed: \(ffmpegResult.stderr)")

        // Negative control on clean env without proxy vars: fails on proxy-only networks, may succeed on open networks.
        do {
            let control = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: snapshot.ffmpegPath),
                arguments: ffmpegArgs,
                environment: ["PATH": "/usr/bin:/bin"],
                timeout: 15
            )
            print("[negative-control] direct no-proxy ffmpeg exit=\(control.exitCode) (0 expected only when direct internet is reachable)")
        } catch {
            print("[negative-control] direct no-proxy ffmpeg failed/timed out while .system env succeeded: \(error.localizedDescription)")
        }
    }

    func testDirectModeDownloadWorksWithPoisonedShellProxyEnv() async throws {
        try await requireIntegration()
        let root = try makeIsolatedRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let snapshot = try await provisionIsolatedTools(in: paths, proxy: proxyFromEnv())

        let poisonedKeys = ["https_proxy", "http_proxy", "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "all_proxy"]
        var savedEnv: [String: String?] = [:]
        for key in poisonedKeys {
            savedEnv[key] = ProcessInfo.processInfo.environment[key]
            setenv(key, "http://127.0.0.1:1", 1)
        }
        defer {
            for (key, value) in savedEnv {
                if let value { setenv(key, value, 1) } else { unsetenv(key) }
            }
        }

        XCTAssertNil(ProxyConfig.direct.childEnvironment(base: ProcessInfo.processInfo.environment)["https_proxy"])
        let cfg = snapshot.configuration(downloadDirectory: root.appendingPathComponent("direct downloads").path, proxy: .direct)
        let file = try await DownloadService().download(
            configuration: cfg,
            url: "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
            selector: "best",
            extraArgs: [],
            allParts: false,
            session: DownloadSession(),
            onProgress: { _ in }
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: file))
        let size = (try? FileManager.default.attributesOfItem(atPath: file)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(size, 50_000)
    }

    private func runFFprobe(configuration: ToolConfiguration, file: String, args: [String]) async throws -> String {
        let candidates = [
            URL(fileURLWithPath: configuration.ffmpegDirectory).appendingPathComponent("ffprobe").path,
            configuration.ffprobePath,
        ].filter { !$0.isEmpty }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            let result = try await ProcessRunner.run(executableURL: URL(fileURLWithPath: candidate), arguments: args + [file], timeout: 30)
            if result.exitCode == 0 { return result.stdout }
        }
        XCTFail("ffprobe failed for \(file)")
        return ""
    }

    private func requireIntegration() async throws {
        guard ProcessInfo.processInfo.environment["EVD_RUN_INTEGRATION"] == "1" else {
            throw XCTSkip("Set EVD_RUN_INTEGRATION=1 to run real network/tool integration tests.")
        }
    }
}

private final class CancelTestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var sawProgress: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }

    func markProgress() {
        lock.lock()
        flag = true
        lock.unlock()
    }
}
