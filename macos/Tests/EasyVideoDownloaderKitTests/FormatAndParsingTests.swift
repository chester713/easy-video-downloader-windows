import XCTest
@testable import EasyVideoDownloaderKit

final class FormatAndParsingTests: XCTestCase {
    func testURLValidation() {
        XCTAssertTrue(FormatLogic.isValidHTTPURL("https://www.youtube.com/watch?v=abc"))
        XCTAssertTrue(FormatLogic.isValidHTTPURL("  http://example.com/video  "))
        XCTAssertFalse(FormatLogic.isValidHTTPURL("not a url"))
        XCTAssertFalse(FormatLogic.isValidHTTPURL("ftp://example.com/file"))
        XCTAssertFalse(FormatLogic.isValidHTTPURL("https://"))
        XCTAssertFalse(FormatLogic.isValidHTTPURL(""))
    }

    func testQualityChoicesTiersAndPortrait() {
        let video720 = VideoInfo(formats: [
            FormatInfo(formatId: "a", vcodec: "avc1", acodec: "none", width: 1280, height: 720),
        ])
        let labels720 = FormatLogic.qualityChoices(for: video720).map(\.label)
        XCTAssertEqual(labels720, [
            "最佳画质（720p，容器格式可能不同）",
            "720p MP4（兼容性最好）",
            "480p MP4（兼容性最好）",
            "仅音频（MP3）",
        ])

        let portrait = VideoInfo(formats: [
            FormatInfo(formatId: "p", vcodec: "avc1", acodec: "none", width: 1080, height: 1920),
        ])
        let portraitLabels = FormatLogic.qualityChoices(for: portrait).map(\.label)
        XCTAssertTrue(portraitLabels.contains("1080p MP4（兼容性最好）"))
        XCTAssertTrue(portraitLabels.first?.contains("1080p") == true)
    }

    func testQualityChoicesFallbacksAndMP3() {
        let small = VideoInfo(formats: [
            FormatInfo(formatId: "s", vcodec: "vp9", acodec: "none", width: 426, height: 240),
        ])
        let choices = FormatLogic.qualityChoices(for: small)
        XCTAssertEqual(choices.map(\.id), ["best", "mp4-default", "audio-mp3"])
        XCTAssertEqual(FormatLogic.defaultQualityID(for: choices), "mp4-default")
        XCTAssertTrue(choices[1].extraArgs.contains("--remux-video"))
        XCTAssertEqual(choices.last?.extraArgs, ["--extract-audio", "--audio-format", "mp3", "--audio-quality", "0"])

        let audioOnly = VideoInfo(formats: [
            FormatInfo(formatId: "m4a", ext: "m4a", vcodec: "none", acodec: "mp4a"),
        ])
        XCTAssertEqual(FormatLogic.qualityChoices(for: audioOnly).map(\.id), ["audio-mp3"])
    }

    func testFormatChoicesFilteringAndSelectors() {
        let info = VideoInfo(formats: [
            FormatInfo(formatId: "137", ext: "mp4", protocolName: "https", vcodec: "avc1.640028", acodec: "none", width: 1920, height: 1080, fps: 30, filesize: 10_485_760, formatNote: "1080p", dynamicRange: "HDR10"),
            FormatInfo(formatId: "140", ext: "m4a", protocolName: "https", vcodec: "none", acodec: "mp4a.40.2", filesizeApprox: 1_048_576, language: "en"),
            FormatInfo(formatId: "sb0", ext: "mhtml", protocolName: "mhtml", vcodec: "none", acodec: "none"),
            FormatInfo(formatId: "both-none", vcodec: "none", acodec: "none"),
            FormatInfo(formatId: "hls-unknown", ext: "mp4", vcodec: nil, acodec: nil),
            FormatInfo(formatId: nil, vcodec: "h264", acodec: "aac"),
        ])
        let choices = FormatLogic.formatChoices(for: info)
        let real = Array(choices.dropFirst(2))
        XCTAssertEqual(real.count, 3)
        XCTAssertEqual(real[0].typeLabel, "仅视频")
        XCTAssertEqual(real[0].selector, "137+bestaudio/137")
        XCTAssertEqual(real[0].sizeText, "10.0 MB")
        XCTAssertTrue(real[0].note.contains("HDR10"))
        XCTAssertTrue(real[0].note.contains("自动补最佳音频"))

        XCTAssertEqual(real[1].typeLabel, "仅音频")
        XCTAssertEqual(real[1].selector, "140")
        XCTAssertEqual(real[1].sizeText, "1.0 MB")

        XCTAssertEqual(real[2].typeLabel, "未知")
        XCTAssertEqual(real[2].videoCodec, "?")
        XCTAssertEqual(real[2].audioCodec, "?")
        XCTAssertEqual(real[2].sizeText, "?")
    }

    func testFormattingHelpersAndThumbnailPreference() {
        XCTAssertEqual(FormatLogic.byteSizeText(0), "?")
        XCTAssertEqual(FormatLogic.byteSizeText(512), "512 B")
        XCTAssertEqual(FormatLogic.formatDuration(3725), "1:02:05")
        XCTAssertEqual(FormatLogic.formatDuration(59.6), "1:00")

        let info = VideoInfo(thumbnail: "https://i.test/a.webp", thumbnails: [ThumbnailInfo(url: "https://i.test/b.jpg?x=1", width: 640, height: 360)])
        XCTAssertEqual(FormatLogic.thumbnailURL(for: info)?.absoluteString, "https://i.test/b.jpg?x=1")

        let webpOnly = VideoInfo(thumbnail: "https://i.test/only.webp")
        XCTAssertEqual(FormatLogic.thumbnailURL(for: webpOnly)?.absoluteString, "https://i.test/only.webp")
    }

