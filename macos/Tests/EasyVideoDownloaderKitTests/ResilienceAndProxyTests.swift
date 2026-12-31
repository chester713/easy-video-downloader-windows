import Foundation
import XCTest
@testable import EasyVideoDownloaderKit

final class ResilienceAndProxyTests: XCTestCase {
    private func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("EVD Resilience \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func writeScript(_ path: URL, body: String) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o755)], ofItemAtPath: path.path)
    }

    private func fakeYTDlp(version: String) -> String {
        "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then echo \"\(version)\"; exit 0; fi\nexit 0\n"
    }

    private func fakeFFmpeg(withLame: Bool, version: String = "8.0-test") -> String {
        let lameLine = withLame ? "echo \" A....D libmp3lame           MP3 encoding\"\n" : ""
        return """
        #!/bin/sh
        for a in "$@"; do
          if [ "$a" = "-encoders" ]; then
            echo "Encoders:"
            echo " A....D libx264             H.264 encoding"
            \(lameLine)            exit 0
          fi
        done
        echo "ffmpeg version \(version) Copyright"
        exit 0
        """
    }

    private func fakeFFprobe(version: String = "8.0-test") -> String {
        "#!/bin/sh\necho \"ffprobe version \(version)\"\nexit 0\n"
    }

    func testManualProxyValidationPortsAndSchemes() {
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:0"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:65536"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:99999"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:-1"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:abc"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:8080/proxy"))
        XCTAssertFalse(ProxySupport.isValid("http://127.0.0.1:8080?x=1"))
        XCTAssertFalse(ProxySupport.isValid("http://bad host:8080"))
        XCTAssertFalse(ProxySupport.isValid("ftp://127.0.0.1:21"))

        XCTAssertTrue(ProxySupport.isValid("http://127.0.0.1:1"))
        XCTAssertTrue(ProxySupport.isValid("http://127.0.0.1:65535"))
        XCTAssertTrue(ProxySupport.isValid("http://127.0.0.1:8080"))
        XCTAssertTrue(ProxySupport.isValid("http://[::1]:7897"))

        for scheme in ["socks5", "socks5h", "socks4"] {
            let raw = "\(scheme)://127.0.0.1"
            XCTAssertTrue(ProxySupport.isValid(raw))
            let dict = ProxySupport.urlSessionConfiguration(proxy: raw).connectionProxyDictionary ?? [:]
            XCTAssertEqual((dict["SOCKSPort"] as? NSNumber)?.intValue, 1080, "scheme \(scheme) default port")
            XCTAssertEqual(dict["SOCKSProxy"] as? String, "127.0.0.1")
        }

        let httpDict = ProxySupport.urlSessionConfiguration(proxy: "http://127.0.0.1").connectionProxyDictionary ?? [:]
        XCTAssertEqual((httpDict["HTTPPort"] as? NSNumber)?.intValue, 8080)

        let socksConfig = ProxyConfig.manual("socks5h://127.0.0.1:1080")
        XCTAssertEqual(socksConfig.ytDlpProxyArguments(), ["--proxy", "socks5h://127.0.0.1:1080"])
        let socksEnv = socksConfig.childEnvironment(base: ["PATH": "/usr/bin", "http_proxy": "http://stale:1"])
        XCTAssertEqual(socksEnv["all_proxy"], "socks5h://127.0.0.1:1080")
        XCTAssertNil(socksEnv["http_proxy"])
        XCTAssertNil(socksEnv["https_proxy"])

        let invalidManual = ProxyConfig.manual("http://127.0.0.1:99999")
        XCTAssertEqual(invalidManual.ytDlpProxyArguments(), ["--proxy", "http://127.0.0.1:9"])
    }

    func testSystemProxyFixedHTTPSSplitSOCKSAndExceptions() async throws {
        let fixedSettings: [String: Any] = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 1111,
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 2222,
            "ExceptionsList": ["*.internal", "localhost", "<local>"],
        ]
        let httpsURL = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=1"))
        let httpsRoute = await ProxyConfig.system.resolved(for: httpsURL, systemSettings: fixedSettings)
        XCTAssertEqual(httpsRoute.ytDlpProxyArguments(), ["--proxy", "http://127.0.0.1:2222"])
        XCTAssertEqual(httpsRoute.systemRoute?.httpsProxy, "http://127.0.0.1:2222")
        XCTAssertEqual(httpsRoute.systemRoute?.httpProxy, "http://127.0.0.1:2222", "httpProxy/httpsProxy/ytDlpProxy must be unified so yt-dlp FFmpegFD proxy override cannot diverge")
        XCTAssertEqual(httpsRoute.systemRoute?.noProxy, "*.internal,localhost")
        var env = httpsRoute.childEnvironment(base: ["PATH": "/usr/bin", "HTTP_PROXY": "http://stale:1"])
        XCTAssertEqual(env["https_proxy"], "http://127.0.0.1:2222")
        XCTAssertEqual(env["http_proxy"], "http://127.0.0.1:2222")
        XCTAssertEqual(env["NO_PROXY"], "*.internal,localhost")
        // Simulate yt-dlp external.py FFmpegFD overriding http_proxy with --proxy value:
        if let proxyArg = httpsRoute.ytDlpProxyArguments().last {
            env["HTTP_PROXY"] = proxyArg
            env["http_proxy"] = proxyArg
        }
        XCTAssertEqual(env["http_proxy"], env["https_proxy"], "After yt-dlp overrides FFmpeg http_proxy, https_proxy must still match")

        let bypassURL = try XCTUnwrap(URL(string: "https://api.internal/status"))
        let bypassRoute = await ProxyConfig.system.resolved(for: bypassURL, systemSettings: fixedSettings)
        XCTAssertEqual(bypassRoute.ytDlpProxyArguments(), ["--proxy", ""])
        let bypassEnv = bypassRoute.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://stale:1"])
        XCTAssertNil(bypassEnv["https_proxy"])
        XCTAssertNil(bypassEnv["http_proxy"])

        let socksOnly: [String: Any] = [
            "SOCKSEnable": 1, "SOCKSProxy": "127.0.0.1", "SOCKSPort": 1081,
        ]
        let socksURL = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=1"))
        let socksRoute = await ProxyConfig.system.resolved(for: socksURL, systemSettings: socksOnly)
        XCTAssertEqual(socksRoute.ytDlpProxyArguments(), ["--proxy", "socks5://127.0.0.1:1081"])
        let socksEnv = socksRoute.childEnvironment(base: ["PATH": "/usr/bin"])
        XCTAssertEqual(socksEnv["all_proxy"], "socks5://127.0.0.1:1081")
        XCTAssertNil(socksEnv["http_proxy"])
    }

    func testPACScriptResolutionAndFallback() async throws {
        let script = """
        function FindProxyForURL(url, host) {
            if (dnsDomainIs(host, ".video.test")) return "PROXY pac-proxy.local:8080; DIRECT";
            if (shExpMatch(host, "*.sock.test")) return "SOCKS 127.0.0.1:1080";
            return "DIRECT";
        }
        """
        let pacSettings: [String: Any] = [
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://pac.example.test/proxy.pac",
            "HTTPEnable": 1, "HTTPProxy": "10.0.0.1", "HTTPPort": 3128,
            "HTTPSEnable": 1, "HTTPSProxy": "10.0.0.1", "HTTPSPort": 3128,
        ]

        let httpProxyURL = try XCTUnwrap(URL(string: "https://cdn.video.test/master.m3u8"))
        let provider: @Sendable (URL) async throws -> String = { _ in script }
        let resolvedHTTP = await ProxyConfig.system.resolved(for: httpProxyURL, systemSettings: pacSettings, pacScriptProvider: provider)
        XCTAssertEqual(resolvedHTTP.ytDlpProxyArguments(), ["--proxy", "http://pac-proxy.local:8080"])
        XCTAssertEqual(resolvedHTTP.childEnvironment(base: ["PATH": "/usr/bin"])["https_proxy"], "http://pac-proxy.local:8080")

        let socksPACURL = try XCTUnwrap(URL(string: "https://a.sock.test/x"))
        let resolvedSOCKS = await ProxyConfig.system.resolved(for: socksPACURL, systemSettings: pacSettings, pacScriptProvider: provider)
        XCTAssertEqual(resolvedSOCKS.ytDlpProxyArguments(), ["--proxy", "socks5://127.0.0.1:1080"])

        let directPACURL = try XCTUnwrap(URL(string: "https://www.apple.com/"))
        let resolvedDirect = await ProxyConfig.system.resolved(for: directPACURL, systemSettings: pacSettings, pacScriptProvider: provider)
        XCTAssertEqual(resolvedDirect.ytDlpProxyArguments(), ["--proxy", ""])
        XCTAssertNil(resolvedDirect.childEnvironment(base: ["PATH": "/usr/bin"])["https_proxy"])

        let failingProvider: @Sendable (URL) async throws -> String = { _ in throw URLError(.cannotFindHost) }
        let fallback = await ProxyConfig.system.resolved(for: httpProxyURL, systemSettings: pacSettings, pacScriptProvider: failingProvider)
        XCTAssertEqual(fallback.ytDlpProxyArguments(), ["--proxy", "http://10.0.0.1:3128"])

        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pacFile = root.appendingPathComponent("proxy.pac")
        try script.write(to: pacFile, atomically: true, encoding: .utf8)
        var filePACSettings = pacSettings
        filePACSettings["ProxyAutoConfigURLString"] = pacFile.absoluteString
        let fromFile = await ProxyConfig.system.resolved(for: httpProxyURL, systemSettings: filePACSettings)
        XCTAssertEqual(fromFile.ytDlpProxyArguments(), ["--proxy", "http://pac-proxy.local:8080"])
    }

    func testServicesPassResolvedSystemProxyToArgsAndEnvironment() async throws {
        let route = SystemProxyRoute(
            ytDlpProxy: "http://127.0.0.1:9123",
            httpProxy: "http://127.0.0.1:9123",
            httpsProxy: "http://127.0.0.1:9123"
        )
        let proxy = ProxyConfig(mode: .system, systemRoute: route)

        let videoJSON = #"{"title":"T","_type":"video","duration":5,"formats":[{"format_id":"18","vcodec":"avc1","acodec":"mp4a","height":360}]}"#
        let captured = ArgAndEnvCapture()
        let service = YtDlpService(runner: { args, cfgProxy, _ in
            captured.record(args: args, env: cfgProxy.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://stale:1"]))
            return ProcessResult(exitCode: 0, stdout: videoJSON, stderr: "")
        })
        let cfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: "/tmp", proxy: proxy)
        _ = try await service.fetchVideoInfo(urlString: "https://www.youtube.com/watch?v=abc", configuration: cfg)
        let metaCall = try XCTUnwrap(captured.calls.first)
        assertHasProxyArgument(metaCall.args, expected: "http://127.0.0.1:9123")
        XCTAssertEqual(metaCall.env["https_proxy"], "http://127.0.0.1:9123")

        let downloadCapture = ArgAndEnvCapture()
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outputFile = root.appendingPathComponent("out.mp4")
        let downloader = DownloadService(runner: { _, args, cfgProxy, _, onLine in
            downloadCapture.record(args: args, env: cfgProxy.childEnvironment(base: ["PATH": "/usr/bin", "http_proxy": "http://stale:1"]))
            try? Data("ok".utf8).write(to: outputFile)
            await onLine("EVDFILE|\(outputFile.path)")
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        })
        let dcfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: root.path, proxy: proxy)
        _ = try await downloader.download(configuration: dcfg, url: "https://www.youtube.com/watch?v=abc", selector: "best", extraArgs: [], allParts: false, session: DownloadSession()) { _ in }
        let dlCall = try XCTUnwrap(downloadCapture.calls.first)
        assertHasProxyArgument(dlCall.args, expected: "http://127.0.0.1:9123")
        XCTAssertEqual(dlCall.env["https_proxy"], "http://127.0.0.1:9123")
        XCTAssertEqual(dlCall.env["http_proxy"], "http://127.0.0.1:9123")
    }

    private func assertHasProxyArgument(_ args: [String], expected: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let idx = args.firstIndex(of: "--proxy"), idx + 1 < args.count else {
            return XCTFail("Missing --proxy in \(args)", file: file, line: line)
        }
        XCTAssertEqual(args[idx + 1], expected, file: file, line: line)
    }

    func testFFmpegPairDetectionRequiresColocatedProbeAndLame() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root.appendingPathComponent("appdata", isDirectory: true))
        let manager = ToolManager(paths: paths)

        let goodDir = root.appendingPathComponent("good-bin", isDirectory: true)
        try writeScript(goodDir.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: true))
        try writeScript(goodDir.appendingPathComponent("ffprobe"), body: fakeFFprobe())

        let goodSnapshot = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: goodDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: goodDir.appendingPathComponent("ffprobe").path
        ))
        XCTAssertFalse(goodSnapshot.missingTools.contains(.ffmpeg))
        XCTAssertEqual(canonical(goodSnapshot.ffmpegPath), canonical(goodDir.appendingPathComponent("ffmpeg").path))
        XCTAssertEqual(canonical(goodSnapshot.ffprobePath), canonical(goodDir.appendingPathComponent("ffprobe").path))
        XCTAssertEqual(goodSnapshot.item(for: .ffmpeg)?.isAppManaged, false)
        let cfg = goodSnapshot.configuration(downloadDirectory: root.path)
        XCTAssertEqual(canonical(cfg.ffmpegDirectory), canonical(goodDir.path))

        let noProbeDir = root.appendingPathComponent("no-probe-bin", isDirectory: true)
        try writeScript(noProbeDir.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: true))
        let otherProbeDir = root.appendingPathComponent("other-probe-bin", isDirectory: true)
        try writeScript(otherProbeDir.appendingPathComponent("ffprobe"), body: fakeFFprobe())

        let splitSnapshot = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: noProbeDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: otherProbeDir.appendingPathComponent("ffprobe").path
        ))
        if !splitSnapshot.ffmpegPath.isEmpty {
            XCTAssertNotEqual(canonical(splitSnapshot.ffmpegPath), canonical(noProbeDir.appendingPathComponent("ffmpeg").path), "ffmpeg without co-located ffprobe must not be paired with a remote ffprobe")
            XCTAssertEqual(canonical(URL(fileURLWithPath: splitSnapshot.ffprobePath).deletingLastPathComponent().path),
                           canonical(URL(fileURLWithPath: splitSnapshot.ffmpegPath).deletingLastPathComponent().path))
        } else {
            XCTAssertTrue(splitSnapshot.missingTools.contains(.ffmpeg))
        }

        let noLameDir = root.appendingPathComponent("no-lame-bin", isDirectory: true)
        try writeScript(noLameDir.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: false))
        try writeScript(noLameDir.appendingPathComponent("ffprobe"), body: fakeFFprobe())
        let noLameSnapshot = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: noLameDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: noLameDir.appendingPathComponent("ffprobe").path
        ))
        XCTAssertNotEqual(canonical(noLameSnapshot.ffmpegPath), canonical(noLameDir.appendingPathComponent("ffmpeg").path), "FFmpeg lacking libmp3lame must not be accepted as ready")

        try FileManager.default.createDirectory(at: paths.toolsDirectory, withIntermediateDirectories: true)
        try writeScript(paths.toolsDirectory.appendingPathComponent("ffmpeg"), body: fakeFFmpeg(withLame: true))
        try writeScript(paths.toolsDirectory.appendingPathComponent("ffprobe"), body: fakeFFprobe())
        let fallbackManaged = await manager.detectTools(savedSettings: AppSettings(
            ffmpegPath: noLameDir.appendingPathComponent("ffmpeg").path,
            ffprobePath: noLameDir.appendingPathComponent("ffprobe").path
        ))
        XCTAssertTrue(fallbackManaged.ffmpegPath.contains(paths.toolsDirectory.path))
        XCTAssertTrue(fallbackManaged.item(for: .ffmpeg)?.isAppManaged == true)
        XCTAssertFalse(fallbackManaged.missingTools.contains(.ffmpeg))
    }

    func testAtomicReplacementProtectsTargetAndRecoversFromCrash() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        try paths.makeToolsDirectory()
        let manager = ToolManager(paths: paths)
        let target = paths.toolsDirectory.appendingPathComponent("yt-dlp")

        let v1 = root.appendingPathComponent("yt-v1")
        try writeScript(v1, body: fakeYTDlp(version: "2025.01.01"))
        try await manager.replaceSingleBinary(from: v1, to: target, kind: .ytDlp, proxy: .direct)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), fakeYTDlp(version: "2025.01.01"))

        let broken = root.appendingPathComponent("yt-broken")
        try writeScript(broken, body: "#!/bin/sh\nexit 1\n")
        do {
            try await manager.replaceSingleBinary(from: broken, to: target, kind: .ytDlp, proxy: .direct)
            XCTFail("Broken staged binary must fail verification")
        } catch is ToolError {
            // Expected: target untouched.
        }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), fakeYTDlp(version: "2025.01.01"))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        let v2 = root.appendingPathComponent("yt-v2")
        try writeScript(v2, body: fakeYTDlp(version: "2026.02.02"))
        try await manager.replaceSingleBinary(from: v2, to: target, kind: .ytDlp, proxy: .direct)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), fakeYTDlp(version: "2026.02.02"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: target.path))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        let ffmpegTarget = paths.toolsDirectory.appendingPathComponent("ffmpeg")
        let probeTarget = paths.toolsDirectory.appendingPathComponent("ffprobe")
        try writeScript(ffmpegTarget, body: fakeFFmpeg(withLame: true))
        try writeScript(probeTarget, body: fakeFFprobe())
        let badFF = root.appendingPathComponent("ffmpeg-bad")
        try writeScript(badFF, body: fakeFFmpeg(withLame: false))
        let newProbe = root.appendingPathComponent("ffprobe-new")
        try writeScript(newProbe, body: fakeFFprobe())

        do {
            try await manager.replaceFFmpegPair(stagedFFmpeg: badFF, stagedFFprobe: newProbe, proxy: .direct)
            XCTFail("Incomplete FFmpeg pair must fail verification")
        } catch is ToolError {
            // Expected: old pair untouched.
        }
        XCTAssertEqual(try String(contentsOf: ffmpegTarget, encoding: .utf8), fakeFFmpeg(withLame: true))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        let movedTarget = paths.toolsDirectory.appendingPathComponent("deno")
        try writeScript(movedTarget, body: "#!/bin/sh\necho deno 2.8.0\n")
        let movedBackup = movedTarget.appendingPathExtension("old")
        try FileManager.default.moveItem(at: movedTarget, to: movedBackup)

        try writeScript(ffmpegTarget, body: fakeFFmpeg(withLame: true))
        let ffBackup = ffmpegTarget.appendingPathExtension("old")
        try FileManager.default.moveItem(at: ffmpegTarget, to: ffBackup)

        let staleBackup = target.appendingPathExtension("old")
        try writeScript(staleBackup, body: fakeYTDlp(version: "2000.01.01"))

        let oldStaging = paths.toolsDirectory.appendingPathComponent(".yt-dlp.staging-old")
        try writeScript(oldStaging, body: "old")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: oldStaging.path)
        let recentStaging = paths.toolsDirectory.appendingPathComponent(".yt-dlp.staging-recent")
        try writeScript(recentStaging, body: "recent")

        let recoveredSnapshot = await manager.detectTools(savedSettings: AppSettings(ytDlpPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedTarget.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedBackup.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ffmpegTarget.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ffBackup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleBackup.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldStaging.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentStaging.path))
        XCTAssertEqual(recoveredSnapshot.ytDlpPath, target.standardizedFileURL.path, "detectTools should find restored yt-dlp: \(recoveredSnapshot)")
    }

    private func assertCleanToolsDirectory(_ dir: URL) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let leftovers = names.filter { $0.contains(".staging-") || $0.hasSuffix(".old") || $0.contains(".old.tmp-") }
        XCTAssertTrue(leftovers.isEmpty, "Unexpected leftover files in tools dir: \(leftovers)")
    }

    func testInvalidManualProxyFailsClosedEverywhere() async throws {
        let bad = ProxyConfig.manual("http://127.0.0.1:99999")
        XCTAssertNotNil(bad.validationError)
        XCTAssertEqual(bad.ytDlpProxyArguments(), ["--proxy", "http://127.0.0.1:9"])
        let sessionDict = bad.urlSessionConfiguration().connectionProxyDictionary ?? [:]
        XCTAssertEqual(sessionDict["HTTPProxy"] as? String, "127.0.0.1")
        XCTAssertEqual((sessionDict["HTTPPort"] as? NSNumber)?.intValue, 9)
        XCTAssertEqual(sessionDict["HTTPSProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(bad.childEnvironment(base: ["PATH": "/usr/bin"])["https_proxy"], "http://127.0.0.1:9")

        let runnerCalls = NSLockCounter()
        let ytService = YtDlpService(runner: { _, _, _ in
            runnerCalls.increment()
            return ProcessResult(exitCode: 0, stdout: "{}", stderr: "")
        })
        let ytCfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: "/tmp", proxy: bad)
        do {
            _ = try await ytService.fetchVideoInfo(urlString: "https://example.com/v", configuration: ytCfg)
            XCTFail("Invalid manual proxy must fail before yt-dlp runs")
        } catch let error as VideoFetchError {
            XCTAssertTrue(error.localizedDescription.contains("手动代理"), error.localizedDescription)
        }

        let dlRunnerCalls = NSLockCounter()
        let dlService = DownloadService(runner: { _, _, _, _, _ in
            dlRunnerCalls.increment()
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        })
        let dlCfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: "/tmp", proxy: bad)
        do {
            _ = try await dlService.download(configuration: dlCfg, url: "https://example.com/v", selector: "best", extraArgs: [], allParts: false, session: DownloadSession()) { _ in }
            XCTFail("Invalid manual proxy must fail before download runs")
        } catch let error as DownloadError {
            XCTAssertTrue(error.localizedDescription.contains("手动代理"), error.localizedDescription)
        }

        do {
            _ = try await NetworkClient(proxy: bad).fetchData(from: URL(string: "https://example.com")!)
            XCTFail("NetworkClient.fetchData must reject invalid manual proxy")
        } catch let error as ToolError {
            guard case .invalidProxy = error else { return XCTFail("Expected invalidProxy, got \(error)") }
        }
        do {
            _ = try await NetworkClient(proxy: bad).downloadFile(
                from: URL(string: "https://example.com")!,
                to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("never-\(UUID().uuidString)"),
                label: "test"
            )
            XCTFail("NetworkClient.downloadFile must reject invalid manual proxy")
        } catch let error as ToolError {
            guard case .invalidProxy = error else { return XCTFail("Expected invalidProxy, got \(error)") }
        }

        XCTAssertEqual(runnerCalls.value, 0)
        XCTAssertEqual(dlRunnerCalls.value, 0)
    }

    func testSlowPACScriptHonorsDefaultTimeoutAndCachesNegativeResult() async throws {
        let slowScript = """
        function FindProxyForURL(url, host) {
            var t = Date.now();
            while (Date.now() - t < 15000) {}
            return "PROXY slow-never.test:8080";
        }
        """
        XCTAssertEqual(SystemProxyResolver.pacEvaluationTimeout, 5)
        let pacSettings: [String: Any] = [
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://slow-pac.example.test/\(UUID().uuidString).pac",
            "HTTPEnable": 1, "HTTPProxy": "10.0.0.1", "HTTPPort": 3128,
            "HTTPSEnable": 1, "HTTPSProxy": "10.0.0.1", "HTTPSPort": 3128,
        ]
        let provider: @Sendable (URL) async throws -> String = { _ in slowScript }
        let target = try XCTUnwrap(URL(string: "https://video-slow-pac.test/a.m3u8"))

        let start = Date()
        let first = await ProxyConfig.system.resolved(for: target, systemSettings: pacSettings, pacScriptProvider: provider)
        let firstElapsed = Date().timeIntervalSince(start)
        print("[pac-timeout] first slow PAC elapsed=\(String(format: "%.2f", firstElapsed))s")
        XCTAssertGreaterThan(firstElapsed, 4.0)
        XCTAssertLessThan(firstElapsed, 8.5, "Default 5s PAC timeout must return near 5s instead of waiting for slow script")
        XCTAssertEqual(first.ytDlpProxyArguments(), ["--proxy", "http://10.0.0.1:3128"])

        let secondStart = Date()
        let second = await ProxyConfig.system.resolved(for: target, systemSettings: pacSettings, pacScriptProvider: provider)
        let secondElapsed = Date().timeIntervalSince(secondStart)
        XCTAssertLessThan(secondElapsed, 1.5, "Negative cache must make repeat calls return quickly: \(secondElapsed)")
        XCTAssertEqual(second.ytDlpProxyArguments(), first.ytDlpProxyArguments())
    }

    func testHeterogeneousPACRouteNeverSplitsYtDlpAndFFmpegProxies() async throws {
        let script = """
        function FindProxyForURL(url, host) {
            if (dnsDomainIs(host, "split.test")) return "SOCKS 127.0.0.1:1080";
            if (dnsDomainIs(host, "multi.test")) return "PROXY 10.1.1.1:8080; SOCKS 127.0.0.1:1080";
            return "DIRECT";
        }
        """
        let settings: [String: Any] = [
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://pac-split.example.test/proxy.pac",
            "HTTPEnable": 1, "HTTPProxy": "10.9.9.9", "HTTPPort": 1111,
        ]
        let provider: @Sendable (URL) async throws -> String = { _ in script }

        let socksPAC = await ProxyConfig.system.resolved(
            for: URL(string: "https://split.test/v"), systemSettings: settings, pacScriptProvider: provider
        )
        XCTAssertEqual(socksPAC.ytDlpProxyArguments(), ["--proxy", "socks5://127.0.0.1:1080"])
        let socksEnv = socksPAC.childEnvironment(base: ["PATH": "/usr/bin"])
        XCTAssertNil(socksEnv["http_proxy"], "Do not hand FFmpeg an unrelated HTTP proxy or mismatched http_proxy")
        XCTAssertNil(socksEnv["https_proxy"])
        XCTAssertEqual(socksEnv["all_proxy"], "socks5://127.0.0.1:1080")

        let httpPAC = await ProxyConfig.system.resolved(
            for: URL(string: "https://multi.test/v"), systemSettings: settings, pacScriptProvider: provider
        )
        XCTAssertEqual(httpPAC.ytDlpProxyArguments(), ["--proxy", "http://10.1.1.1:8080"])
        XCTAssertEqual(httpPAC.childEnvironment(base: ["PATH": "/usr/bin"])["https_proxy"], "http://10.1.1.1:8080")
    }

    func testFFmpegPairTransactionRecoveryNeverLeavesMixedVersions() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        try paths.makeToolsDirectory()
        let manager = ToolManager(paths: paths)
        let ffTarget = paths.toolsDirectory.appendingPathComponent("ffmpeg")
        let probeTarget = paths.toolsDirectory.appendingPathComponent("ffprobe")

        let v1FF = fakeFFmpeg(withLame: true, version: "1.0-old")
        let v1Probe = fakeFFprobe(version: "1.0-old")
        try writeScript(ffTarget, body: v1FF)
        try writeScript(probeTarget, body: v1Probe)
        try FileManager.default.copyItem(at: ffTarget, to: ffTarget.appendingPathExtension("old"))
        try FileManager.default.copyItem(at: probeTarget, to: probeTarget.appendingPathExtension("old"))
        try manager.writeFFmpegPairTransactionMarker(hadFF: true, hadProbe: true)

        // Simulate crash right after ffmpeg rename but before ffprobe rename.
        try writeScript(ffTarget, body: fakeFFmpeg(withLame: true, version: "2.0-new"))
        _ = await manager.detectTools(savedSettings: AppSettings(ffmpegPath: ffTarget.path, ffprobePath: probeTarget.path))

        XCTAssertEqual(try String(contentsOf: ffTarget, encoding: .utf8), v1FF, "Interrupted pair swap must roll back ffmpeg to old version")
        XCTAssertEqual(try String(contentsOf: probeTarget, encoding: .utf8), v1Probe)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.ffmpegPairTransactionURL.path))
        try assertCleanToolsDirectory(paths.toolsDirectory)

        // Fresh-install crash: hadFF=false/hadProbe=false with only first target written must clean partial pair.
        try FileManager.default.removeItem(at: ffTarget)
        try FileManager.default.removeItem(at: probeTarget)
        try manager.writeFFmpegPairTransactionMarker(hadFF: false, hadProbe: false)
        try writeScript(ffTarget, body: fakeFFmpeg(withLame: true, version: "2.0-new"))
        let afterFreshCrash = await manager.detectTools(savedSettings: AppSettings())
        XCTAssertFalse(FileManager.default.fileExists(atPath: ffTarget.path), "Incomplete fresh-install target must be removed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.ffmpegPairTransactionURL.path))
        if !afterFreshCrash.ffmpegPath.isEmpty {
            XCTAssertFalse(afterFreshCrash.ffprobePath.isEmpty)
            XCTAssertEqual(
                canonical(URL(fileURLWithPath: afterFreshCrash.ffmpegPath).deletingLastPathComponent().path),
                canonical(URL(fileURLWithPath: afterFreshCrash.ffprobePath).deletingLastPathComponent().path)
            )
        } else {
            XCTAssertTrue(afterFreshCrash.missingTools.contains(.ffmpeg))
        }

        // Normal commit path leaves neither marker nor backups.
        let stagedFF = root.appendingPathComponent("staged-ffmpeg")
        let stagedProbe = root.appendingPathComponent("staged-ffprobe")
        try writeScript(stagedFF, body: fakeFFmpeg(withLame: true, version: "3.0-committed"))
        try writeScript(stagedProbe, body: fakeFFprobe(version: "3.0-committed"))
        try await manager.replaceFFmpegPair(stagedFFmpeg: stagedFF, stagedFFprobe: stagedProbe, proxy: .direct)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.ffmpegPairTransactionURL.path))
        XCTAssertEqual(try String(contentsOf: ffTarget, encoding: .utf8), fakeFFmpeg(withLame: true, version: "3.0-committed"))
        try assertCleanToolsDirectory(paths.toolsDirectory)
    }

    func testConcurrentDistinctSlowPACsRespectTimeout() async throws {
        let start = Date()
        let routes = await withTaskGroup(of: (Int, SystemProxyRoute).self) { group -> [SystemProxyRoute] in
            for i in 0..<6 {
                group.addTask {
                    let pacSettings: [String: Any] = [
                        "ProxyAutoConfigEnable": 1,
                        "ProxyAutoConfigURLString": "https://multi-slow-pac.example.test/\(i).pac",
                        "HTTPEnable": 1, "HTTPProxy": "10.0.0.1", "HTTPPort": 3128,
                        "HTTPSEnable": 1, "HTTPSProxy": "10.0.0.1", "HTTPSPort": 3128,
                    ]
                    let script = """
                    // \(i)-\(UUID().uuidString)
                    function FindProxyForURL(url, host) {
                        var t = Date.now();
                        while (Date.now() - t < 8000) {}
                        return "PROXY should-never-be-used.test:8080";
                    }
                    """
                    let provider: @Sendable (URL) async throws -> String = { _ in script }
                    let url = URL(string: "https://distinct-\(i).test/v")!
                    let route = await SystemProxyResolver.resolve(for: url, settings: pacSettings, pacScriptProvider: provider, pacTimeout: 0.5)
                    return (i, route)
                }
            }
            var collected: [(Int, SystemProxyRoute)] = []
            for await item in group { collected.append(item) }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(routes.count, 6)
        for route in routes {
            XCTAssertEqual(route.ytDlpProxy, "http://10.0.0.1:3128")
        }
        XCTAssertLessThan(elapsed, 3.5, "Concurrent slow PAC calls must respect caller timeout without blocking each other: \(elapsed)s")
    }

    func testStuckPACScriptsDoNotStarveUnrelatedPACScript() async throws {
        let slowSettings: [String: Any] = [
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://starve-slow.example.test/\(UUID().uuidString).pac",
            "HTTPEnable": 1, "HTTPProxy": "10.0.0.1", "HTTPPort": 3128,
            "HTTPSEnable": 1, "HTTPSProxy": "10.0.0.1", "HTTPSPort": 3128,
        ]
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<2 {
                group.addTask {
                    let script = "// starve-\(i)-\(UUID().uuidString)\nfunction FindProxyForURL(u,h){ var t=Date.now(); while(Date.now()-t<8000){} return 'PROXY never-used.test:1'; }"
                    let provider: @Sendable (URL) async throws -> String = { _ in script }
                    _ = await SystemProxyResolver.resolve(for: URL(string: "https://starve-\(i).test/")!, settings: slowSettings, pacScriptProvider: provider, pacTimeout: 0.5)
                }
            }
        }

        let healthySettings: [String: Any] = [
            "ProxyAutoConfigEnable": 1,
            "ProxyAutoConfigURLString": "https://healthy-pac.example.test/\(UUID().uuidString).pac",
            "HTTPEnable": 1, "HTTPProxy": "10.0.0.1", "HTTPPort": 3128,
        ]
        let healthyProvider: @Sendable (URL) async throws -> String = { _ in
            "function FindProxyForURL(u,h){ return 'PROXY healthy-proxy.test:8080'; }"
        }
        let route = await SystemProxyResolver.resolve(for: URL(string: "https://www.youtube.com/watch?v=x")!, settings: healthySettings, pacScriptProvider: healthyProvider)
        XCTAssertEqual(route.ytDlpProxy, "http://healthy-proxy.test:8080", "A stuck script's leftover background worker must never block an unrelated PAC script")
    }

    func testInterruptedBackupTempNeverOverwritesIntactTargets() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        try paths.makeToolsDirectory()
        let manager = ToolManager(paths: paths)

        let ffTarget = paths.toolsDirectory.appendingPathComponent("ffmpeg")
        let probeTarget = paths.toolsDirectory.appendingPathComponent("ffprobe")
        let ytTarget = paths.toolsDirectory.appendingPathComponent("yt-dlp")
        let v1FF = fakeFFmpeg(withLame: true, version: "5.0-intact")
        let v1Probe = fakeFFprobe(version: "5.0-intact")
        let v1Yt = fakeYTDlp(version: "2025.05.05")
        try writeScript(ffTarget, body: v1FF)
        try writeScript(probeTarget, body: v1Probe)
        try writeScript(ytTarget, body: v1Yt)

        // Simulate crash while copying first backup to temp file, before atomic rename to .old:
        // original targets are untouched, formal .old does not exist yet, only partial .old.tmp-* files exist.
        try manager.writeFFmpegPairTransactionMarker(hadFF: true, hadProbe: true)
        let tempFiles = [
            paths.toolsDirectory.appendingPathComponent(".ffmpeg.old.tmp-crashed1"),
            paths.toolsDirectory.appendingPathComponent(".ffprobe.old.tmp-crashed2"),
            paths.toolsDirectory.appendingPathComponent(".yt-dlp.old.tmp-crashed3"),
        ]
        for temp in tempFiles {
            try writeScript(temp, body: "partial-backup-garbage")
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: temp.path)
        }

        _ = await manager.detectTools(savedSettings: AppSettings(ytDlpPath: ytTarget.path, ffmpegPath: ffTarget.path, ffprobePath: probeTarget.path))

        XCTAssertEqual(try String(contentsOf: ffTarget, encoding: .utf8), v1FF, "Partial backup temp file must never overwrite intact ffmpeg")
        XCTAssertEqual(try String(contentsOf: probeTarget, encoding: .utf8), v1Probe)
        XCTAssertEqual(try String(contentsOf: ytTarget, encoding: .utf8), v1Yt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.ffmpegPairTransactionURL.path))
        try assertCleanToolsDirectory(paths.toolsDirectory)
    }
}

private final class NSLockCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private final class ArgAndEnvCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [(args: [String], env: [String: String])] = []

    var calls: [(args: [String], env: [String: String])] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func record(args: [String], env: [String: String]) {
        lock.lock()
        storage.append((args, env))
        lock.unlock()
    }
}
