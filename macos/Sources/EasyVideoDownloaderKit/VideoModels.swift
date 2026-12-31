import Foundation

public struct ThumbnailInfo: Codable, Sendable, Equatable {
    public let url: String?
    public let width: Int?
    public let height: Int?

    private enum CodingKeys: String, CodingKey { case url, width, height }

    public init(url: String?, width: Int? = nil, height: Int? = nil) {
        self.url = url
        self.width = width
        self.height = height
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = container.decodeFlexibleString(forKey: .url)
        width = container.decodeFlexibleInt(forKey: .width)
        height = container.decodeFlexibleInt(forKey: .height)
    }
}

public struct FormatInfo: Codable, Sendable, Equatable {
    public let formatId: String?
    public let ext: String?
    public let protocolName: String?
    public let vcodec: String?
    public let acodec: String?
    public let width: Int?
    public let height: Int?
    public let resolution: String?
    public let fps: Double?
    public let filesize: Int64?
    public let filesizeApprox: Int64?
    public let formatNote: String?
    public let dynamicRange: String?
    public let language: String?

    private enum CodingKeys: String, CodingKey {
        case formatId = "format_id"
        case ext
        case protocolName = "protocol"
        case vcodec, acodec, width, height, resolution, fps
        case filesize
        case filesizeApprox = "filesize_approx"
        case formatNote = "format_note"
        case dynamicRange = "dynamic_range"
        case language
    }

    public init(
        formatId: String?, ext: String? = nil, protocolName: String? = nil,
        vcodec: String? = nil, acodec: String? = nil, width: Int? = nil, height: Int? = nil,
        resolution: String? = nil, fps: Double? = nil, filesize: Int64? = nil, filesizeApprox: Int64? = nil,
        formatNote: String? = nil, dynamicRange: String? = nil, language: String? = nil
    ) {
        self.formatId = formatId
        self.ext = ext
        self.protocolName = protocolName
        self.vcodec = vcodec
        self.acodec = acodec
        self.width = width
        self.height = height
        self.resolution = resolution
        self.fps = fps
        self.filesize = filesize
        self.filesizeApprox = filesizeApprox
        self.formatNote = formatNote
        self.dynamicRange = dynamicRange
        self.language = language
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatId = container.decodeFlexibleString(forKey: .formatId)
        ext = container.decodeFlexibleString(forKey: .ext)
        protocolName = container.decodeFlexibleString(forKey: .protocolName)
        vcodec = container.decodeFlexibleString(forKey: .vcodec)
        acodec = container.decodeFlexibleString(forKey: .acodec)
        width = container.decodeFlexibleInt(forKey: .width)
        height = container.decodeFlexibleInt(forKey: .height)
        resolution = container.decodeFlexibleString(forKey: .resolution)
        fps = container.decodeFlexibleDouble(forKey: .fps)
        filesize = container.decodeFlexibleInt64(forKey: .filesize)
        filesizeApprox = container.decodeFlexibleInt64(forKey: .filesizeApprox)
        formatNote = container.decodeFlexibleString(forKey: .formatNote)
        dynamicRange = container.decodeFlexibleString(forKey: .dynamicRange)
        language = container.decodeFlexibleString(forKey: .language)
    }
}

public struct VideoInfo: Codable, Sendable, Equatable {
    public var type: String?
    public var id: String?
    public var url: String?
    public var webpageURL: String?
    public var title: String?
    public var uploader: String?
    public var duration: Double?
    public var isLive: Bool?
    public var thumbnail: String?
    public var thumbnails: [ThumbnailInfo]?
    public var formats: [FormatInfo]?
    public var entries: [VideoInfo]?

    private enum CodingKeys: String, CodingKey {
        case type = "_type"
        case id, url
        case webpageURL = "webpage_url"
        case title, uploader, duration, thumbnail, thumbnails, formats, entries
        case isLive = "is_live"
    }

    public init(
        type: String? = nil, id: String? = nil, url: String? = nil, webpageURL: String? = nil,
        title: String? = nil, uploader: String? = nil, duration: Double? = nil, isLive: Bool? = nil,
        thumbnail: String? = nil, thumbnails: [ThumbnailInfo]? = nil,
        formats: [FormatInfo]? = nil, entries: [VideoInfo]? = nil
    ) {
        self.type = type
        self.id = id
        self.url = url
        self.webpageURL = webpageURL
        self.title = title
        self.uploader = uploader
        self.duration = duration
        self.isLive = isLive
        self.thumbnail = thumbnail
        self.thumbnails = thumbnails
        self.formats = formats
        self.entries = entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = container.decodeFlexibleString(forKey: .type)
        id = container.decodeFlexibleString(forKey: .id)
        url = container.decodeFlexibleString(forKey: .url)
        webpageURL = container.decodeFlexibleString(forKey: .webpageURL)
        title = container.decodeFlexibleString(forKey: .title)
        uploader = container.decodeFlexibleString(forKey: .uploader)
        duration = container.decodeFlexibleDouble(forKey: .duration)
        isLive = try? container.decodeIfPresent(Bool.self, forKey: .isLive)
        thumbnail = container.decodeFlexibleString(forKey: .thumbnail)
        thumbnails = try? container.decodeIfPresent([ThumbnailInfo].self, forKey: .thumbnails)
        formats = try? container.decodeIfPresent([FormatInfo].self, forKey: .formats)
        entries = try? container.decodeIfPresent([VideoInfo].self, forKey: .entries)
    }
}

extension KeyedDecodingContainer {
    func decodeFlexibleString(forKey key: Key) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return String(value) }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return String(value) }
        return nil
    }

    func decodeFlexibleDouble(forKey key: Key) -> Double? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return Double(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) { return Double(value) }
        return nil
    }

    func decodeFlexibleInt(forKey key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) { return Int(value) }
        return nil
    }

    func decodeFlexibleInt64(forKey key: Key) -> Int64? {
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return Int64(value) }
        if let value = try? decodeIfPresent(String.self, forKey: key) { return Int64(Double(value) ?? 0) }
        return nil
    }
}