    func testFriendlyError() {
        let raw = "WARNING: something\nERROR: [youtube] abc123: Video unavailable; please report this issue on https://github.com/yt-dlp/yt-dlp/issues"
        XCTAssertEqual(FormatLogic.friendlyError(from: raw), "Video unavailable")

        let login = "ERROR: [youtube] abc: Sign in to confirm you’re not a bot (caused by LoginRequired: x)"
        let friendly = FormatLogic.friendlyError(from: login)
        XCTAssertTrue(friendly.contains("需要登录"))

        XCTAssertEqual(FormatLogic.friendlyError(from: "normal output"), "")
    }

    func testProgressParser() {
        guard case .progress(let update) = ProgressParser.parse(line: "EVD|524288|1048576|NA|1048576.5|65|avc1") else {
            return XCTFail("Expected progress event")
        }
        XCTAssertEqual(update.percent, 50, accuracy: 0.001)
        XCTAssertEqual(update.detail, "512.0 KB / 1.0 MB  ·  1.0 MB/s  ·  剩余 1:05")
        XCTAssertEqual(update.status, "正在下载视频…")

        guard case .progress(let audio) = ProgressParser.parse(line: "EVD|10|NA|NA|NA|NA|none") else {
            return XCTFail("Expected audio progress event")
        }
        XCTAssertEqual(audio.percent, -1)
        XCTAssertEqual(audio.status, "正在下载音频…")

        XCTAssertEqual(ProgressParser.parse(line: "EVDPOST"), .postprocessing)
        XCTAssertEqual(ProgressParser.parse(line: "EVDFILE|/tmp/a b.mp4"), .fileCompleted("/tmp/a b.mp4"))
        XCTAssertNil(ProgressParser.parse(line: "[info] something"))
    }

    func testChecksumExtraction() {
        let hash1 = String(repeating: "a", count: 64)
        let hash2 = String(repeating: "B", count: 64)
        let sums = """
        \(hash1)  yt-dlp
        \(hash2)  *yt-dlp_macos
        """
        XCTAssertEqual(ChecksumVerifier.extractSHA256(from: sums, assetName: "yt-dlp_macos"), hash2.lowercased())
        XCTAssertEqual(ChecksumVerifier.extractSHA256(from: sums, assetName: "yt-dlp"), hash1)
        XCTAssertNil(ChecksumVerifier.extractSHA256(from: sums, assetName: "missing"))

        let zipLine = "\(hash1)  deno-aarch64-apple-darwin.zip"
        XCTAssertEqual(ChecksumVerifier.extractSHA256(from: zipLine, assetName: "deno-aarch64-apple-darwin.zip"), hash1)
        XCTAssertNil(ChecksumVerifier.extractSHA256(from: zipLine, assetName: "other.zip"))
        XCTAssertEqual(ChecksumVerifier.extractSHA256(from: hash1, assetName: "anything"), hash1)
    }

    func testVersionCompareAndProxy() {
        XCTAssertTrue(VersionCompare.isNewer("2.10.0", than: "2.9.10"))
        XCTAssertFalse(VersionCompare.isNewer("v2.9.10", than: "2.9.10"))
        XCTAssertTrue(VersionCompare.isNewer("2026.12.13", than: "2026.12.12"))
        XCTAssertTrue(VersionCompare.isNewer("8.1.2", than: "8.0.1"))

        XCTAssertEqual(ProxySupport.normalized("127.0.0.1:7897"), "http://127.0.0.1:7897")
        XCTAssertEqual(ProxySupport.normalized("http://127.0.0.1:7897"), "http://127.0.0.1:7897")
        XCTAssertEqual(ProxySupport.normalized(""), "")
        XCTAssertTrue(ProxySupport.isValid("127.0.0.1:7897"))
        XCTAssertTrue(ProxySupport.isValid("socks5://127.0.0.1:1080"))
        XCTAssertFalse(ProxySupport.isValid("http://"))
        XCTAssertEqual(ProxySupport.ytDlpProxyArguments("127.0.0.1:7897"), ["--proxy", "http://127.0.0.1:7897"])
    }

    func testDownloadArgumentBuilder() {
        let cfg = ToolConfiguration(
            ytDlpPath: "/tmp/tools/yt-dlp",
            ffmpegPath: "/tmp/tools/ffmpeg",
            denoPath: "/tmp/tools/deno",
            downloadDirectory: "/tmp/my videos",
            proxy: .manual("http://127.0.0.1:7897")
        )
        let args = DownloadService.makeDownloadArguments(configuration: cfg, url: "https://example.com/v?a=1&b=2", selector: "137+bestaudio/137", extraArgs: ["--merge-output-format", "mp4"], allParts: false)
        XCTAssertFalse(args.contains("--windows-filenames"))
        XCTAssertTrue(args.contains("--ignore-config"))
        XCTAssertTrue(args.contains("--proxy"))
        XCTAssertEqual(args.last, "https://example.com/v?a=1&b=2")
        XCTAssertEqual(args[args.count - 2], "--")
        XCTAssertTrue(args.contains("--playlist-items"))
        XCTAssertTrue(args.contains("mp4"))
        XCTAssertTrue(args.contains("/tmp/my videos"))

        let allPartsArgs = DownloadService.makeDownloadArguments(configuration: cfg, url: "https://example.com/v", selector: "best", extraArgs: [], allParts: true)
        XCTAssertFalse(allPartsArgs.contains("--playlist-items"))
    }
}
