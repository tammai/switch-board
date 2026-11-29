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

/// `HTTPClient` over an ephemeral `URLSession`, optionally through a proxy, that never follows a redirect, so no
/// request leaves the usage endpoint (constitution: network calls only to that endpoint).
final class ProxyHTTPClient: HTTPClient {
    private let session: URLSession

    init(proxy: URL?) {
        session = URLSession(configuration: Self.configuration(proxy: proxy), delegate: RedirectRefusal(),
                             delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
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

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let (body, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name] = value }
        }
        return HTTPResponse(status: http.statusCode, headers: headers, body: body)
    }
}

/// Hands a 3xx back as the response instead of following it.
final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
