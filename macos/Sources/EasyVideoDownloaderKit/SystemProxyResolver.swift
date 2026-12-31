import Foundation

public struct SystemProxyRoute: Equatable, Sendable {
    public var ytDlpProxy: String
    public var httpProxy: String
    public var httpsProxy: String
    public var allProxy: String
    public var noProxy: String

    public init(ytDlpProxy: String = "", httpProxy: String = "", httpsProxy: String = "", allProxy: String = "", noProxy: String = "") {
        self.ytDlpProxy = ytDlpProxy
        self.httpProxy = httpProxy
        self.httpsProxy = httpsProxy
        self.allProxy = allProxy
        self.noProxy = noProxy
    }
}

private final class PACScriptCache: @unchecked Sendable {
    static let shared = PACScriptCache()

    private let lock = NSLock()
    private var entries: [String: (script: String, fetchedAt: Date)] = [:]
    private let ttl: TimeInterval = 300

    func cachedScript(for urlString: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[urlString], Date().timeIntervalSince(entry.fetchedAt) < ttl else { return nil }
        return entry.script
    }

    func store(script: String, for urlString: String) {
        lock.lock()
        entries[urlString] = (script, Date())
        lock.unlock()
    }
}

private final class PACRouteCache: @unchecked Sendable {
    static let shared = PACRouteCache()

    private struct Entry {
        let route: SystemProxyRoute?
        let cachedAt: Date
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func lookup(for key: String, now: Date = Date()) -> (hit: Bool, route: SystemProxyRoute?) {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key] else { return (false, nil) }
        let ttl: TimeInterval = entry.route != nil ? 60 : 30
        guard now.timeIntervalSince(entry.cachedAt) < ttl else {
            entries.removeValue(forKey: key)
            return (false, nil)
        }
        return (true, entry.route)
    }

    func store(route: SystemProxyRoute?, for key: String) {
        lock.lock()
        entries[key] = Entry(route: route, cachedAt: Date())
        lock.unlock()
    }
}

private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let current = continuation
        continuation = nil
        lock.unlock()
        current?.resume(returning: value)
    }
}

private final class PACInFlightRegistry: @unchecked Sendable {
    static let shared = PACInFlightRegistry()

    private let lock = NSLock()
    private var tasks: [String: Task<[[String: Any]]?, Never>] = [:]

    func task(for key: String, operation: @escaping @Sendable () async -> [[String: Any]]?) -> Task<[[String: Any]]?, Never> {
        lock.lock()
        if let existing = tasks[key] {
            lock.unlock()
            return existing
        }
        let created = Task.detached(priority: .utility) { [weak self] () -> [[String: Any]]? in
            let result = await operation()
            self?.remove(key)
            return result
        }
        tasks[key] = created
        lock.unlock()
        return created
    }

    private func remove(_ key: String) {
        lock.lock()
        tasks.removeValue(forKey: key)
        lock.unlock()
    }
}

private final class PACScriptLimiterRegistry: @unchecked Sendable {
    static let shared = PACScriptLimiterRegistry()

    private let lock = NSLock()
    private var semaphores: [String: DispatchSemaphore] = [:]

    func semaphore(for script: String) -> DispatchSemaphore {
        lock.lock()
        defer { lock.unlock() }
        if let existing = semaphores[script] { return existing }
        if semaphores.count >= 32 { semaphores.removeAll(keepingCapacity: true) }
        let created = DispatchSemaphore(value: 1)
        semaphores[script] = created
        return created
    }
}

public enum SystemProxyResolver {
    public static let pacEvaluationTimeout: TimeInterval = 5

    public static func liveSettings() -> [String: Any] {
        guard let unmanaged = CFNetworkCopySystemProxySettings() else { return [:] }
        let dict = unmanaged.takeRetainedValue() as NSDictionary
        return dict as? [String: Any] ?? [:]
    }

