import Foundation
import XCTest
@testable import EasyVideoDownloaderKit

final class PortabilityTests: XCTestCase {
    func testProxyConfigModeBehaviors() {
        let system = ProxyConfig(mode: .system, systemRoute: SystemProxyRoute(
            ytDlpProxy: "http://127.0.0.1:8888",
            httpProxy: "http://127.0.0.1:8888",
            httpsProxy: "http://127.0.0.1:8888",
            allProxy: "",
            noProxy: "localhost,*.local"
        ))
        XCTAssertEqual(system.ytDlpProxyArguments(), ["--proxy", "http://127.0.0.1:8888"])
        let systemEnv = system.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://old:1", "NO_PROXY": "internal.local", "ALL_PROXY": "socks5://old:1"])
        XCTAssertEqual(systemEnv["https_proxy"], "http://127.0.0.1:8888")
        XCTAssertEqual(systemEnv["HTTPS_PROXY"], "http://127.0.0.1:8888")
        XCTAssertEqual(systemEnv["http_proxy"], "http://127.0.0.1:8888")
        XCTAssertNil(systemEnv["ALL_PROXY"])
        XCTAssertEqual(systemEnv["NO_PROXY"], "localhost,*.local")
        XCTAssertTrue(systemEnv["PATH"]?.contains("/opt/homebrew/bin") == true)

        let systemDirect = ProxyConfig(mode: .system, systemRoute: SystemProxyRoute())
        XCTAssertEqual(systemDirect.ytDlpProxyArguments(), ["--proxy", ""])
        let systemDirectEnv = systemDirect.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://old:1"])
        XCTAssertNil(systemDirectEnv["https_proxy"])
        XCTAssertNil(systemDirectEnv["NO_PROXY"])

        let manual = ProxyConfig.manual("127.0.0.1:8080")
        XCTAssertEqual(manual.ytDlpProxyArguments(), ["--proxy", "http://127.0.0.1:8080"])
        let manualSessionDict = manual.urlSessionConfiguration().connectionProxyDictionary ?? [:]
        XCTAssertEqual(manualSessionDict["HTTPProxy"] as? String, "127.0.0.1")
        XCTAssertEqual((manualSessionDict["HTTPPort"] as? NSNumber)?.intValue, 8080)
        XCTAssertEqual(manualSessionDict["HTTPSProxy"] as? String, "127.0.0.1")
        let manualEnv = manual.childEnvironment(base: ["PATH": "/usr/bin"])
        XCTAssertEqual(manualEnv["https_proxy"], "http://127.0.0.1:8080")
        XCTAssertEqual(manualEnv["HTTPS_PROXY"], "http://127.0.0.1:8080")

        let direct = ProxyConfig.direct
        XCTAssertEqual(direct.ytDlpProxyArguments(), ["--proxy", ""])
        let directSessionDict = direct.urlSessionConfiguration().connectionProxyDictionary
        XCTAssertNotNil(directSessionDict)
        XCTAssertEqual(directSessionDict?.count, 0)
        let directEnv = direct.childEnvironment(base: ["PATH": "/usr/bin", "https_proxy": "http://old:1"])
        XCTAssertNil(directEnv["https_proxy"])
        XCTAssertEqual(directEnv["NO_PROXY"], "*")
        XCTAssertEqual(directEnv["no_proxy"], "*")
    }

    func testAppSettingsLegacyMigrationAndRoundTrip() throws {
        let legacyWithProxy = """
        {"ytDlpPath":"/tmp/yt","ffmpegPath":"/tmp/ff","ffprobePath":"","denoPath":"/tmp/deno","downloadDirectory":"/tmp/dl","proxyURLString":"127.0.0.1:7897"}
        """.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(AppSettings.self, from: legacyWithProxy)
        XCTAssertEqual(migrated.proxyMode, .manual)
        XCTAssertEqual(migrated.proxyConfig.normalizedManualURL, "http://127.0.0.1:7897")
        XCTAssertEqual(migrated.ytDlpPath, "/tmp/yt")

        let legacyNoProxy = """
        {"downloadDirectory":"/tmp/dl"}
        """.data(using: .utf8)!
        let migratedNoProxy = try JSONDecoder().decode(AppSettings.self, from: legacyNoProxy)
        XCTAssertEqual(migratedNoProxy.proxyMode, .system)
        XCTAssertEqual(migratedNoProxy.proxyURLString, "")
        XCTAssertEqual(migratedNoProxy.ffmpegPath, "")

        var settings = AppSettings(proxyMode: .direct, proxyURLString: "http://127.0.0.1:8080")
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        XCTAssertEqual(decoded, settings)
        settings.proxyMode = .manual
        XCTAssertEqual(settings.proxyConfig.mode, .manual)
    }

    func testRunToFileAndGunzipRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EVD gzip \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let original = root.appendingPathComponent("payload.txt")
        let expected = String(repeating: "Easy Video Downloader macOS 13 gzip 测试\n", count: 500)
        try expected.write(to: original, atomically: true, encoding: .utf8)

        let gzURL = root.appendingPathComponent("payload.txt.gz")
        let compressResult = try await ProcessRunner.runToFile(
            executableURL: URL(fileURLWithPath: "/usr/bin/gzip"),
            arguments: ["-c", original.path],
            outputFileURL: gzURL,
            timeout: 20
        )
        XCTAssertEqual(compressResult.exitCode, 0)
        let compressedSize = (try FileManager.default.attributesOfItem(atPath: gzURL.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(compressedSize, 0)
        XCTAssertLessThan(compressedSize, expected.utf8.count)

        let restored = root.appendingPathComponent("restored.txt")
        try await ArchiveExtractor.gunzip(archive: gzURL, to: restored)
        XCTAssertEqual(try String(contentsOf: restored, encoding: .utf8), expected)

        let corrupt = root.appendingPathComponent("corrupt.gz")
        try Data("not gzip".utf8).write(to: corrupt)
        do {
            try await ArchiveExtractor.gunzip(archive: corrupt, to: root.appendingPathComponent("bad.txt"))
            XCTFail("Expected corrupt gzip to fail")
        } catch is ToolError {
            // Expected invalidArchive.
        }
    }

    func testMachOMinimumVersionParsing() {
        let modern = """
              cmd LC_BUILD_VERSION
          cmdsize 32
         platform 1
            minos 12.0
              sdk 12.1
        """
        XCTAssertEqual(MachOCompatibility.minimumMacOSVersion(otoolOutput: modern), "12.0")

        let legacy = """
              cmd LC_VERSION_MIN_MACOSX
          cmdsize 16
          version 10.13
              sdk 10.14
        """
        XCTAssertEqual(MachOCompatibility.minimumMacOSVersion(otoolOutput: legacy), "10.13")
        XCTAssertNil(MachOCompatibility.minimumMacOSVersion(otoolOutput: "not mach-o output"))
    }

    @MainActor
    func testViewModelProxyModeValidationAndPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("EVD proxy vm \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(rootDirectory: root)
        let vm = AppViewModel(paths: paths)

        XCTAssertFalse(vm.updateProxy(mode: .manual, manualURL: ""))
        XCTAssertFalse(vm.updateProxy(mode: .manual, manualURL: "ftp://bad host"))
        XCTAssertFalse(vm.updateProxy(mode: .manual, manualURL: "http://127.0.0.1:0"))
        XCTAssertFalse(vm.updateProxy(mode: .manual, manualURL: "http://127.0.0.1:99999"))
        XCTAssertTrue(vm.updateProxy(mode: .manual, manualURL: "127.0.0.1:8080"))
        XCTAssertEqual(vm.settings.proxyMode, .manual)
        XCTAssertEqual(vm.settings.proxyURLString, "http://127.0.0.1:8080")

        XCTAssertTrue(vm.updateProxy(mode: .system, manualURL: ""))
        XCTAssertEqual(vm.settings.proxyMode, .system)
        XCTAssertEqual(vm.settings.proxyURLString, "http://127.0.0.1:8080")

        XCTAssertTrue(vm.updateProxy(mode: .direct, manualURL: ""))
        XCTAssertEqual(vm.settings.proxyMode, .direct)
        XCTAssertEqual(SettingsStore(paths: paths).loadSettings().proxyMode, .direct)
        XCTAssertEqual(SettingsStore(paths: paths).loadSettings().proxyConfig.mode, .direct)
    }
}
