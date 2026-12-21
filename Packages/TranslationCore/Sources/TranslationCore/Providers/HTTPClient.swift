import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends HTTP requests. Engines take one of these so tests can supply a fake.
public protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The real client, built on URLSession. Cancelling the calling task cancels the request,
/// which matters because every keystroke cancels the previous translation.
public final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let handle = TaskHandle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request) { data, response, error in
                    if let error {
                        let cancelled = (error as? URLError)?.code == .cancelled
                        continuation.resume(throwing: cancelled ? CancellationError() : error)
                    } else if let response = response as? HTTPURLResponse {
                        continuation.resume(returning: (data ?? Data(), response))
                    } else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                    }
                }
                handle.start(task)
            }
        } onCancel: {
            handle.cancel()
        }
    }
}

/// Holds the running task so cancellation can reach it, even if it arrives first.
private final class TaskHandle: @unchecked Sendable {
    private let lock = Lock()
    private var task: URLSessionDataTask?
    private var isCancelled = false

    func start(_ task: URLSessionDataTask) {
        let cancelled = lock.withLock {
            self.task = task
            return isCancelled
        }
        if cancelled { task.cancel() }
        task.resume()
    }

    func cancel() {
        let task = lock.withLock {
            isCancelled = true
            return self.task
        }
        task?.cancel()
    }
}

/// Shared helpers for engines that talk to web APIs.
enum HTTP {
    static func jsonRequest(url: URL, headers: [String: String], body: some Encodable) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// Sends the request and turns failures into messages people can act on.
    static func send(_ request: URLRequest, with client: any HTTPClient, service: String) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TranslationError.providerFailure("Couldn't reach \(service): \(error.localizedDescription)")
        }

        switch response.statusCode {
        case 200..<300:
            return data
        case 401, 403:
            throw TranslationError.notReady("\(service) rejected the API key. Check it in OneTongue Settings.")
        case 429:
            throw TranslationError.providerFailure("\(service) is rate-limiting requests. Wait a moment, or check your plan's limits.")
        default:
            let detail = errorMessage(in: data) ?? "HTTP \(response.statusCode)"
            throw TranslationError.providerFailure("\(service): \(detail)")
        }
    }

    /// Pulls `error.message` (OpenAI and Anthropic) or `message` (DeepL) out of an error body.
    static func errorMessage(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        return object["message"] as? String
    }
}
