import Foundation

public struct QualityChoice: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let selector: String
    public let extraArgs: [String]

    public init(id: String, label: String, selector: String, extraArgs: [String]) {
        self.id = id
        self.label = label
        self.selector = selector
        self.extraArgs = extraArgs
    }
}

public struct FormatChoice: Identifiable, Hashable, Sendable {
    public let id: String
    public let number: Int
    public let formatId: String
    public let typeLabel: String
    public let resolution: String
    public let fpsText: String
    public let container: String
    public let videoCodec: String
    public let audioCodec: String
    public let sizeText: String
    public let note: String
    public let selector: String

    public init(id: String, number: Int, formatId: String, typeLabel: String, resolution: String, fpsText: String, container: String, videoCodec: String, audioCodec: String, sizeText: String, note: String, selector: String) {
        self.id = id
        self.number = number
        self.formatId = formatId
        self.typeLabel = typeLabel
        self.resolution = resolution
        self.fpsText = fpsText
        self.container = container
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
        self.sizeText = sizeText
        self.note = note
        self.selector = selector
    }
}

private enum CodecState {
    case known
    case none
    case unknown
}

public enum FormatLogic {
    public static func isValidHTTPURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            return false
        }
        return true
    }

    public static func qualityChoices(for info: VideoInfo) -> [QualityChoice] {
        var tallest = 0
        var hasVideo = false
        let formats = info.formats ?? []
        for format in formats where format.ext != "mhtml" {
            if codecState(format.vcodec) == .none { continue }
            hasVideo = true
            var sides: [Int] = []
            if let width = format.width, width > 0 { sides.append(width) }
            if let height = format.height, height > 0 { sides.append(height) }
            if let side = sides.min(), side > tallest { tallest = side }
        }
        if formats.isEmpty { hasVideo = true }

        var choices: [QualityChoice] = []
        if hasVideo {
            let bestLabel = tallest > 0
                ? "最佳画质（\(tallest)p，容器格式可能不同）"
                : "最佳画质（容器格式可能不同）"
            choices.append(QualityChoice(
                id: "best",
                label: bestLabel,
                selector: "bestvideo+bestaudio/best",
                extraArgs: []
            ))

            let tiers = [1080, 720, 480].filter { $0 <= tallest }
            for tier in tiers {
                choices.append(QualityChoice(
                    id: "mp4-\(tier)",
                    label: "\(tier)p MP4（兼容性最好）",
                    selector: "bestvideo*+bestaudio/best",
                    extraArgs: [
                        "--format-sort", "res:\(tier),vcodec:h264,fps,acodec:aac",
                        "--merge-output-format", "mp4",
                        "--remux-video", "mp4",
                    ]
                ))
            }
            if tiers.isEmpty {
                choices.append(QualityChoice(
                    id: "mp4-default",
                    label: "MP4（兼容性最好）",
                    selector: "bestvideo*+bestaudio/best",
                    extraArgs: [
                        "--format-sort", "res,vcodec:h264,fps,acodec:aac",
                        "--merge-output-format", "mp4",
                        "--remux-video", "mp4",
                    ]
                ))
            }
        }
        choices.append(QualityChoice(
            id: "audio-mp3",
            label: "仅音频（MP3）",
            selector: "bestaudio/best",
            extraArgs: ["--extract-audio", "--audio-format", "mp3", "--audio-quality", "0"]
        ))
        return choices
    }

    public static func defaultQualityID(for choices: [QualityChoice]) -> String {
        if let mp4 = choices.first(where: { $0.label.contains("MP4") }) {
            return mp4.id
        }
        return choices.first?.id ?? ""
    }

    public static func formatChoices(for info: VideoInfo) -> [FormatChoice] {
        var choices: [FormatChoice] = [
            FormatChoice(
                id: "auto", number: 1, formatId: "auto", typeLabel: "推荐",
                resolution: "最佳", fpsText: "-", container: "auto",
                videoCodec: "best", audioCodec: "best", sizeText: "?",
                note: "最佳视频 + 最佳音频，自动合并", selector: "bestvideo+bestaudio/best"
            ),
            FormatChoice(
                id: "best", number: 2, formatId: "best", typeLabel: "单文件",
                resolution: "最佳", fpsText: "-", container: "auto",
                videoCodec: "best", audioCodec: "best", sizeText: "?",
                note: "直接选择自带音轨的最佳格式", selector: "best"
            ),
        ]

        var nextNumber = 3
        for (index, format) in (info.formats ?? []).enumerated() {
            guard let formatId = format.formatId, !formatId.isEmpty else { continue }
            if format.protocolName == "mhtml" || format.ext == "mhtml" { continue }

            let videoState = codecState(format.vcodec)
            let audioState = codecState(format.acodec)
            if videoState == .none && audioState == .none { continue }
            let hasVideo = videoState != .none
            let hasAudio = audioState != .none
            let codecsUnknown = videoState == .unknown || audioState == .unknown

            let typeLabel: String
            if hasVideo && !hasAudio {
                typeLabel = "仅视频"
            } else if hasAudio && !hasVideo {
                typeLabel = "仅音频"
            } else if codecsUnknown {
                typeLabel = "未知"
            } else {
                typeLabel = "视频+音频"
            }

            var resolution = "-"
            if hasVideo {
                if let width = format.width, let height = format.height, width > 0, height > 0 {
                    resolution = "\(width)x\(height)"
                } else if let reported = format.resolution, !reported.isEmpty {
                    resolution = reported
                } else if let height = format.height, height > 0 {
                    resolution = "\(height)p"
                }
            }

            let sizeValue = (format.filesize ?? 0) > 0 ? format.filesize : format.filesizeApprox
            var noteParts: [String] = []
            if let note = format.formatNote, !note.isEmpty { noteParts.append(note) }
            if let range = format.dynamicRange, !range.isEmpty, range != "SDR" { noteParts.append(range) }
            if let lang = format.language, !lang.isEmpty { noteParts.append(lang) }
            if hasVideo && !hasAudio { noteParts.append("自动补最佳音频") }
            if typeLabel == "未知" { noteParts.append("网站未标明编码") }

            let selector = (hasVideo && !hasAudio)
                ? "\(formatId)+bestaudio/\(formatId)"
                : formatId

            choices.append(FormatChoice(
                id: "fmt-\(index)-\(formatId)",
                number: nextNumber,
                formatId: formatId,
                typeLabel: typeLabel,
                resolution: resolution,
                fpsText: format.fps.map { formatFPS($0) } ?? "-",
                container: format.ext ?? "-",
                videoCodec: formatCodec(videoState, format.vcodec),
                audioCodec: formatCodec(audioState, format.acodec),
                sizeText: byteSizeText(sizeValue),
                note: noteParts.joined(separator: ", "),
                selector: selector
            ))
            nextNumber += 1
        }
        return choices
    }

    public static func byteSizeText(_ bytes: Int64?) -> String {
        guard let bytes, bytes > 0 else { return "?" }
        let size = Double(bytes)
        if size >= 1_073_741_824 { return String(format: "%.1f GB", locale: Locale(identifier: "en_US_POSIX"), size / 1_073_741_824) }
        if size >= 1_048_576 { return String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), size / 1_048_576) }
        if size >= 1_024 { return String(format: "%.1f KB", locale: Locale(identifier: "en_US_POSIX"), size / 1_024) }
        return "\(bytes) B"
    }

    public static func formatDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours >= 1 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        return String(format: "%d:%02d", minutes, secs)
    }

    public static func thumbnailCandidateURLs(for info: VideoInfo) -> [URL] {
        let listed = (info.thumbnails ?? []).compactMap { $0.url }.filter { !$0.isEmpty }
        let candidates = ([info.thumbnail].compactMap { $0 } + listed).filter { !$0.isEmpty }
        let regex = try? NSRegularExpression(pattern: #"^https?://[^?#]+\.(jpe?g|png)([?#]|$)"#, options: [.caseInsensitive])
        let isStandardImage = { (candidate: String) -> Bool in
            guard let regex else { return false }
            return regex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) != nil
        }
        let preferredReversed = candidates.reversed().filter(isStandardImage)
        let othersReversed = candidates.reversed().filter { !isStandardImage($0) }
        var urls: [URL] = []
        var seen: Set<String> = []
        for string in preferredReversed + othersReversed where !seen.contains(string) {
            if let url = URL(string: string) {
                seen.insert(string)
                urls.append(url)
            }
        }
        return urls
    }

    public static func thumbnailURL(for info: VideoInfo) -> URL? {
        thumbnailCandidateURLs(for: info).first
    }

    public static func friendlyError(from text: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("ERROR:") }
        guard let last = lines.last else { return "" }
        var message = last.replacingOccurrences(of: #"^\s*ERROR:\s*"#, with: "", options: .regularExpression)
        message = message.replacingOccurrences(of: #"^\[[^\]]+\]\s*([^\s:]+:\s*)?"#, with: "", options: .regularExpression)
        message = message.replacingOccurrences(of: #";?\s*please report this issue on.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        message = message.replacingOccurrences(of: #"\s*\(caused by .*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.range(of: #"sign in|log ?in|cookies|age-restricted|private video"#, options: [.regularExpression, .caseInsensitive]) != nil {
            message += "\n（需要登录、年龄验证或会员权限的视频暂不支持）"
        }
        return message
    }

    private static func codecState(_ codec: String?) -> CodecState {
        guard let codec, !codec.isEmpty else { return .unknown }
        return codec == "none" ? .none : .known
    }

    private static func formatCodec(_ state: CodecState, _ codec: String?) -> String {
        switch state {
        case .known: return codec ?? "?"
        case .unknown: return "?"
        case .none: return "-"
        }
    }

    private static func formatFPS(_ fps: Double) -> String {
        if fps.rounded() == fps { return String(Int(fps)) }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), fps)
    }
}
