import Foundation

struct APIError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct MediaInfo: Codable, Equatable {
    let title: String
    let uploader: String?
    let duration: Double?
    let thumbnail: String?
    let extractor: String?
    let heights: [Int]
}

struct JobRequest: Codable {
    let url: String
    let mode: String
    let quality: String
    let audioFormat: String
    let compat: Bool
}

struct JobStatus: Codable {
    let id: String
    let status: String
    let progress: Double?
    let speed: Double?
    let eta: Int?
    let title: String?
    let filename: String?
    let filesize: Int?
    let error: String?
}

struct HealthInfo: Codable {
    let ok: Bool
    let ytdlpVersion: String
    let ffmpeg: Bool
}

private struct ErrorBody: Codable { let detail: String }

/// Talks to the Grabber server (server/app.py).
struct APIClient {
    let base: URL
    let apiKey: String

    static func fromSettings() throws -> APIClient {
        let d = UserDefaults.standard
        return try APIClient(address: d.string(forKey: "serverURL") ?? "",
                             apiKey: d.string(forKey: "apiKey") ?? "")
    }

    init(address: String, apiKey: String) throws {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { throw APIError(message: "Add your server address in Settings first.") }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host != nil else {
            throw APIError(message: "The server address in Settings isn't valid.")
        }
        self.base = url
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    func makeRequest(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 60) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        r.timeoutInterval = timeout
        if !apiKey.isEmpty { r.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    private func send<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let e as URLError where e.code == .cannotConnectToHost || e.code == .timedOut || e.code == .cannotFindHost {
            throw APIError(message: "Can't reach the server at \(base.absoluteString). Is it running, and is your phone on the same network (or Tailscale)?")
        }
        guard let http = response as? HTTPURLResponse else { throw APIError(message: "No response from server.") }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? Self.decoder.decode(ErrorBody.self, from: data) {
                throw APIError(message: err.detail)
            }
            throw APIError(message: "Server error \(http.statusCode).")
        }
        return try Self.decoder.decode(T.self, from: data)
    }

    func health() async throws -> HealthInfo {
        try await send(makeRequest("api/health", timeout: 10), as: HealthInfo.self)
    }

    func info(for url: String) async throws -> MediaInfo {
        let body = try JSONSerialization.data(withJSONObject: ["url": url])
        return try await send(makeRequest("api/info", method: "POST", body: body, timeout: 90), as: MediaInfo.self)
    }

    func createJob(_ job: JobRequest) async throws -> JobStatus {
        try await send(makeRequest("api/jobs", method: "POST", body: try Self.encoder.encode(job)), as: JobStatus.self)
    }

    func job(_ id: String) async throws -> JobStatus {
        try await send(makeRequest("api/jobs/\(id)", timeout: 20), as: JobStatus.self)
    }

    func deleteJob(_ id: String) async {
        _ = try? await URLSession.shared.data(for: makeRequest("api/jobs/\(id)", method: "DELETE", timeout: 10))
    }

    func fileRequest(_ id: String) -> URLRequest {
        makeRequest("api/jobs/\(id)/file", timeout: 600)
    }
}

/// Downloads a file with progress reporting (delegate-based so progress always fires).
final class FileDownloader: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let onProgress: (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?

    init(destination: URL, onProgress: @escaping (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
        super.init()
    }

    func download(_ request: URLRequest) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                self.continuation = cont
                let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
                self.session = session
                let task = session.downloadTask(with: request)
                self.task = task
                task.resume()
            }
        } onCancel: {
            self.task?.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(APIError(message: "Server returned \(http.statusCode) while sending the file.")))
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as? URLError)?.code == .cancelled {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let c = continuation else { return }
        continuation = nil
        c.resume(with: result)
        session?.finishTasksAndInvalidate()
    }
}
