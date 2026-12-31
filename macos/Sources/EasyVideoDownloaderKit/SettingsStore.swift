import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var ytDlpPath: String
    public var ffmpegPath: String
    public var ffprobePath: String
    public var denoPath: String
    public var downloadDirectory: String
    public var proxyMode: ProxyMode
    public var proxyURLString: String

    public init(
        ytDlpPath: String = "",
        ffmpegPath: String = "",
        ffprobePath: String = "",
        denoPath: String = "",
        downloadDirectory: String = "",
        proxyMode: ProxyMode = .system,
        proxyURLString: String = ""
    ) {
        self.ytDlpPath = ytDlpPath
        self.ffmpegPath = ffmpegPath
        self.ffprobePath = ffprobePath
        self.denoPath = denoPath
        self.downloadDirectory = downloadDirectory
        self.proxyMode = proxyMode
        self.proxyURLString = proxyURLString
    }

    public var proxyConfig: ProxyConfig {
        ProxyConfig(mode: proxyMode, manualURL: proxyURLString)
    }

    private enum CodingKeys: String, CodingKey {
        case ytDlpPath, ffmpegPath, ffprobePath, denoPath, downloadDirectory, proxyMode, proxyURLString
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ytDlpPath = (try? container.decodeIfPresent(String.self, forKey: .ytDlpPath)) ?? ""
        ffmpegPath = (try? container.decodeIfPresent(String.self, forKey: .ffmpegPath)) ?? ""
        ffprobePath = (try? container.decodeIfPresent(String.self, forKey: .ffprobePath)) ?? ""
        denoPath = (try? container.decodeIfPresent(String.self, forKey: .denoPath)) ?? ""
        downloadDirectory = (try? container.decodeIfPresent(String.self, forKey: .downloadDirectory)) ?? ""
        proxyURLString = (try? container.decodeIfPresent(String.self, forKey: .proxyURLString)) ?? ""
        if let decodedMode = try? container.decodeIfPresent(ProxyMode.self, forKey: .proxyMode) {
            proxyMode = decodedMode
        } else {
            proxyMode = proxyURLString.isEmpty ? .system : .manual
        }
    }
}

public struct GUIPreferences: Codable, Equatable, Sendable {
    public var autoUpdateTools: Bool
    public var lastUpdateCheck: Date?

    public init(autoUpdateTools: Bool = true, lastUpdateCheck: Date? = nil) {
        self.autoUpdateTools = autoUpdateTools
        self.lastUpdateCheck = lastUpdateCheck
    }

    public func isUpdateDue(now: Date = Date()) -> Bool {
        guard autoUpdateTools else { return false }
        guard let last = lastUpdateCheck else { return true }
        if last > now { return true }
        return now.timeIntervalSince(last) >= 24 * 60 * 60
    }
}

public struct SettingsStore: Sendable {
    public let paths: AppPaths

    public init(paths: AppPaths = AppPaths(rootDirectory: AppPaths.defaultRootDirectory())) {
        self.paths = paths
    }

    public func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: paths.settingsFileURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings(downloadDirectory: paths.defaultDownloadDirectory.path)
        }
        var settings = decoded
        if settings.downloadDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.downloadDirectory = paths.defaultDownloadDirectory.path
        }
        return settings
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try writeJSON(settings, to: paths.settingsFileURL)
    }

    public func loadPreferences() -> GUIPreferences {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: paths.preferencesFileURL),
              let decoded = try? decoder.decode(GUIPreferences.self, from: data) else {
            return GUIPreferences()
        }
        return decoded
    }

    public func savePreferences(_ preferences: GUIPreferences) throws {
        try writeJSON(preferences, to: paths.preferencesFileURL)
    }

    public func loadManagedMetadata() -> ManagedToolMetadata {
        guard let data = try? Data(contentsOf: paths.managedMetadataURL),
              let decoded = try? JSONDecoder().decode(ManagedToolMetadata.self, from: data) else {
            return ManagedToolMetadata()
        }
        return decoded
    }

    public func saveManagedMetadata(_ metadata: ManagedToolMetadata) throws {
        try writeJSON(metadata, to: paths.managedMetadataURL)
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
    }
}
