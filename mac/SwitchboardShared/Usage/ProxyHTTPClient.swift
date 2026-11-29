import Foundation

/// The proxy a profile's `settings.json` sets for Claude Code (contract U3.4).
enum ClaudeProxySetting {
    private static let variables = ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"]

    /// The first `env` proxy variable that is an http/https URL with a host; nil means direct.
    static func proxyURL(configDir: URL) -> URL? {
        let file = configDir.appendingPathComponent("settings.json")
        guard let data = try? Data(contentsOf: file),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let env = object["env"] as? [String: Any] else { return nil }
        for name in variables {
            guard let text = env[name] as? String, let url = URL(string: text),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty else { continue }
            return url
        }
        return nil
    }
}

/// The usage endpoint's client for a profile's proxy: F1's `URLSessionHTTPClient` (which never follows a redirect)
/// over an ephemeral session with that proxy.
enum ProxyHTTPClient {
    /// The client for `proxy` (nil: direct).
    static func client(proxy: URL?) -> any HTTPClient {
        URLSessionHTTPClient(configuration: configuration(proxy: proxy), delegate: nil)
    }

    /// The session settings for `proxy`. The URL's credentials aren't used, and an `https` proxy is reached like an
    /// `http` one (the dictionary has no TLS-to-proxy option).
    static func configuration(proxy: URL?) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        if let proxy, let host = proxy.host {
            let port = proxy.port ?? (proxy.scheme?.lowercased() == "https" ? 443 : 80)
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: host,
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: host,
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        }
        return configuration
    }
}
