import CryptoKit
import Foundation

public enum ChecksumVerifier {
    public static func sha256Hex(ofFile fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func extractSHA256(from checksumText: String, assetName: String) -> String? {
        let lines = checksumText.components(separatedBy: .newlines)
        for line in lines {
            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard let hex = tokens.first(where: { isSHA256Hex($0) }) else { continue }
            if tokens.count == 1 { return hex.lowercased() }
            let names = tokens.dropFirst().map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "*")) }
            let namesJoined = tokens.joined(separator: " ")
            if names.contains(where: { $0 == assetName || $0.hasSuffix("/" + assetName) }) ||
                namesJoined.contains(" " + assetName) {
                return hex.lowercased()
            }
        }
        return nil
    }

    private static func isSHA256Hex(_ token: String) -> Bool {
        guard token.count == 64 else { return false }
        return token.unicodeScalars.allSatisfy {
            ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") || ($0 >= "A" && $0 <= "F")
        }
    }
}

public enum VersionCompare {
    public static func components(_ text: String) -> [Int] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmed.hasPrefix("v") || trimmed.hasPrefix("V") || trimmed.hasPrefix("n") ? String(trimmed.dropFirst()) : trimmed
        let leading = body.prefix { $0.isNumber || $0 == "." }
        let parts = leading.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        return parts
    }

    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = components(lhs)
        let b = components(rhs)
        guard !a.isEmpty, !b.isEmpty else { return .orderedSame }
        let count = max(a.count, b.count)
        for index in 0..<count {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x < y { return .orderedAscending }
            if x > y { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func isNewer(_ remote: String, than local: String) -> Bool {
        guard !local.isEmpty else { return true }
        return compare(remote, local) == .orderedDescending
    }
}

struct GitHubReleaseAsset: Decodable {
    let name: String
    let browserDownloadURL: String
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case digest
    }
}

struct GitHubRelease: Decodable {
    let tagName: String
    let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }
}

public struct NetworkClient: Sendable {
    public let proxy: ProxyConfig

    public init(proxy: ProxyConfig = ProxyConfig()) {
        self.proxy = proxy
    }

    public func fetchData(from url: URL, headers: [String: String] = [:], timeout: TimeInterval = 60) async throws -> Data {
        if let message = proxy.validationError { throw ToolError.invalidProxy(message) }
        let config = proxy.urlSessionConfiguration()
        config.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("EasyVideoDownloader-Mac", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        do {
            let (data, response) = try await session.data(for: request)
            try Self.validate(response)
            return data
        } catch let error as ToolError {
            throw error
        } catch {
            throw ToolError.downloadFailed("\(url.host ?? "")：\(error.localizedDescription)")
        }
    }

    public func fetchString(from url: URL, timeout: TimeInterval = 30) async throws -> String {
        let data = try await fetchData(from: url, timeout: timeout)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ToolError.invalidHTTPResponse("响应不是 UTF-8 文本：\(url.absoluteString)")
        }
        return text
    }

    public func downloadFile(from url: URL, to destination: URL, label: String) async throws {
        if let message = proxy.validationError { throw ToolError.invalidProxy(message) }
        let config = proxy.urlSessionConfiguration()
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let (tempURL, response) = try await session.download(from: url)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try Self.validate(response, label: label)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            do {
                try FileManager.default.moveItem(at: tempURL, to: destination)
            } catch {
                try FileManager.default.copyItem(at: tempURL, to: destination)
            }
        } catch let error as ToolError {
            throw error
        } catch {
            throw ToolError.downloadFailed("\(label)：\(error.localizedDescription)")
        }
    }

    public func finalURLAfterRedirects(from url: URL, method: String = "HEAD", timeout: TimeInterval = 30) async -> URL? {
        let config = proxy.urlSessionConfiguration()
        config.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("EasyVideoDownloader-Mac", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return response.url
    }

    func downloadJSONRelease(from urlString: String) async throws -> GitHubRelease {
        guard let url = URL(string: urlString) else {
            throw ToolError.downloadFailed("无效的 Release 地址")
        }
        let data = try await fetchData(from: url, headers: ["Accept": "application/vnd.github+json"])
        do {
            return try JSONDecoder().decode(GitHubRelease.self, from: data)
        } catch {
            throw ToolError.invalidHTTPResponse("无法解析 Release 信息：\(error.localizedDescription)")
        }
    }

    private static func validate(_ response: URLResponse, label: String = "") throws {
        guard let http = response as? HTTPURLResponse else {
            throw ToolError.invalidHTTPResponse(label.isEmpty ? "非 HTTP 响应" : label)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ToolError.invalidHTTPResponse("\(label.isEmpty ? "下载" : label)返回 HTTP \(http.statusCode)")
        }
    }
}

public enum ArchiveExtractor {
    public static func extractZip(at zipURL: URL, to directory: URL, proxy: ProxyConfig = .system) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            try fm.removeItem(at: directory)
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let result = try await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/ditto"),
            arguments: ["-x", "-k", zipURL.path, directory.path],
            environment: proxy.childEnvironment(),
            timeout: 180
        )
        guard result.exitCode == 0 else {
            throw ToolError.invalidArchive(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    public static func gunzip(archive: URL, to destination: URL) async throws {
        let result = try await ProcessRunner.runToFile(
            executableURL: URL(fileURLWithPath: "/usr/bin/gzip"),
            arguments: ["-dc", archive.path],
            outputFileURL: destination,
            timeout: 180
        )
        guard result.exitCode == 0 else {
            try? FileManager.default.removeItem(at: destination)
            throw ToolError.invalidArchive("gzip 解压失败：\(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }
}

public enum MachOCompatibility {
    public static func minimumMacOSVersion(otoolOutput: String) -> String? {
        let lines = otoolOutput.components(separatedBy: .newlines)
        for (index, line) in lines.enumerated() {
            if line.contains("LC_BUILD_VERSION") {
                for following in lines.dropFirst(index + 1).prefix(8) {
                    let trimmed = following.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("minos ") {
                        return String(trimmed.dropFirst("minos ".count)).components(separatedBy: " ").first
                    }
                }
            }
            if line.contains("LC_VERSION_MIN_MACOSX") {
                for following in lines.dropFirst(index + 1).prefix(6) {
                    let trimmed = following.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("version ") {
                        return String(trimmed.dropFirst("version ".count)).components(separatedBy: " ").first
                    }
                }
            }
        }
        return nil
    }

    public static func minimumMacOSVersion(ofBinaryAt binaryURL: URL) async -> String? {
        guard let result = try? await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/otool"),
            arguments: ["-l", binaryURL.path],
            timeout: 20
        ), result.exitCode == 0 else {
            return nil
        }
        return minimumMacOSVersion(otoolOutput: result.stdout)
    }
}
