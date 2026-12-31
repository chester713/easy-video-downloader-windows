import AppKit
import SwiftUI
import XCTest
@testable import EasyVideoDownloaderKit

final class UISnapshotTests: XCTestCase {
    @MainActor
    func testRenderViewsAndExerciseViewModelEndToEnd() async throws {
        guard let outputDirPath = ProcessInfo.processInfo.environment["EVD_UI_SNAPSHOT_DIR"], !outputDirPath.isEmpty else {
            throw XCTSkip("Set EVD_UI_SNAPSHOT_DIR to run offscreen UI rendering checks.")
        }
        let outputDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let paths = try await prepareIsolatedEnvironment(in: outputDir.appendingPathComponent("e2e", isDirectory: true))

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let vm = AppViewModel(paths: paths)
        await vm.refreshTools(allowAutoUpdate: false)
        XCTAssertTrue(vm.setup.isReady, "Expected tools ready in view model")

        let readyImage = try await renderView(ContentView().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 780, height: 640), settleSeconds: 0.4)
        try writePNG(readyImage, to: outputDir.appendingPathComponent("01-ready.png"))

        let videoURL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        vm.urlText = videoURL
        vm.findVideo()
        await waitUntil(timeout: 120) { !vm.isBusy }
        XCTAssertNotNil(vm.video, "Expected video loaded via ViewModel: \(vm.message)")
        XCTAssertFalse(vm.qualityChoices.isEmpty)

