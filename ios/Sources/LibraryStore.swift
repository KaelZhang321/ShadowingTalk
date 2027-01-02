import Foundation
import Combine

struct DailyTrendPoint: Identifiable, Equatable {
    let id: String
    let label: String
    let seconds: Int
    let isToday: Bool
}

struct LocalStudyStats: Codable, Equatable {
    var dailySeconds: [String: Int] = [:]
    var dailySentences: [String: Int] = [:]
    var completedCourseIds: [String] = []

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortWeekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "E"
        return f
    }()

    static func dayKey(_ date: Date = Date()) -> String {
        dayFormatter.string(from: date)
    }

    var todaySeconds: Int { dailySeconds[Self.dayKey()] ?? 0 }
    var todaySentences: Int { dailySentences[Self.dayKey()] ?? 0 }
    var completedCoursesCount: Int { completedCourseIds.count }

    func last7Days() -> [DailyTrendPoint] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { offset -> DailyTrendPoint? in
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dayKey(date)
            let label = offset == 0 ? "今" : Self.shortWeekdayFormatter.string(from: date).replacingOccurrences(of: "周", with: "")
            return DailyTrendPoint(id: key, label: label, seconds: dailySeconds[key] ?? 0, isToday: offset == 0)
        }
    }

    var streakDays: Int {
        let cal = Calendar.current
        var streak = 0
        var cursor = cal.startOfDay(for: Date())
        let todayKey = Self.dayKey(cursor)
        let hasToday = (dailySeconds[todayKey] ?? 0) > 0 || (dailySentences[todayKey] ?? 0) > 0
        if !hasToday {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        while true {
            let key = Self.dayKey(cursor)
            if (dailySeconds[key] ?? 0) > 0 || (dailySentences[key] ?? 0) > 0 {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }
}

@MainActor final class LibraryStore: ObservableObject {
    @Published var address = AccountClient.defaultBaseURL
    @Published var localHTTP = false
    @Published var token = AccountTokenVault.readCloudToken() ?? AccountTokenVault.read() ?? ""
    @Published var materials: [Material] = []
    @Published var offline: [OfflineItem] = []
    @Published var loading = false
    @Published var status = "登录后自动连接"
    @Published var connected = false
    @Published var connectionError: String?
    @Published var error: String?
    @Published var downloads: [String: Double] = [:]
    @Published var verifying: Set<String> = []
    @Published var downloadErrors: [String: String] = [:]
    @Published var progress: [String: LocalProgress] = [:]
    @Published var lastMaterial: Material?
    @Published private(set) var studyStats = LocalStudyStats()
    @Published private(set) var favoriteCourseIds: Set<String> = []
    private var jobs: [String: Task<Void, Never>] = [:]
    private var retryTask: Task<Void, Never>?
    private let root: URL
    private let persistQueue = DispatchQueue(label: "com.shadowingtalk.ios.persist", qos: .utility)
    var serverKey: String { (try? configuration().key) ?? FileIntegrity.key(AccountClient.defaultBaseURL + "/") }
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
            if let data = try? Data(contentsOf: root.appendingPathComponent("study_stats.json")) {
                studyStats = (try? JSONDecoder().decode(LocalStudyStats.self, from: data)) ?? LocalStudyStats()
            }
            if let data = try? Data(contentsOf: root.appendingPathComponent("favorites.json")),
               let ids = try? JSONDecoder().decode([String].self, from: data) {
                favoriteCourseIds = Set(ids)
            }
        } catch { self.error = "本地资料读取失败：\(error.localizedDescription)" }
        if configured {
            Task { @MainActor [weak self] in await self?.refresh() }
        }
    }
    func configuration() throws -> CloudConfiguration {
        try CloudConfiguration(address: address, token: token, allowLocalHTTP: localHTTP)
    }
    /// Automatically binds cloud library access to the logged-in user's per-user token.
    func bindAccountToken(_ cloudToken: String?) {
        let next = (cloudToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        address = AccountClient.defaultBaseURL
        localHTTP = false
        if next == token && (connected || loading || next.isEmpty) {
            return
        }
        for task in jobs.values { task.cancel() }
        jobs = [:]
        retryTask?.cancel()
        retryTask = nil
        downloads = [:]; verifying = []; downloadErrors = [:]
        token = next
        connected = false
        connectionError = nil
        if next.isEmpty {
            materials = []
            status = "登录后自动连接"
        } else {
            status = "正在连接云端课程…"
            Task { @MainActor [weak self] in await self?.refresh() }
        }
    }
    func refresh() async {
        guard !loading else { return }
        guard configured else {
            connected = false
            status = "登录后自动连接"
            return
        }
        loading = true; error = nil; connectionError = nil
        defer { loading = false }
        do {
            let config = try configuration()
            let health = try await CloudAPI.get(CloudHealth.self, configuration: config, path: ["health"])
            guard health.status == "ok", health.version == "1" else { throw LibraryError.message("云端服务版本不兼容。") }
            let result = try await CloudAPI.get(MaterialList.self, configuration: config, path: ["materials"])
            guard config.key == serverKey else { return }
            materials = result.items
            connected = true
            status = "云端课程已连接 · \(result.items.count) 门"
            retryTask?.cancel()
            retryTask = nil
        } catch {
            connected = false
            connectionError = error.localizedDescription
            status = "云端连接重试中 · 离线课程仍可用"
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
            downloadErrors[material.id] = configured ? "云端连接中，会自动重试；离线课程仍可使用。" : "请先登录账号后再下载课程。"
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
    func isFavorite(_ materialId: String) -> Bool {
        favoriteCourseIds.contains(materialId)
    }
    func toggleFavorite(_ materialId: String) {
        if favoriteCourseIds.contains(materialId) {
            favoriteCourseIds.remove(materialId)
        } else {
            favoriteCourseIds.insert(materialId)
        }
        persistAsync(Array(favoriteCourseIds), "favorites.json")
    }
    func saveProgress(_ value: LocalProgress, material: Material, scope: String) {
        progress[progressKey(material, scope: scope)] = value
        lastMaterial = material
        let progressSnapshot = progress
        let lastSnapshot = OfflineItem(material: material, serverKey: serverKey, relativeFile: "", downloadedAt: Date())
        persistAsync(progressSnapshot, "progress.json")
        persistAsync(lastSnapshot, "last.json")
    }
    func recordPractice(seconds: Int = 0, sentences: Int = 0, completedMaterialId: String? = nil) {
        let key = LocalStudyStats.dayKey()
        if seconds > 0 {
            studyStats.dailySeconds[key, default: 0] += seconds
        }
        if sentences > 0 {
            studyStats.dailySentences[key, default: 0] += sentences
        }
        if let completedMaterialId, !studyStats.completedCourseIds.contains(completedMaterialId) {
            studyStats.completedCourseIds.append(completedMaterialId)
        }
        persistAsync(studyStats, "study_stats.json")
    }
    private func persistAsync<T: Encodable & Sendable>(_ value: T, _ name: String) {
        let target = root.appendingPathComponent(name)
        persistQueue.async {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
    private func persist<T: Encodable>(_ value: T, _ name: String) throws {
        let data = try JSONEncoder().encode(value)
        try data.write(to: root.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
