import Foundation

/// An HTTP request as Switchboard sends it (the usage endpoint only).
public struct HTTPRequest: Sendable, Equatable {
    /// Target URL.
    public var url: URL
    /// HTTP method.
    public var method: String
    /// Request headers.
    public var headers: [String: String]
    /// Timeout in seconds.
    public var timeout: TimeInterval

    /// A request; GET with a 10 s timeout unless told otherwise.
    public init(url: URL, method: String = "GET", headers: [String: String] = [:], timeout: TimeInterval = 10) {
        self.url = url
        self.method = method
        self.headers = headers
        self.timeout = timeout
    }
}

/// An HTTP response.
public struct HTTPResponse: Sendable, Equatable {
    /// Status code.
    public var status: Int
    /// Response headers.
    public var headers: [String: String]
    /// Response body.
    public var body: Data

    /// A response as the server sent it.
    public init(status: Int, headers: [String: String], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// Sends HTTP requests; tests use a scripted fake and never reach the network.
public protocol HTTPClient: Sendable {
    /// Sends `request` and returns the response, whatever its status.
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// The real client over `URLSession`; it never follows a redirect, so no request leaves the usage endpoint and a 3xx
/// comes back as the response (constitution: network calls only to that endpoint).
public final class URLSessionHTTPClient: HTTPClient {
    private let session: URLSession

    /// A client over an ephemeral session (no cookies or cache on disk).
    public convenience init() {
        self.init(configuration: .ephemeral, delegate: nil)
    }

    /// A client over a session with `configuration`; `delegate` gets the task metrics only, and redirects are always
    /// refused.
    public init(configuration: URLSessionConfiguration, delegate: (any URLSessionTaskDelegate)?) {
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(forwardingTo: delegate),
                             delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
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

/// Hands a 3xx back as the response instead of following it, and passes `next` only the task metrics: every other
/// delegate call can change where a request goes or what it trusts (a task delegate, a server trust, a new request).
final class RedirectRefusal: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // Immutable after init; URLSession calls its delegate from its own queue.
    private let next: (any URLSessionTaskDelegate)?

    init(forwardingTo next: (any URLSessionTaskDelegate)? = nil) {
        self.next = next
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        next?.urlSession?(session, task: task, didFinishCollecting: metrics)
    }
}
