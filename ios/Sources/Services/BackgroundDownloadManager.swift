import Foundation

/// Background-capable, resumable media downloader backed by URLSessionConfiguration.background.
/// Persists resumeData on transient network failures or user cancellation so large MP4/M4A courses
/// resume seamlessly without re-downloading from 0%.
final class BackgroundDownloadManager: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = BackgroundDownloadManager()
    static let sessionIdentifier = "com.kael.shadowingtalk.ios.downloads"

    private struct ActiveTransfer {
        let materialId: String
        let staging: URL
        let progress: @Sendable (Double) -> Void
        let continuation: CheckedContinuation<URL, Error>
        var result: Result<URL, Error>?
    }

    private let lock = NSLock()
    private var transfers: [Int: ActiveTransfer] = [:]
    private var taskByMaterial: [String: URLSessionDownloadTask] = [:]
    private var backgroundCompletionHandler: (() -> Void)?
    private lazy var resumeDirectory: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("ShadowingTalk/resumes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        cfg.allowsExpensiveNetworkAccess = true
        cfg.allowsConstrainedNetworkAccess = true
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 7200
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    private override init() {
        super.init()
    }

    func registerBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        backgroundCompletionHandler = handler
        lock.unlock()
        _ = session
    }

    func hasResumeData(for materialId: String) -> Bool {
        FileManager.default.fileExists(atPath: resumeFileURL(for: materialId).path)
    }

    func clearResumeData(for materialId: String) {
        try? FileManager.default.removeItem(at: resumeFileURL(for: materialId))
    }

    func download(
        materialId: String,
        request: URLRequest,
        staging: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                let resumeURL = resumeFileURL(for: materialId)
                let task: URLSessionDownloadTask
                if let resumeData = try? Data(contentsOf: resumeURL), !resumeData.isEmpty {
                    try? FileManager.default.removeItem(at: resumeURL)
                    task = session.downloadTask(withResumeData: resumeData)
                } else {
                    task = session.downloadTask(with: request)
                }
                task.taskDescription = materialId
                transfers[task.taskIdentifier] = ActiveTransfer(
                    materialId: materialId,
                    staging: staging,
                    progress: progress,
                    continuation: continuation,
                    result: nil
                )
                taskByMaterial[materialId] = task
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            self.cancel(materialId: materialId)
        }
    }

    func cancel(materialId: String) {
        lock.lock()
        let task = taskByMaterial[materialId]
        lock.unlock()
        guard let task else { return }
        task.cancel { [weak self] resumeData in
            guard let self, let resumeData, !resumeData.isEmpty else { return }
            try? resumeData.write(to: self.resumeFileURL(for: materialId), options: .atomic)
        }
    }

    private func resumeFileURL(for materialId: String) -> URL {
        let safe = materialId.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        return resumeDirectory.appendingPathComponent("\(safe).resume")
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        lock.lock()
        let callback = transfers[downloadTask.taskIdentifier]?.progress
        lock.unlock()
        callback?(min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock()
        guard var transfer = transfers[downloadTask.taskIdentifier] else {
            lock.unlock()
            return
        }
        lock.unlock()

        do {
            guard let response = downloadTask.response else {
                throw LibraryError.message("下载没有响应。")
            }
            try CloudAPI.validate(response)
            if FileManager.default.fileExists(atPath: transfer.staging.path) {
                try? FileManager.default.removeItem(at: transfer.staging)
            }
            try FileManager.default.moveItem(at: location, to: transfer.staging)
            clearResumeData(for: transfer.materialId)
            transfer.result = .success(transfer.staging)
        } catch {
            transfer.result = .failure(error)
        }

        lock.lock()
        transfers[downloadTask.taskIdentifier] = transfer
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let transfer = transfers.removeValue(forKey: task.taskIdentifier)
        if let transfer, taskByMaterial[transfer.materialId]?.taskIdentifier == task.taskIdentifier {
            taskByMaterial.removeValue(forKey: transfer.materialId)
        }
        lock.unlock()

        guard let transfer else { return }

        if let err = error as NSError? {
            if let resumeData = err.userInfo[NSURLSessionDownloadTaskResumeData] as? Data, !resumeData.isEmpty {
                try? resumeData.write(to: resumeFileURL(for: transfer.materialId), options: .atomic)
            }
            if err.domain == NSURLErrorDomain && err.code == NSURLErrorCancelled {
                transfer.continuation.resume(throwing: CancellationError())
            } else {
                transfer.continuation.resume(throwing: err)
            }
            return
        }

        let outcome = transfer.result ?? .failure(LibraryError.message("下载没有生成文件。"))
        transfer.continuation.resume(with: outcome)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest?.url, let target = request.url,
              original.scheme == target.scheme, original.host == target.host, original.port == target.port else {
            completionHandler(nil)
            return
        }
        var next = request
        next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        completionHandler(next)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        let completion = backgroundCompletionHandler
        backgroundCompletionHandler = nil
        lock.unlock()
        if let completion {
            DispatchQueue.main.async { completion() }
        }
    }
}
