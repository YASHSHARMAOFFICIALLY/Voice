import Foundation

/// Answers every request of a `URLSession` made by `StubURLProtocol.session(_:)` and records it.
final class StubURLProtocol: URLProtocol {
    struct Stub {
        var status = 200
        var body = Data()
        var error: Error?
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> Stub)?
    private static var recorded: [URLRequest] = []

    static var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    static func session(_ handler: @escaping (URLRequest) -> Stub) -> URLSession {
        lock.lock()
        self.handler = handler
        recorded = []
        lock.unlock()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    static func respond(status: Int = 200, json: String) -> URLSession {
        session { _ in Stub(status: status, body: Data(json.utf8)) }
    }

    /// The JSON body of a recorded request. `URLSession` hands protocols the body as a stream.
    static func body(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                guard read > 0 else {
                    break
                }
                data.append(buffer, count: read)
            }
            stream.close()
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    override static func canInit(with request: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        Self.recorded.append(request)
        let stub = Self.handler?(request) ?? Stub()
        Self.lock.unlock()
        if let error = stub.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = request.url.flatMap {
            HTTPURLResponse(url: $0, statusCode: stub.status, httpVersion: nil, headerFields: nil)
        }
        if let response {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: stub.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
