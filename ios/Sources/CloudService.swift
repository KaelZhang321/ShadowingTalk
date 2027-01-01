import Foundation
import Security

enum TokenVault {
    private static let service = "com.shadowingtalk.ios.private-library"
    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "access-token",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ token: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "access-token"]
        if token.isEmpty { SecItemDelete(query as CFDictionary); return }
        let attributes: [String: Any] = [kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
            guard added == errSecSuccess else { throw LibraryError.message("无法安全保存访问令牌（Keychain \(added)）。") }
        } else if status != errSecSuccess {
            throw LibraryError.message("无法更新访问令牌（Keychain \(status)）。")
        }
    }
}

struct CloudConfiguration {
    let baseURL: URL
    let token: String
    var key: String { FileIntegrity.key(baseURL.absoluteString) }
    init(address: String, token: String, allowLocalHTTP: Bool) throws {
        guard let components = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let url = components.url, let host = components.host?.lowercased(),
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/" else {
            throw LibraryError.message("请输入完整服务根地址，不要包含用户名、密码、查询参数或片段。")
        }
        let scheme = components.scheme?.lowercased()
        let nums = host.split(separator: ".").compactMap { Int($0) }
        let isLocalIP = nums.count == 4 && nums.allSatisfy { (0...255).contains($0) }
            && (nums[0] == 10 || (nums[0] == 172 && (16...31).contains(nums[1])) || (nums[0] == 192 && nums[1] == 168) || nums[0] == 127)
        let isLocal = isLocalIP || host == "::1"
        guard scheme == "https" || (scheme == "http" && allowLocalHTTP && isLocal) else {
            throw LibraryError.message("默认要求 HTTPS。HTTP 只允许显式启用的局域网开发地址；不支持公网明文服务。")
        }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LibraryError.message("请填写私人资料库访问令牌。")
        }
        self.baseURL = url.appendingPathComponent("")
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func request(_ path: [String]) -> URLRequest {
        var url = baseURL
        for component in ["api", "cloud", "v1"] + path { url.appendPathComponent(component) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

/// A credentialed request must not follow redirects onto another origin or downgrade TLS.
final class SameOriginDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = task.originalRequest?.url, let to = request.url,
              from.scheme == to.scheme, from.host == to.host, from.port == to.port else {
            completionHandler(nil); return
        }
        var next = request
        next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        completionHandler(next)
    }
}

enum CloudAPI {
    static func get<T: Decodable>(_ type: T.Type, configuration: CloudConfiguration, path: [String]) async throws -> T {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        let session = URLSession(configuration: settings, delegate: SameOriginDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: configuration.request(path))
        try validate(response)
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw LibraryError.message("资料格式与 v1 契约不一致，请检查服务版本。") }
    }
    static func evaluateSOE(configuration: CloudConfiguration, refText: String, audioBase64: String) async throws -> SOEEvaluation {
        var request = configuration.request(["soe", "evaluate"])
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["refText": refText, "audioBase64": audioBase64])
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        let session = URLSession(configuration: settings, delegate: SameOriginDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw LibraryError.message("评分请求超时，请检查网络后重试。")
        } catch {
            throw LibraryError.message("评分请求失败，请检查网络或服务地址。")
        }
        guard let http = response as? HTTPURLResponse else { throw LibraryError.message("未收到有效评分响应。") }
        guard (200...299).contains(http.statusCode) else {
            struct ErrorEnvelope: Decodable {
                struct Detail: Decodable { let code: String; let message: String }
                let error: Detail
            }
            let detail = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            switch detail?.error.code {
            case "soe_not_configured", "soe_disabled":
                throw LibraryError.message(detail?.error.message ?? "服务端尚未配置腾讯云口语评测密钥。")
            case "invalid_audio": throw LibraryError.message("录音格式无法识别，请重新录制。")
            case "unauthorized", "forbidden": throw LibraryError.message("访问被拒绝，请检查资料库令牌。")
            default:
                throw LibraryError.message(detail?.error.message ?? "评分服务返回 HTTP \(http.statusCode)，请稍后重试。")
            }
        }
        do { return try JSONDecoder().decode(SOEEvaluation.self, from: data) }
        catch { throw LibraryError.message("评分结果格式异常，请稍后重试。") }
    }

    static func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw LibraryError.message("未收到有效服务响应。") }
        guard (200...299).contains(http.statusCode) else {
            switch http.statusCode {
            case 401, 403: throw LibraryError.message("访问被拒绝，请检查资料库令牌与服务权限。")
            case 404: throw LibraryError.message("资料不存在或媒体尚未上传完成。")
            default: throw LibraryError.message("服务返回 HTTP \(http.statusCode)，请稍后重试。")
            }
        }
    }
}

/// Foreground-only URLSession download; no background transfer entitlement or guarantee.
final class ForegroundDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<URL, Error>?
    private var result: Result<URL, Error>?
    private let progress: @Sendable (Double) -> Void
    private let staging: URL
    private let lock = NSLock()
    private var cancelled = false
    init(staging: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.staging = staging; self.progress = progress
    }
    func start(request: URLRequest) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if cancelled { lock.unlock(); continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                let settings = URLSessionConfiguration.ephemeral
                settings.timeoutIntervalForRequest = 60
                settings.timeoutIntervalForResource = 3600
                session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
                task = session?.downloadTask(with: request)
                task?.resume()
                lock.unlock()
            }
        } onCancel: { self.cancel() }
    }
    func cancel() { lock.lock(); cancelled = true; task?.cancel(); lock.unlock() }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response else { throw LibraryError.message("下载没有响应。") }
            try CloudAPI.validate(response)
            try FileManager.default.moveItem(at: location, to: staging)
            result = .success(staging)
        } catch { result = .failure(error) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finished = error.map { Result<URL, Error>.failure($0) } ?? result ?? .failure(LibraryError.message("下载没有生成文件。"))
        lock.lock(); let completion = continuation; continuation = nil; lock.unlock()
        completion?.resume(with: finished)
        session.finishTasksAndInvalidate()
        self.session = nil
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let original = task.originalRequest?.url, let target = request.url,
              original.scheme == target.scheme, original.host == target.host, original.port == target.port else {
            completionHandler(nil); return
        }
        var next = request
        next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        completionHandler(next)
    }
}