    public static func resolve(
        for targetURL: URL?,
        settings: [String: Any]? = nil,
        pacScriptProvider: (@Sendable (URL) async throws -> String)? = nil,
        pacTimeout: TimeInterval = SystemProxyResolver.pacEvaluationTimeout
    ) async -> SystemProxyRoute {
        let resolvedSettings = settings ?? liveSettings()
        if isPACEnabled(resolvedSettings),
           let pacURL = pacURL(from: resolvedSettings),
           let evaluationURL = targetURL ?? URL(string: "https://example.com") {
            if let script = try? await loadPACScript(
                url: pacURL,
                urlString: (resolvedSettings["ProxyAutoConfigURLString"] as? String) ?? "",
                provider: pacScriptProvider
            ) {
                let cacheKey = "\(pacURL.absoluteString)#\(script.hashValue)#\(script.count)#\(evaluationURL.absoluteString)"
                let cached = PACRouteCache.shared.lookup(for: cacheKey)
                if cached.hit {
                    return cached.route ?? fixedRoute(for: targetURL, settings: resolvedSettings)
                }

                let entries = await evaluateWithTimeout(seconds: pacTimeout) {
                    await runPACScriptTask(script: script, url: evaluationURL).value
                }
                if let entries {
                    let route = route(from: entries, settings: resolvedSettings)
                    PACRouteCache.shared.store(route: route, for: cacheKey)
                    return route
                } else {
                    PACRouteCache.shared.store(route: nil, for: cacheKey)
                }
            }
        }
        return fixedRoute(for: targetURL, settings: resolvedSettings)
    }

    public static func fixedRoute(for targetURL: URL?, settings: [String: Any]? = nil) -> SystemProxyRoute {
        let resolvedSettings = settings ?? liveSettings()
        let probeURL = targetURL ?? URL(string: "https://example.com")!
        return route(from: proxyEntries(for: probeURL, settings: resolvedSettings), settings: resolvedSettings)
    }

    private static func route(from entries: [[String: Any]], settings: [String: Any]) -> SystemProxyRoute {
        let proxyURL = firstProxyURLEntry(in: entries) ?? ""
        let noProxy = bypassListString(from: settings)
        if proxyURL.isEmpty {
            return SystemProxyRoute(ytDlpProxy: "", httpProxy: "", httpsProxy: "", allProxy: "", noProxy: noProxy)
        }
        if proxyURL.hasPrefix("http://") || proxyURL.hasPrefix("https://") {
            return SystemProxyRoute(ytDlpProxy: proxyURL, httpProxy: proxyURL, httpsProxy: proxyURL, allProxy: "", noProxy: noProxy)
        }
        return SystemProxyRoute(ytDlpProxy: proxyURL, httpProxy: "", httpsProxy: "", allProxy: proxyURL, noProxy: noProxy)
    }

