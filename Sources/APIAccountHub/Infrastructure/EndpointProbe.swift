import Foundation

enum EndpointProbe {
    static func check(baseURL: String, apiKey: String) async throws -> String {
        try await checkAndFetchModels(baseURL: baseURL, apiKey: apiKey).message
    }

    static func checkAndFetchModels(baseURL: String, apiKey: String) async throws -> EndpointProbeResult {
        let url = try EndpointAddress.modelsURL(for: baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20

        let responseData = try await receiveResponseData(
            for: request,
            configuration: configuration,
            maximumSize: 2_000_000
        )
        guard let httpResponse = responseData.response as? HTTPURLResponse else {
            throw EndpointProbeError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200..<300:
            let models = decodeModels(from: responseData.data)
            let modelSummary = models.isEmpty ? "" : " · 可用模型 \(models.count) 个"
            return EndpointProbeResult(
                message: "连接成功\(modelSummary) · HTTP \(httpResponse.statusCode)",
                models: models
            )
        case 401, 403:
            throw EndpointProbeError.unauthorized(httpResponse.statusCode)
        case 404:
            throw EndpointProbeError.pathNotFound
        default:
            throw EndpointProbeError.httpStatus(httpResponse.statusCode)
        }
    }

    private static func receiveResponseData(
        for request: URLRequest,
        configuration: URLSessionConfiguration,
        maximumSize: Int
    ) async throws -> ProbeResponse {
        let delegate = BoundedResponseDelegate(maximumSize: maximumSize)
        let session = URLSession(
            configuration: configuration,
            delegate: delegate,
            delegateQueue: nil
        )
        defer { session.invalidateAndCancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(request: request, session: session, continuation: continuation)
            }
        } onCancel: {
            delegate.cancel()
        }
    }

    private static func decodeModels(from data: Data) -> [String] {
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let records = response["data"] as? [[String: Any]] else {
            return []
        }
        return Array(Set(records.compactMap { $0["id"] as? String })).sorted()
    }
}

struct EndpointProbeResult: Sendable {
    var message: String
    var models: [String]
}

private struct ProbeResponse: @unchecked Sendable {
    var data: Data
    var response: URLResponse
}

private final class BoundedResponseDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maximumSize: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ProbeResponse, Error>?
    private var task: URLSessionDataTask?
    private var isCancelled = false
    private var isFinished = false
    private var exceededSizeLimit = false
    private var response: URLResponse?
    private var data = Data()

    init(maximumSize: Int) {
        self.maximumSize = maximumSize
    }

    func start(
        request: URLRequest,
        session: URLSession,
        continuation: CheckedContinuation<ProbeResponse, Error>
    ) {
        lock.lock()
        self.continuation = continuation
        let task = session.dataTask(with: request)
        self.task = task
        let isCancelled = self.isCancelled
        lock.unlock()

        if isCancelled {
            task.cancel()
        } else {
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if response.expectedContentLength > Int64(maximumSize) {
            exceededSizeLimit = true
            completionHandler(.cancel)
            return
        }

        self.response = response
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= maximumSize - self.data.count else {
            exceededSizeLimit = true
            dataTask.cancel()
            return
        }
        self.data.append(data)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if exceededSizeLimit {
            finish(.failure(EndpointProbeError.responseTooLarge))
        } else if let error {
            finish(.failure(error))
        } else if let response {
            finish(.success(ProbeResponse(data: data, response: response)))
        } else {
            finish(.failure(EndpointProbeError.invalidResponse))
        }
    }

    private func finish(_ result: Result<ProbeResponse, Error>) {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return
        }
        isFinished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()

        continuation?.resume(with: result)
    }
}

private enum EndpointProbeError: LocalizedError {
    case invalidResponse
    case responseTooLarge
    case unauthorized(Int)
    case pathNotFound
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "服务没有返回有效的 HTTP 响应。"
        case .responseTooLarge:
            return "API 响应超过 2 MB，已停止读取。"
        case let .unauthorized(statusCode):
            return "密钥验证失败 · HTTP \(statusCode)"
        case .pathNotFound:
            return "接口路径不存在，请检查地址是否需要包含 /v1 · HTTP 404"
        case let .httpStatus(statusCode):
            return "服务返回 HTTP \(statusCode)"
        }
    }
}
