import Combine
import Foundation
import UIKit

/// Coordinates automatic & manual bidirectional cloud sync between iOS, Server, and Mac.
@MainActor
final class CloudSyncManager: ObservableObject {
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncedRevision: Int
    @Published private(set) var lastSyncedAt: Double
    @Published private(set) var lastRemoteDevice: String
    @Published private(set) var hasPendingLocalChanges: Bool
    @Published private(set) var lastError: String?
    @Published private(set) var conflicts: [SyncConflict] = []

    private weak var account: AccountSession?
    private weak var store: LibraryStore?
    private weak var saved: SavedExpressionStore?
    private var srsPullHandler: ((JSONValue) -> Void)?
    private var srsBuildHandler: (() -> JSONValue)?

    private var lastBaseSnapshot: LearningProgressSnapshot?
    private var debounceTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var isApplyingRemote = false

    private let defaults = UserDefaults.standard
    private let revKey = "cloudsync.revision"
    private let tsKey = "cloudsync.lastSyncedAt"
    private let devKey = "cloudsync.lastRemoteDevice"
    private let dirtyKey = "cloudsync.dirty"

    init() {
        lastSyncedRevision = defaults.integer(forKey: revKey)
        lastSyncedAt = defaults.double(forKey: tsKey)
        lastRemoteDevice = defaults.string(forKey: devKey) ?? ""
        hasPendingLocalChanges = defaults.bool(forKey: dirtyKey)
    }

    var linkageStatus: LinkageStatus {
        guard account?.isLoggedIn == true else { return .localOnly }
        if let first = conflicts.first {
            return .conflict(macSentence: first.remoteProgress.sentence + 1, localSentence: first.localProgress.sentence + 1)
        }
        if isSyncing { return .syncing }
        if lastError != nil && hasPendingLocalChanges { return .offline(pending: 1) }
        if hasPendingLocalChanges { return .pending(1) }
        if lastSyncedAt > 0 {
            let mins = max(0, Int((Date().timeIntervalSince1970 - lastSyncedAt) / 60))
            let name = lastRemoteDevice.isEmpty ? "云端账号" : lastRemoteDevice
            return .synced(deviceName: name, minutesAgo: mins)
        }
        return .localOnly
    }

    func attach(
        account: AccountSession,
        store: LibraryStore,
        saved: SavedExpressionStore,
        onPullSRS: ((JSONValue) -> Void)? = nil,
        onBuildSRS: (() -> JSONValue)? = nil
    ) {
        self.account = account
        self.store = store
        self.saved = saved
        self.srsPullHandler = onPullSRS
        self.srsBuildHandler = onBuildSRS
        store.onMutation = { [weak self] in self?.markLocalDirtyAndScheduleSync() }
        saved.onMutation = { [weak self] in self?.markLocalDirtyAndScheduleSync() }
    }

