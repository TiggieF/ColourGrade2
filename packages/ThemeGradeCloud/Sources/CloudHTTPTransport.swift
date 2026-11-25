import Foundation

struct CloudHTTPResponse: Sendable {
    let status: Int
    let requestID: String?
    let retryAfter: String?
    let body: Data
}

protocol CloudHTTPTransport: Sendable {
    func execute(_ request: URLRequest, bodyLimit: Int) async throws -> CloudHTTPResponse
}

final class NativeCloudHTTPTransport: CloudHTTPTransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 60
        session = URLSession(configuration: configuration, delegate: RefuseRedirect(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func execute(_ request: URLRequest, bodyLimit: Int) async throws -> CloudHTTPResponse {
        let (bytes, response) = try await session.bytes(for: request)
        defer { if Task.isCancelled { bytes.task.cancel() } }
        guard let http = response as? HTTPURLResponse,
              http.url == AnthropicPlanner.endpoint else {
            bytes.task.cancel()
            throw CloudPlannerError.providerUnavailable
        }
        guard response.expectedContentLength <= Int64(bodyLimit) else {
            bytes.task.cancel()
            throw CloudPlannerError.responseTooLarge
        }
        var body = Data()
        body.reserveCapacity(max(0, Int(response.expectedContentLength)))
        for try await byte in bytes {
            guard body.count < bodyLimit else {
                bytes.task.cancel()
                throw CloudPlannerError.responseTooLarge
            }
            body.append(byte)
        }
        try Task.checkCancellation()
        return CloudHTTPResponse(status: http.statusCode, requestID: http.value(forHTTPHeaderField: "request-id"),
                                 retryAfter: http.value(forHTTPHeaderField: "retry-after"), body: body)
    }
}

private final class RefuseRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
