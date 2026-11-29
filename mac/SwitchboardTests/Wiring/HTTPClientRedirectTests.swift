import Foundation
import Testing
@testable import SwitchboardShared

/// Answers `https://redirect.test/start` with a 302 to `/next` and `/next` with a 200, recording each path asked for.
/// Like URLSession's own HTTP loader, it hands the 302 back as the response when the redirect is refused.
private final class RedirectingProtocol: URLProtocol, @unchecked Sendable {
    static let requested = LockedBox<[String]>([])

    override static func canInit(with request: URLRequest) -> Bool { request.url?.host == "redirect.test" }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        Self.requested.mutate { $0.append(url.path) }
        if url.path == "/start", let next = URL(string: "https://redirect.test/next"),
           let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                          headerFields: ["Location": next.absoluteString]) {
            client.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: response)
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        } else if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                 headerFields: nil) {
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Data("elsewhere".utf8))
        }
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// A delegate that would follow every redirect and records the task metrics it is given.
private final class FollowingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let collectedMetrics = LockedBox(0)

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        collectedMetrics.mutate { $0 += 1 }
    }
}

/// The real `URLSessionHTTPClient` against a `URLProtocol` stub: no request leaves the process.
@Suite(.serialized) struct HTTPClientRedirectTests {
    private func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectingProtocol.self]
        return configuration
    }

    private func start() throws -> HTTPRequest {
        HTTPRequest(url: try #require(URL(string: "https://redirect.test/start")), timeout: 5)
    }

    @Test func aRedirectComesBackAsTheResponseAndIsNotFollowed() async throws {
        RedirectingProtocol.requested.mutate { $0 = [] }
        let client = URLSessionHTTPClient(configuration: configuration(), delegate: nil)

        let response = try await client.send(try start())

        #expect(response.status == 302)
        #expect(RedirectingProtocol.requested.value == ["/start"])
    }

    @Test func aDelegateThatWouldFollowCannotAndStillGetsItsOtherCalls() async throws {
        RedirectingProtocol.requested.mutate { $0 = [] }
        let delegate = FollowingDelegate()
        let client = URLSessionHTTPClient(configuration: configuration(), delegate: delegate)

        let response = try await client.send(try start())

        #expect(response.status == 302)
        #expect(RedirectingProtocol.requested.value == ["/start"])
        #expect(delegate.collectedMetrics.value == 1)
    }

    @Test func thePollersProxyClientIsTheSharedClient() {
        #expect(ProxyHTTPClient.client(proxy: URL(string: "http://proxy.example:3128")) is URLSessionHTTPClient)
        #expect(ProxyHTTPClient.client(proxy: nil) is URLSessionHTTPClient)
    }
}