    func markLocalDirtyAndScheduleSync() {
        guard !isApplyingRemote else { return }
        hasPendingLocalChanges = true
        defaults.set(true, forKey: dirtyKey)
        guard account?.isLoggedIn == true else { return }
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.syncNow(trigger: "auto")
        }
    }

    func resetForLogout() {
        debounceTask?.cancel(); debounceTask = nil
        retryTask?.cancel(); retryTask = nil
        conflicts = []
        lastError = nil
        lastBaseSnapshot = nil
        lastSyncedRevision = 0
        lastSyncedAt = 0
        lastRemoteDevice = ""
        hasPendingLocalChanges = false
        defaults.removeObject(forKey: revKey)
        defaults.removeObject(forKey: tsKey)
        defaults.removeObject(forKey: devKey)
        defaults.removeObject(forKey: dirtyKey)
    }

    func syncNow(forcePush: Bool = false, trigger: String = "manual") async {
        guard !isSyncing else { return }
        guard let account, let token = account.token, !token.isEmpty,
              let store, let saved else { return }

        isSyncing = true
        lastError = nil
        retryTask?.cancel(); retryTask = nil
        defer { isSyncing = false }

        let client = AccountClient(baseURL: account.baseURL)
        do {
            // 1. Pull latest snapshot from cloud
            let pull = try await client.pullProgress(token: token)
            if let remoteSnap = pull.payload {
                lastBaseSnapshot = remoteSnap
                srsPullHandler?(remoteSnap.srs)
            }
            let remoteDeviceLabel = [pull.device, pull.platform]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")

            // 2. Merge remote + local losslessly
            var titles: [String: String] = [:]
            for m in store.materials { titles[m.id] = m.title }
            for o in store.visibleOffline { titles[o.material.id] = o.material.title }

            let input = CloudSyncEngine.SyncInput(
                serverKey: store.serverKey,
                localDevice: UIDevice.current.name,
                localProgress: store.progress,
                localStats: store.studyStats,
                localFavorites: store.favoriteCourseIds,
                localFavoriteTombstones: store.favoriteTombstones,
                localExpressions: saved.items,
                localExpressionTombstones: saved.deletedTombstones,
                materialTitles: titles,
                lastSyncedAt: lastSyncedAt,
                hasLocalDirtyChanges: hasPendingLocalChanges
            )
            let merged = CloudSyncEngine.merge(local: input, remote: pull.payload, remoteDevice: remoteDeviceLabel)

            // Apply merged state locally without re-triggering dirty mark
            isApplyingRemote = true
            store.applySyncedState(
                mergedProgress: merged.mergedProgress,
                mergedStats: merged.mergedStats,
                mergedFavorites: merged.mergedFavorites,
                mergedFavoriteTombstones: merged.mergedFavoriteTombstones
            )
            saved.applySynced(items: merged.mergedExpressions, tombstones: merged.mergedExpressionTombstones)
            isApplyingRemote = false
            conflicts = merged.conflicts

            // 3. Push if we have local edits, server has no data yet, or forced (skip push while unresolved conflicts exist unless forced)
            let shouldPush = forcePush || hasPendingLocalChanges || !pull.hasData
            if shouldPush && (conflicts.isEmpty || forcePush) {
                var outgoing = merged.snapshotToPush
                if let srsPayload = srsBuildHandler?() {
                    outgoing.srs = srsPayload
                }
                let push = try await client.pushProgress(token: token, snapshot: outgoing, force: forcePush)
                if push.accepted {
                    lastBaseSnapshot = outgoing
                    markSynced(revision: push.revision, updatedAt: push.updatedAt, remoteDevice: remoteDeviceLabel)
                } else {
                    // Server had newer timestamp; pull once more and force-push merged result
                    let retryPull = try await client.pullProgress(token: token)
                    if let newerRemote = retryPull.payload {
                        lastBaseSnapshot = newerRemote
                        srsPullHandler?(newerRemote.srs)
                    }
                    var reMerged = CloudSyncEngine.merge(local: input, remote: retryPull.payload, remoteDevice: remoteDeviceLabel).snapshotToPush
                    if let srsPayload = srsBuildHandler?() { reMerged.srs = srsPayload }
                    let retryPush = try await client.pushProgress(token: token, snapshot: reMerged, force: true)
                    lastBaseSnapshot = reMerged
                    markSynced(revision: retryPush.revision, updatedAt: retryPush.updatedAt, remoteDevice: remoteDeviceLabel)
                }
            } else {
                markSynced(revision: pull.revision, updatedAt: max(pull.updatedAt, Date().timeIntervalSince1970), remoteDevice: remoteDeviceLabel, clearDirty: conflicts.isEmpty)
            }
        } catch {
            lastError = error.localizedDescription
            if hasPendingLocalChanges {
                scheduleRetry()
            }
        }
    }

    func resolveConflict(_ conflict: SyncConflict, useRemote: Bool) {
        guard let store else { return }
        var updated = store.progress
        var chosen = useRemote ? conflict.remoteProgress : conflict.localProgress
        chosen.updatedAt = Date()
        updated[conflict.fullProgressKey] = chosen
        isApplyingRemote = true
        store.applySyncedState(
            mergedProgress: updated,
            mergedStats: store.studyStats,
            mergedFavorites: store.favoriteCourseIds,
            mergedFavoriteTombstones: store.favoriteTombstones
        )
        isApplyingRemote = false
        conflicts.removeAll { $0.id == conflict.id }
        hasPendingLocalChanges = true
        defaults.set(true, forKey: dirtyKey)
        Haptics.selection()
        Task { await syncNow(forcePush: true, trigger: "conflict-resolved") }
    }

    private func markSynced(revision: Int, updatedAt: Double, remoteDevice: String, clearDirty: Bool = true) {
        lastSyncedRevision = revision
        lastSyncedAt = updatedAt > 0 ? updatedAt : Date().timeIntervalSince1970
        if !remoteDevice.isEmpty { lastRemoteDevice = remoteDevice }
        if clearDirty {
            hasPendingLocalChanges = false
            defaults.set(false, forKey: dirtyKey)
        }
        defaults.set(lastSyncedRevision, forKey: revKey)
        defaults.set(lastSyncedAt, forKey: tsKey)
        defaults.set(lastRemoteDevice, forKey: devKey)
    }

    private func scheduleRetry() {
        guard retryTask == nil else { return }
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.retryTask = nil
            await self.syncNow(trigger: "retry")
        }
    }
}