        let loadedImage = try await renderView(ContentView().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 780, height: 860), settleSeconds: 3.0)
        try writePNG(loadedImage, to: outputDir.appendingPathComponent("02-video-loaded.png"))

        vm.exactFormatsExpanded = true
        vm.selectedExactFormatID = vm.exactFormats.first?.id
        let exactImage = try await renderView(ContentView().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 780, height: 920), settleSeconds: 1.0)
        try writePNG(exactImage, to: outputDir.appendingPathComponent("03-exact-formats.png"))

        vm.selectedExactFormatID = nil
        vm.startDownload()
        XCTAssertTrue(vm.isDownloading)
        await waitUntil(timeout: 120) { !vm.isBusy }
        XCTAssertTrue(vm.downloadCompleted, "Expected MP4 download completed via ViewModel: \(vm.message)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: vm.lastFilePath))

        let doneImage = try await renderView(ContentView().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 780, height: 860), settleSeconds: 1.5)
        try writePNG(doneImage, to: outputDir.appendingPathComponent("04-download-done.png"))

        let vmError = AppViewModel(paths: paths)
        await vmError.refreshTools(allowAutoUpdate: false)
        vmError.urlText = "not-a-valid-url"
        vmError.findVideo()
        XCTAssertEqual(vmError.messageStyle, .error)
        let errorImage = try await renderView(ContentView().environmentObject(vmError).preferredColorScheme(.light), size: NSSize(width: 780, height: 640), settleSeconds: 0.4)
        try writePNG(errorImage, to: outputDir.appendingPathComponent("06-error-banner.png"))

        XCTAssertFalse(vm.updateProxy(mode: .manual, manualURL: "ftp://invalid host"))
        let sheetImage = try await renderView(NetworkSettingsSheet().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 500, height: 560), settleSeconds: 0.5)
        try writePNG(sheetImage, to: outputDir.appendingPathComponent("07-network-settings.png"))
    }

    @MainActor
    func testFastVisualSnapshotsOnly() async throws {
        guard let outputDirPath = ProcessInfo.processInfo.environment["EVD_UI_SNAPSHOT_DIR"], !outputDirPath.isEmpty else {
            throw XCTSkip("Set EVD_UI_SNAPSHOT_DIR to render snapshots.")
        }
        let outputDir = URL(fileURLWithPath: outputDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let paths = try await prepareIsolatedEnvironment(in: outputDir.appendingPathComponent("visual", isDirectory: true))

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let fixture = makeFixtureVideo()
        let vm = AppViewModel(paths: paths)
        await vm.refreshTools(allowAutoUpdate: false)
        XCTAssertTrue(vm.setup.isReady)

        let readyImage = try await renderView(ContentView().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 780, height: 480), settleSeconds: 0.5)
        try writePNG(readyImage, to: outputDir.appendingPathComponent("01-ready.png"))

        let vmLoaded = AppViewModel(paths: paths)
        await vmLoaded.refreshTools(allowAutoUpdate: false)
        vmLoaded.video = fixture
        vmLoaded.urlText = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        vmLoaded.qualityChoices = FormatLogic.qualityChoices(for: fixture)
        vmLoaded.selectedQualityID = FormatLogic.defaultQualityID(for: vmLoaded.qualityChoices)
        vmLoaded.exactFormats = Array(FormatLogic.formatChoices(for: fixture).dropFirst(2).reversed())
        let loadedImage = try await renderView(ContentView().environmentObject(vmLoaded).preferredColorScheme(.light), size: NSSize(width: 780, height: 700), settleSeconds: 3.0)
        try writePNG(loadedImage, to: outputDir.appendingPathComponent("02-video-loaded.png"))

        vmLoaded.exactFormatsExpanded = true
        vmLoaded.selectedExactFormatID = vmLoaded.exactFormats.first?.id
        let exactImage = try await renderView(ContentView().environmentObject(vmLoaded).preferredColorScheme(.light), size: NSSize(width: 780, height: 960), settleSeconds: 1.0)
        try writePNG(exactImage, to: outputDir.appendingPathComponent("03-exact-formats.png"))

        let vmDone = AppViewModel(paths: paths)
        await vmDone.refreshTools(allowAutoUpdate: false)
        vmDone.video = fixture
        vmDone.urlText = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        vmDone.qualityChoices = FormatLogic.qualityChoices(for: fixture)
        vmDone.selectedQualityID = FormatLogic.defaultQualityID(for: vmDone.qualityChoices)
        vmDone.lastFilePath = "/tmp/Me at the zoo [jNQXAC9IVRw].mp4"
        vmDone.downloadCompleted = true
        let doneImage = try await renderView(ContentView().environmentObject(vmDone).preferredColorScheme(.light), size: NSSize(width: 780, height: 780), settleSeconds: 1.5)
        try writePNG(doneImage, to: outputDir.appendingPathComponent("04-done.png"))

        let vmProgress = AppViewModel(paths: paths)
        await vmProgress.refreshTools(allowAutoUpdate: false)
        vmProgress.video = fixture
        vmProgress.urlText = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        vmProgress.qualityChoices = FormatLogic.qualityChoices(for: fixture)
        vmProgress.selectedQualityID = FormatLogic.defaultQualityID(for: vmProgress.qualityChoices)
        vmProgress.isBusy = true
        vmProgress.isDownloading = true
        vmProgress.progressPercent = 37.5
        vmProgress.progressStatus = "正在下载视频…"
        vmProgress.progressDetail = "24.6 MB / 65.5 MB  ·  3.2 MB/s  ·  剩余 0:13"
        let progressImage = try await renderView(ContentView().environmentObject(vmProgress).preferredColorScheme(.light), size: NSSize(width: 780, height: 780), settleSeconds: 1.5)
        try writePNG(progressImage, to: outputDir.appendingPathComponent("05-progress.png"))

        let vmError = AppViewModel(paths: paths)
        await vmError.refreshTools(allowAutoUpdate: false)
        vmError.urlText = "not-a-valid-url"
        vmError.findVideo()
        let errorImage = try await renderView(ContentView().environmentObject(vmError).preferredColorScheme(.light), size: NSSize(width: 780, height: 480), settleSeconds: 0.5)
        try writePNG(errorImage, to: outputDir.appendingPathComponent("06-error.png"))

        let sheetImage = try await renderView(NetworkSettingsSheet().environmentObject(vm).preferredColorScheme(.light), size: NSSize(width: 500, height: 560), settleSeconds: 0.5)
        try writePNG(sheetImage, to: outputDir.appendingPathComponent("07-settings.png"))
    }

    private func prepareIsolatedEnvironment(in root: URL) async throws -> AppPaths {
        let paths = AppPaths(rootDirectory: root.appendingPathComponent("appdata", isDirectory: true))
        let rawProxy = ProcessInfo.processInfo.environment["EVD_TEST_PROXY"] ?? ""
        let proxy: ProxyConfig = rawProxy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .system : .manual(rawProxy)
        let downloadDir = root.appendingPathComponent("downloads", isDirectory: true).path
        let manager = ToolManager(paths: paths)

        let initialSettings = AppSettings(downloadDirectory: downloadDir, proxyMode: proxy.mode, proxyURLString: proxy.manualURL)
        let detected = await manager.detectTools(savedSettings: initialSettings)
        try await manager.installMissingTools(current: detected, proxy: proxy) { _ in }
        let snapshot = await manager.detectTools(savedSettings: initialSettings)
        guard snapshot.isReady else {
            throw NSError(domain: "UISnapshotTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Tools not ready after setup"])
        }

        let cfg = snapshot.configuration(downloadDirectory: downloadDir, proxy: proxy)
        try SettingsStore(paths: paths).saveSettings(AppSettings(
            ytDlpPath: cfg.ytDlpPath,
            ffmpegPath: cfg.ffmpegPath,
            ffprobePath: cfg.ffprobePath,
            denoPath: cfg.denoPath,
            downloadDirectory: downloadDir,
            proxyMode: proxy.mode,
            proxyURLString: proxy.manualURL
        ))
        try SettingsStore(paths: paths).savePreferences(GUIPreferences(autoUpdateTools: false, lastUpdateCheck: Date()))
        return paths
    }

    private func makeFixtureVideo() -> VideoInfo {
        VideoInfo(
            type: "video", id: "jNQXAC9IVRw",
            webpageURL: "https://www.youtube.com/watch?v=jNQXAC9IVRw",
            title: "Me at the zoo",
            uploader: "jawed",
            duration: 19,
            thumbnail: "https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg",
            formats: [
                FormatInfo(formatId: "137", ext: "mp4", vcodec: "avc1.640028", acodec: "none", width: 1920, height: 1080, fps: 30, filesize: 24_500_000, formatNote: "1080p"),
                FormatInfo(formatId: "136", ext: "mp4", vcodec: "avc1.64001f", acodec: "none", width: 1280, height: 720, fps: 30, filesize: 12_800_000, formatNote: "720p"),
                FormatInfo(formatId: "135", ext: "mp4", vcodec: "avc1.4d401f", acodec: "none", width: 854, height: 480, fps: 30, filesize: 6_900_000, formatNote: "480p"),
                FormatInfo(formatId: "18", ext: "mp4", vcodec: "avc1.42001E", acodec: "mp4a.40.2", width: 640, height: 360, fps: 30, filesize: 3_100_000, formatNote: "360p"),
                FormatInfo(formatId: "140", ext: "m4a", vcodec: "none", acodec: "mp4a.40.2", filesize: 310_000, formatNote: "medium", language: "en"),
            ]
        )
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    @MainActor
    private func renderView<V: View>(_ view: V, size: NSSize, settleSeconds: TimeInterval) async throws -> NSBitmapImageRep {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        window.displayIfNeeded()

        try? await Task.sleep(nanoseconds: UInt64(max(0, settleSeconds) * 1_000_000_000))
        window.displayIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let bounds = NSRect(origin: .zero, size: size)
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) else {
            window.orderOut(nil)
            throw NSError(domain: "UISnapshot", code: 1)
        }
        hosting.cacheDisplay(in: bounds, to: rep)
        window.orderOut(nil)
        return rep
    }

    private func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "UISnapshot", code: 2)
        }
        try data.write(to: url)
    }
}
