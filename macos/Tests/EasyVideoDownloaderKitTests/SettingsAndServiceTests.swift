import Foundation
import XCTest
@testable import EasyVideoDownloaderKit

final class SettingsAndServiceTests: XCTestCase {
    private func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("EVD Tests \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testSettingsRoundTripAndAppManagedDetection() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let store = SettingsStore(paths: paths)
        try paths.makeToolsDirectory()

        let settings = AppSettings(
            ytDlpPath: paths.toolsDirectory.appendingPathComponent("yt-dlp").path,
            downloadDirectory: "/tmp/My Downloads",
            proxyMode: .manual, proxyURLString: "http://127.0.0.1:7897"
        )
        try store.saveSettings(settings)
        XCTAssertEqual(store.loadSettings(), settings)

        var prefs = GUIPreferences(autoUpdateTools: false, lastUpdateCheck: Date(timeIntervalSince1970: 1_800_000_000))
        try store.savePreferences(prefs)
        XCTAssertEqual(store.loadPreferences(), prefs)
        XCTAssertFalse(store.loadPreferences().isUpdateDue(now: Date(timeIntervalSince1970: 1_900_000_000)))
        prefs.autoUpdateTools = true
        XCTAssertTrue(prefs.isUpdateDue(now: Date(timeIntervalSince1970: 1_900_000_000)))

        let inside = paths.toolsDirectory.appendingPathComponent("yt-dlp")
        try Data().write(to: inside)
        XCTAssertTrue(paths.isAppManagedPath(inside.path))

        let external = root.appendingPathComponent("external-bin")
        try Data().write(to: external)
        let linkInside = paths.toolsDirectory.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: linkInside, withDestinationURL: external)
        XCTAssertFalse(paths.isAppManagedPath(linkInside.path), "Symlink pointing outside tools dir must not count as app-managed")
    }

    func testPreferencesUpdateDueRules() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(GUIPreferences(autoUpdateTools: true, lastUpdateCheck: nil).isUpdateDue(now: now))
        XCTAssertFalse(GUIPreferences(autoUpdateTools: true, lastUpdateCheck: now.addingTimeInterval(-3600)).isUpdateDue(now: now))
        XCTAssertTrue(GUIPreferences(autoUpdateTools: true, lastUpdateCheck: now.addingTimeInterval(-25 * 3600)).isUpdateDue(now: now))
        XCTAssertTrue(GUIPreferences(autoUpdateTools: true, lastUpdateCheck: now.addingTimeInterval(3600)).isUpdateDue(now: now))
        XCTAssertFalse(GUIPreferences(autoUpdateTools: false, lastUpdateCheck: nil).isUpdateDue(now: now))
    }

    func testVideoInfoLossyJSONDecoding() throws {
        let json = """
        {
          "title": "Demo",
          "duration": 19,
          "_type": "video",
          "is_live": false,
          "formats": [
            {"format_id": 137, "fps": 30, "filesize": 12345.0, "vcodec": "avc1", "acodec": "none"},
            {"format_id": "140", "fps": "29.97", "vcodec": null, "acodec": "none"}
          ]
        }
        """.data(using: .utf8)!
        let info = try JSONDecoder().decode(VideoInfo.self, from: json)
        XCTAssertEqual(info.title, "Demo")
        XCTAssertEqual(info.duration, 19)
        XCTAssertEqual(info.formats?.count, 2)
        XCTAssertEqual(info.formats?[0].formatId, "137")
        XCTAssertEqual(info.formats?[1].fps, 29.97)
    }

    func testYtDlpServiceSingleVideoAndArguments() async throws {
        let videoJSON = #"{"title":"Me at the zoo","_type":"video","duration":19,"formats":[{"format_id":"18","vcodec":"avc1","acodec":"mp4a","height":240}]}"#
        let recorder = CallRecorder()
        let service = YtDlpService(runner: { args, proxy, _ in
            recorder.record(args)
            XCTAssertEqual(proxy.mode, .manual)
            XCTAssertEqual(proxy.normalizedManualURL, "http://127.0.0.1:7897")
            return ProcessResult(exitCode: 0, stdout: videoJSON, stderr: "")
        })
        let cfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", denoPath: "/tools/deno", downloadDirectory: "/tmp", proxy: .manual("http://127.0.0.1:7897"))
        let outcome = try await service.fetchVideoInfo(urlString: "https://www.youtube.com/watch?v=jNQXAC9IVRw", configuration: cfg)
        XCTAssertFalse(outcome.isPlaylist)
        XCTAssertEqual(outcome.info.title, "Me at the zoo")
        XCTAssertEqual(recorder.calls.count, 1)
        let sent = recorder.calls[0]
        XCTAssertTrue(sent.contains("--flat-playlist"))
        XCTAssertTrue(sent.contains("--ignore-config"))
        XCTAssertTrue(sent.contains("--proxy"))
        XCTAssertTrue(sent.contains("deno:/tools/deno"))
        XCTAssertEqual(sent.last, "https://www.youtube.com/watch?v=jNQXAC9IVRw")
    }

    func testYtDlpServicePlaylistPicksFirstEntry() async throws {
        let recorder = CallRecorder()
        let service = YtDlpService(runner: { args, _, _ in
            recorder.record(args)
            if args.contains("--flat-playlist") {
                return ProcessResult(exitCode: 0, stdout: #"{"_type":"playlist","title":"List","entries":[{"id":"v1","url":"https://www.youtube.com/watch?v=v1"},{"id":"v2"}]}"#, stderr: "")
            }
            XCTAssertTrue(args.contains("--no-playlist"))
            XCTAssertFalse(args.contains("--flat-playlist"))
            return ProcessResult(exitCode: 0, stdout: #"{"_type":"video","id":"v1","title":"First video","formats":[{"format_id":"18","height":240,"vcodec":"avc1","acodec":"mp4a"}]}"#, stderr: "")
        })
        let cfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: "/tmp")
        let outcome = try await service.fetchVideoInfo(urlString: "https://www.youtube.com/playlist?list=abc", configuration: cfg)
        XCTAssertTrue(outcome.isPlaylist)
        XCTAssertEqual(outcome.playlistEntryCount, 2)
        XCTAssertEqual(outcome.info.title, "First video")
        XCTAssertEqual(recorder.calls.count, 2)
        XCTAssertEqual(recorder.calls[1].last, "https://www.youtube.com/watch?v=v1")
    }

    func testYtDlpServiceErrorAndEdgeCases() async throws {
        let cfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: "/tmp")

        let failing = YtDlpService(runner: { _, _, _ in
            ProcessResult(exitCode: 1, stdout: "", stderr: "ERROR: [youtube] abc: Video unavailable; please report this issue on github")
        })
        do {
            _ = try await failing.fetchVideoInfo(urlString: "https://example.com/x", configuration: cfg)
            XCTFail("Expected failure")
        } catch let error as VideoFetchError {
            XCTAssertEqual(error, .extractionFailed("Video unavailable"))
        }

        let emptyPlaylist = YtDlpService(runner: { _, _, _ in
            ProcessResult(exitCode: 0, stdout: #"{"_type":"playlist","entries":[]}"#, stderr: "")
        })
        do {
            _ = try await emptyPlaylist.fetchVideoInfo(urlString: "https://example.com/list", configuration: cfg)
            XCTFail("Expected empty playlist error")
        } catch let error as VideoFetchError {
            XCTAssertEqual(error, .emptyPlaylist)
        }

        let live = YtDlpService(runner: { _, _, _ in
            ProcessResult(exitCode: 0, stdout: #"{"_type":"video","is_live":true}"#, stderr: "")
        })
        do {
            _ = try await live.fetchVideoInfo(urlString: "https://example.com/live", configuration: cfg)
            XCTFail("Expected live stream error")
        } catch let error as VideoFetchError {
            XCTAssertEqual(error, .liveStream)
        }
    }

    func testDownloadServiceEventsAndFailure() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let expectedFile = root.appendingPathComponent("video.mp4")
        let recorder = ProgressRecorder()

        let okService = DownloadService(runner: { _, _, _, _, onLine in
            await onLine("EVD|524288|1048576|NA|1048576|10|avc1")
            await onLine("EVDPOST")
            try? Data("fake".utf8).write(to: expectedFile)
            await onLine("EVDFILE|\(expectedFile.path)")
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        })
        let cfg = ToolConfiguration(ytDlpPath: "/tools/yt-dlp", ffmpegPath: "/tools/ffmpeg", downloadDirectory: root.path)
        let result = try await okService.download(configuration: cfg, url: "https://example.com/v", selector: "best", extraArgs: [], allParts: false, session: DownloadSession()) { update in
            recorder.append(update)
        }
        XCTAssertEqual(result, expectedFile.path)
        XCTAssertEqual(recorder.updates.count, 2)
        XCTAssertEqual(recorder.updates[0].percent, 50, accuracy: 0.01)
        XCTAssertEqual(recorder.updates[1].percent, -1)

        let failService = DownloadService(runner: { _, _, _, _, _ in
            ProcessResult(exitCode: 1, stdout: "", stderr: "ERROR: [generic] test: Connection refused")
        })
        do {
            _ = try await failService.download(configuration: cfg, url: "https://example.com/v", selector: "best", extraArgs: [], allParts: false, session: DownloadSession()) { _ in }
            XCTFail("Expected download failure")
        } catch let error as DownloadError {
            if case .failed(let message) = error {
                XCTAssertTrue(message.contains("Connection refused"))
            } else {
                XCTFail("Unexpected error case")
            }
        }
    }

    func testToolUpdateSummaryText() {
        let summary = ToolManager.formatUpdateSummary([
            ToolUpdateResult(tool: .ytDlp, status: .current, detail: "2026.12.12"),
            ToolUpdateResult(tool: .ffmpeg, status: .skipped, detail: "本机管理"),
        ])
        XCTAssertEqual(summary, "所有应用管理的工具都是最新版本。")
    }
}

private final class CallRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [[String]] = []

    var calls: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func record(_ call: [String]) {
        lock.lock()
        storage.append(call)
        lock.unlock()
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [ProgressUpdate] = []

    var updates: [ProgressUpdate] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ update: ProgressUpdate) {
        lock.lock()
        storage.append(update)
        lock.unlock()
    }
}
