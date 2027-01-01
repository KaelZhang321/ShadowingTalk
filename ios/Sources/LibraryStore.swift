import Foundation
import Combine

@MainActor final class LibraryStore: ObservableObject {
    @Published var address = UserDefaults.standard.string(forKey: "cloud.address") ?? ""
    @Published var localHTTP = UserDefaults.standard.bool(forKey: "cloud.localHTTP")
    @Published var token = TokenVault.read()
    @Published var materials: [Material] = []
    @Published var offline: [OfflineItem] = []
    @Published var loading = false
    @Published var status = "尚未连接"
    @Published var connected = false
    @Published var connectionError: String?
    @Published var error: String?
    @Published var downloads: [String: Double] = [:]
    @Published var verifying: Set<String> = []
    @Published var downloadErrors: [String: String] = [:]
    @Published var progress: [String: LocalProgress] = [:]
    @Published var lastMaterial: Material?
    private var savedToken = TokenVault.read()
    private var jobs: [String: Task<Void, Never>] = [:]
    private var retryTask: Task<Void, Never>?
    private let root: URL
    var serverKey: String { (try? configuration().key) ?? "unconfigured" }
    var visibleOffline: [OfflineItem] {
        offline.filter { $0.serverKey == serverKey }.sorted { $0.downloadedAt > $1.downloadedAt }
    }
    var visibleOfflineBytes: Int64 { visibleOffline.reduce(0) { $0 + ($1.material.media?.bytes ?? 0) } }
    var configured: Bool { (try? configuration()) != nil }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("ShadowingTalk", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var directory = root; try directory.setResourceValues(values)
            if let data = try? Data(contentsOf: root.appendingPathComponent("offline.json")) {
                offline = try JSONDecoder().decode([OfflineItem].self, from: data)
            }
            if let data = try? Data(contentsOf: root.appendingPathComponent("progress.json")) {
                progress = try JSONDecoder().decode([String: LocalProgress].self, from: data)
            }
            if let data = try? Data(contentsOf: root.appendingPathComponent("last.json")) {
                let last = try JSONDecoder().decode(OfflineItem.self, from: data)
                if last.serverKey == serverKey || last.material.isDemo { lastMaterial = last.material }
            }
        } catch { self.error = "本地资料读取失败：\(error.localizedDescription)" }
        if configured {
            Task { @MainActor [weak self] in await self?.refresh() }
        }
    }
    func configuration() throws -> CloudConfiguration {
        try CloudConfiguration(address: address, token: token, allowLocalHTTP: localHTTP)
    }
    func saveConnection() throws {
        _ = try configuration()
        let old = UserDefaults.standard.string(forKey: "cloud.address") ?? ""
        try TokenVault.save(token)
        UserDefaults.standard.set(address, forKey: "cloud.address")
        UserDefaults.standard.set(localHTTP, forKey: "cloud.localHTTP")
        if old != address || savedToken != token {
            for task in jobs.values { task.cancel() }
            materials = []; lastMaterial = nil
            downloads = [:]; verifying = []; downloadErrors = [:]
            connected = false; connectionError = nil
            status = "配置已更换，请重新连接"
        }
        savedToken = token
        retryTask?.cancel()
        retryTask = nil
        if configured {
            Task { @MainActor [weak self] in await self?.refresh() }
        }
    }
    func refresh() async {
        guard !loading else { return }
        loading = true; error = nil; connectionError = nil
        defer { loading = false }
        do {
            let config = try configuration()
            let health = try await CloudAPI.get(CloudHealth.self, configuration: config, path: ["health"])
            guard health.status == "ok", health.version == "1" else { throw LibraryError.message("服务不是兼容的 Cloud v1。") }
            let result = try await CloudAPI.get(MaterialList.self, configuration: config, path: ["materials"])
            guard config.key == serverKey else { return }
            materials = result.items
            connected = true
            status = "已连接私人资料库 · \(result.items.count) 门"
            retryTask?.cancel()
            retryTask = nil
        } catch {
            connected = false
            connectionError = error.localizedDescription
            self.error = error.localizedDescription
            status = "连接失败 · 离线资料仍可使用"
            scheduleRetry()
        }
    }
    private func scheduleRetry() {
        guard configured, retryTask == nil else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            await self.refresh()
        }
    }

    func snapshot(for material: Material) -> OfflineItem? {
        visibleOffline.first { $0.material.id == material.id }
    }
    func availability(for material: Material) -> OfflineAvailability {
        if material.isDemo || material.media == nil { return .textOnly }
        if localURL(for: material) != nil { return .ready }
        if let snapshot = snapshot(for: material) { return .stale(offlineVersion: snapshot.material.version) }
        return .notDownloaded
    }
    func downloadPhase(for id: String) -> DownloadPhase? {
        if let progress = downloads[id] { return .downloading(progress) }
        if verifying.contains(id) { return .verifying }
        if let message = downloadErrors[id] { return .failed(message) }
        return nil
    }
    func localURL(for material: Material) -> URL? {
        guard let item = visibleOffline.first(where: { $0.material.id == material.id && $0.material.version == material.version && $0.material.media == material.media }),
              item.relativeFile == URL(fileURLWithPath: item.relativeFile).lastPathComponent else { return nil }
        let file = root.appendingPathComponent(item.relativeFile)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    func download(_ material: Material) {
        guard connected else {
            downloadErrors[material.id] = "正在连接私人资料库，会自动重试；本机资料仍可使用。"
            return
        }
        guard jobs[material.id] == nil else { return }
        let id = material.id
        downloadErrors[id] = nil
        jobs[id] = Task { [weak self] in
            guard let self else { return }
            var staging: URL?
            defer {
                if let staging { try? FileManager.default.removeItem(at: staging) }
                self.verifying.remove(id); self.downloads[id] = nil; self.jobs[id] = nil
            }
            do {
                let config = try self.configuration()
                let fresh = try await CloudAPI.get(Material.self, configuration: config, path: ["materials", id])
                guard fresh.id == id, let media = fresh.media else { throw LibraryError.message("媒体尚未上传完成。") }
                let file = self.root.appendingPathComponent(UUID().uuidString + ".part")
                staging = file
                self.downloads[id] = 0
                let downloader = ForegroundDownload(staging: file) { fraction in
                    Task { @MainActor in self.downloads[id] = fraction }
                }
                var request = config.request(["materials", id, "media"])
                request.setValue("*/*", forHTTPHeaderField: "Accept")
                let downloaded = try await downloader.start(request: request)
                try Task.checkCancellation()
                self.downloads[id] = nil
                self.verifying.insert(id)
                try await Task.detached { try FileIntegrity.verify(downloaded, media: media) }.value
                try Task.checkCancellation()
                guard config.key == self.serverKey else { throw LibraryError.message("服务已更换，下载已丢弃。") }
                let ext = ["video/mp4": "mp4", "audio/mp4": "m4a", "audio/mpeg": "mp3", "audio/wav": "wav"][media.contentType] ?? "media"
                let filename = UUID().uuidString + "." + ext
                let destination = self.root.appendingPathComponent(filename)
                try FileManager.default.moveItem(at: downloaded, to: destination)
                let old = self.offline
                self.offline.removeAll { $0.serverKey == config.key && $0.material.id == id }
                self.offline.append(OfflineItem(material: fresh, serverKey: config.key, relativeFile: filename, downloadedAt: Date()))
                do { try self.persist(self.offline, "offline.json") }
                catch { self.offline = old; try? FileManager.default.removeItem(at: destination); throw error }
                for item in old where item.serverKey == config.key && item.material.id == id {
                    try? FileManager.default.removeItem(at: self.root.appendingPathComponent(item.relativeFile))
                }
                self.downloadErrors[id] = nil
                self.status = "下载完成，已通过长度与 SHA-256 校验"
            } catch is CancellationError { self.status = "下载已取消" }
            catch { self.downloadErrors[id] = error.localizedDescription }
        }
    }
    func cancelDownload(_ id: String) { jobs[id]?.cancel() }
    func remove(_ item: OfflineItem) {
        do {
            let remaining = offline.filter { $0.id != item.id }
            try persist(remaining, "offline.json")
            offline = remaining
            downloadErrors[item.material.id] = nil
            guard item.relativeFile == URL(fileURLWithPath: item.relativeFile).lastPathComponent else { return }
            try FileManager.default.removeItem(at: root.appendingPathComponent(item.relativeFile))
        } catch { self.error = "清理本机文件失败：\(error.localizedDescription)" }
    }
    func preferredTrack(for material: Material) -> LearningTrack? {
        progress.filter { $0.key.contains(":" + material.id + ":") }
            .values.sorted { $0.updatedAt > $1.updatedAt }.first?.track
    }
    func progressKey(_ material: Material, scope: String) -> String {
        (material.isDemo ? "demo" : serverKey) + ":" + material.id + ":" + scope
    }
    func saveProgress(_ value: LocalProgress, material: Material, scope: String) {
        progress[progressKey(material, scope: scope)] = value
        lastMaterial = material
        do {
            try persist(progress, "progress.json")
            try persist(OfflineItem(material: material, serverKey: serverKey, relativeFile: "", downloadedAt: Date()), "last.json")
        } catch { self.error = "学习位置未保存：\(error.localizedDescription)" }
    }
    private func persist<T: Encodable>(_ value: T, _ name: String) throws {
        let data = try JSONEncoder().encode(value)
        try data.write(to: root.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