    private static func evaluateWithTimeout<T: Sendable>(seconds: TimeInterval, operation: @escaping @Sendable () async -> T?) async -> T? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            Task.detached(priority: .utility) {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                once.resume(returning: nil)
            }
            Task.detached(priority: .utility) {
                let value = await operation()
                once.resume(returning: value)
            }
        }
    }

    private static func runPACScriptTask(script: String, url: URL) -> Task<[[String: Any]]?, Never> {
        let key = "\(script.hashValue)#\(script.count)#\(url.absoluteString)"
        return PACInFlightRegistry.shared.task(for: key) {
            await runPACScriptOnGCD(script: script, url: url)
        }
    }

    private static func runPACScriptOnGCD(script: String, url: URL) async -> [[String: Any]]? {
        let scriptSemaphore = PACScriptLimiterRegistry.shared.semaphore(for: script)
        return await withCheckedContinuation { continuation in
            // Run blocking native PAC evaluation on GCD threads (never on Swift cooperative pool threads),
            // and bound concurrency per script rather than globally so one stuck script never starves others.
            DispatchQueue.global(qos: .utility).async {
                guard scriptSemaphore.wait(timeout: DispatchTime.now() + 0.5) == .success else {
                    continuation.resume(returning: nil)
                    return
                }
                defer { scriptSemaphore.signal() }
                continuation.resume(returning: runPACScript(script, for: url))
            }
        }
    }

    private static func runPACScript(_ script: String, for url: URL) -> [[String: Any]]? {
        var error: Unmanaged<CFError>? = nil
        guard let unmanaged = CFNetworkCopyProxiesForAutoConfigurationScript(script as CFString, url as CFURL, &error) else {
            if let error { _ = error.takeRetainedValue() }
            return nil
        }
        let array = unmanaged.takeRetainedValue() as NSArray
        return array.compactMap { $0 as? [String: Any] }
    }

    private static func isPACEnabled(_ settings: [String: Any]) -> Bool {
        guard let raw = settings["ProxyAutoConfigEnable"] else { return false }
        if let number = raw as? NSNumber { return number.intValue != 0 }
        if let value = raw as? Bool { return value }
        return false
    }

    private static func pacURL(from settings: [String: Any]) -> URL? {
        guard let raw = settings["ProxyAutoConfigURLString"] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil { return url }
        return URL(fileURLWithPath: trimmed)
    }

    private static func loadPACScript(
        url: URL,
        urlString: String,
        provider: (@Sendable (URL) async throws -> String)? = nil
    ) async throws -> String {
        if let provider {
            return try await provider(url)
        }
        if url.isFileURL {
            return try String(contentsOf: url, encoding: .utf8)
        }
        let cacheKey = urlString.isEmpty ? url.absoluteString : urlString
        if let cached = PACScriptCache.shared.cachedScript(for: cacheKey) {
            return cached
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw URLError(.cannotDecodeRawData)
        }
        PACScriptCache.shared.store(script: script, for: cacheKey)
        return script
    }

    private static func proxyEntries(for url: URL, settings: [String: Any]) -> [[String: Any]] {
        let unmanaged = CFNetworkCopyProxiesForURL(url as CFURL, settings as CFDictionary)
        let array = unmanaged.takeRetainedValue() as NSArray
        return array.compactMap { $0 as? [String: Any] }
    }

    private static func firstProxyURLEntry(in entries: [[String: Any]]) -> String? {
        for entry in entries {
            guard let type = entry[kCFProxyTypeKey as String] as? String else { continue }
            if type == kCFProxyTypeNone as String {
                return nil
            }
            if type == kCFProxyTypeHTTP as String || type == kCFProxyTypeHTTPS as String {
                return httpProxyURLString(from: entry)
            }
            if type == kCFProxyTypeSOCKS as String {
                return socksProxyURLString(from: entry)
            }
        }
        return nil
    }

    private static func httpProxyURLString(from entry: [String: Any]) -> String? {
        guard let host = entry[kCFProxyHostNameKey as String] as? String, !host.isEmpty else { return nil }
        let port = (entry[kCFProxyPortNumberKey as String] as? NSNumber)?.intValue ?? (entry[kCFProxyPortNumberKey as String] as? Int) ?? 8080
        guard port > 0, port <= 65535 else { return nil }
        return "http://\(formatHost(host)):\(port)"
    }

    private static func socksProxyURLString(from entry: [String: Any]) -> String? {
        guard let host = entry[kCFProxyHostNameKey as String] as? String, !host.isEmpty else { return nil }
        let port = (entry[kCFProxyPortNumberKey as String] as? NSNumber)?.intValue ?? (entry[kCFProxyPortNumberKey as String] as? Int) ?? 1080
        guard port > 0, port <= 65535 else { return nil }
        let version = entry[kCFStreamPropertySOCKSVersion as String] as? String
        let scheme = version == (kCFStreamSocketSOCKSVersion4 as String) ? "socks4" : "socks5"
        return "\(scheme)://\(formatHost(host)):\(port)"
    }

    private static func formatHost(_ host: String) -> String {
        if host.contains(":") && !host.hasPrefix("[") { return "[\(host)]" }
        return host
    }

    private static func bypassListString(from settings: [String: Any]) -> String {
        guard let list = settings["ExceptionsList"] as? [Any] else { return "" }
        let items = list.compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "<local>" }
        return items.joined(separator: ",")
    }
}
