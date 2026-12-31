import Foundation

public enum ProxyMode: String, Codable, CaseIterable, Sendable {
    case system
    case manual
    case direct

    public var displayName: String {
        switch self {
        case .system: return "跟随系统代理（推荐）"
        case .manual: return "手动指定代理"
        case .direct: return "不使用代理（直连）"
        }
    }
}

public struct ProxyConfig: Equatable, Sendable {
    public var mode: ProxyMode
    public var manualURL: String
    public var systemRoute: SystemProxyRoute?

    public init(mode: ProxyMode = .system, manualURL: String = "", systemRoute: SystemProxyRoute? = nil) {
        self.mode = mode
        self.manualURL = manualURL
        self.systemRoute = systemRoute
    }

    public static var system: ProxyConfig { ProxyConfig(mode: .system) }
    public static func manual(_ url: String) -> ProxyConfig { ProxyConfig(mode: .manual, manualURL: url) }
    public static var direct: ProxyConfig { ProxyConfig(mode: .direct) }

    public var normalizedManualURL: String {
        ProxySupport.normalized(manualURL)
    }

    public var validationError: String? {
        guard mode == .manual else { return nil }
        let normalized = normalizedManualURL
        if normalized.isEmpty || !ProxySupport.isValid(normalized) {
            return "手动代理地址无效（端口须为 1–65535），请在「网络设置」中检查代理地址。"
        }
        return nil
    }

    private static let failClosedProxyURL = "http://127.0.0.1:9"

    public func resolved(
        for targetURL: URL?,
        systemSettings: [String: Any]? = nil,
        pacScriptProvider: (@Sendable (URL) async throws -> String)? = nil
    ) async -> ProxyConfig {
        guard mode == .system, systemRoute == nil else { return self }
        let route = await SystemProxyResolver.resolve(for: targetURL, settings: systemSettings, pacScriptProvider: pacScriptProvider)
        return ProxyConfig(mode: mode, manualURL: manualURL, systemRoute: route)
    }

    public func urlSessionConfiguration() -> URLSessionConfiguration {
        switch mode {
        case .system:
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 600
            return config
        case .manual:
            if validationError != nil {
                return Self.failClosedURLSessionConfiguration()
            }
            return ProxySupport.urlSessionConfiguration(proxy: normalizedManualURL)
        case .direct:
            let config = URLSessionConfiguration.default
            config.connectionProxyDictionary = [:]
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 600
            return config
        }
    }

    public func ytDlpProxyArguments() -> [String] {
        switch mode {
        case .system:
            let route = systemRoute ?? SystemProxyResolver.fixedRoute(for: nil, settings: nil)
            return ["--proxy", route.ytDlpProxy]
        case .manual:
            if validationError != nil {
                return ["--proxy", Self.failClosedProxyURL]
            }
            return ["--proxy", normalizedManualURL]
        case .direct:
            return ["--proxy", ""]
        }
    }

    public func childEnvironment(base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = ProxySupport.childEnvironment(base: base, proxy: "")
        for key in Self.proxyEnvironmentKeys {
            env.removeValue(forKey: key)
        }
        switch mode {
        case .system:
            let route = systemRoute ?? SystemProxyResolver.fixedRoute(for: nil, settings: nil)
            if !route.httpProxy.isEmpty {
                env["http_proxy"] = route.httpProxy
                env["HTTP_PROXY"] = route.httpProxy
            }
            if !route.httpsProxy.isEmpty {
                env["https_proxy"] = route.httpsProxy
                env["HTTPS_PROXY"] = route.httpsProxy
            }
            if !route.allProxy.isEmpty {
                env["all_proxy"] = route.allProxy
                env["ALL_PROXY"] = route.allProxy
            }
            if !route.noProxy.isEmpty {
                env["no_proxy"] = route.noProxy
                env["NO_PROXY"] = route.noProxy
            }
        case .manual:
            if validationError != nil {
                env["http_proxy"] = Self.failClosedProxyURL
                env["https_proxy"] = Self.failClosedProxyURL
                env["HTTP_PROXY"] = Self.failClosedProxyURL
                env["HTTPS_PROXY"] = Self.failClosedProxyURL
                break
            }
            let proxy = normalizedManualURL
            if !proxy.isEmpty, ProxySupport.isValid(proxy), let scheme = URLComponents(string: proxy)?.scheme?.lowercased() {
                if scheme.hasPrefix("socks") {
                    env["all_proxy"] = proxy
                    env["ALL_PROXY"] = proxy
                } else {
                    env["http_proxy"] = proxy
                    env["https_proxy"] = proxy
                    env["HTTP_PROXY"] = proxy
                    env["HTTPS_PROXY"] = proxy
                    env["ALL_PROXY"] = proxy
                }
            }
        case .direct:
            env["NO_PROXY"] = "*"
            env["no_proxy"] = "*"
        }
        return env
    }

    private static func failClosedURLSessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.connectionProxyDictionary = [
            "HTTPEnable": NSNumber(value: 1),
            "HTTPProxy": "127.0.0.1",
            "HTTPPort": NSNumber(value: 9),
            "HTTPSEnable": NSNumber(value: 1),
            "HTTPSProxy": "127.0.0.1",
            "HTTPSPort": NSNumber(value: 9),
        ]
        return config
    }

    private static let proxyEnvironmentKeys = [
        "http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY",
        "all_proxy", "ALL_PROXY", "no_proxy", "NO_PROXY",
    ]
}
