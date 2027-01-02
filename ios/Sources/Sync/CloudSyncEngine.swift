import Foundation

/// Represents a true multi-device progress conflict for the same course/section.
struct SyncConflict: Identifiable, Equatable {
    let id: String // materialId:scope
    let fullProgressKey: String
    let materialId: String
    let materialTitle: String
    let remoteDevice: String
    let localProgress: LocalProgress
    let remoteProgress: LocalProgress
}

/// Pure, Foundation-only cross-device snapshot mapper & merger (compatible with Mac & docs/ACCOUNT_SYNC_API.md v1).
enum CloudSyncEngine {
    struct SyncInput {
        var serverKey: String
        var localDevice: String
        var localProgress: [String: LocalProgress]
        var localStats: LocalStudyStats
        var localFavorites: Set<String>
        var localFavoriteTombstones: [String: Double]
        var localExpressions: [SavedExpression]
        var localExpressionTombstones: [String: Double]
        var materialTitles: [String: String]
        var lastSyncedAt: Double
        var hasLocalDirtyChanges: Bool
    }

    struct MergeResult {
        var mergedProgress: [String: LocalProgress]
        var mergedStats: LocalStudyStats
        var mergedFavorites: Set<String>
        var mergedFavoriteTombstones: [String: Double]
        var mergedExpressions: [SavedExpression]
        var mergedExpressionTombstones: [String: Double]
        var conflicts: [SyncConflict]
        var snapshotToPush: LearningProgressSnapshot
    }

    private struct IOSSyncPayload: Codable {
        var version: Int = 1
        var progressByMaterial: [String: LocalProgress]
        var stats: LocalStudyStats
        var favorites: [String]
        var favoriteTombstones: [String: Double]
        var expressions: [SavedExpression]
        var expressionTombstones: [String: Double]
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    static func merge(local: SyncInput, remote: LearningProgressSnapshot?, remoteDevice: String) -> MergeResult {
        let remoteIOS = extractIOSSync(from: remote)

        // 1. Merge Progress (with conflict detection + non-regressing 100LS max counts)
        var mergedProgress = local.localProgress
        var conflicts: [SyncConflict] = []

        // Map local keys "serverKey:materialId:scope" -> "materialId:scope"
        var localByCanonical: [String: (fullKey: String, value: LocalProgress)] = [:]
        for (fullKey, val) in local.localProgress {
            if let canonical = canonicalKey(from: fullKey) {
                localByCanonical[canonical] = (fullKey, val)
            }
        }

        if let remoteMap = remoteIOS?.progressByMaterial {
            for (canonical, remoteVal) in remoteMap {
                let materialId = canonical.split(separator: ":", maxSplits: 1).first.map(String.init) ?? canonical
                let scope = canonical.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? "__full__"
                let fullKey = localByCanonical[canonical]?.fullKey ?? "\(local.serverKey):\(materialId):\(scope)"

                if let localEntry = localByCanonical[canonical] {
                    let localVal = localEntry.value
                    let mergedLaps = mergeMaxDict(localVal.drillLaps, remoteVal.drillLaps)
                    let mergedBlind = max(localVal.blindRounds, remoteVal.blindRounds)

                    let positionDiffers = localVal.track != remoteVal.track
                        || localVal.step != remoteVal.step
                        || localVal.sentence != remoteVal.sentence

                    let bothEditedSinceSync = local.hasLocalDirtyChanges
                        && localVal.updatedAt.timeIntervalSince1970 > local.lastSyncedAt + 1
                        && remoteVal.updatedAt.timeIntervalSince1970 > local.lastSyncedAt + 1
                        && remoteDevice != local.localDevice

                    if positionDiffers && bothEditedSinceSync {
                        // Preserve merged max 100LS counts on both sides and surface explicit choice to user
                        var localSafe = localVal
                        localSafe.drillLaps = mergedLaps
                        localSafe.blindRounds = mergedBlind
                        var remoteSafe = remoteVal
                        remoteSafe.drillLaps = mergedLaps
                        remoteSafe.blindRounds = mergedBlind
                        mergedProgress[fullKey] = localSafe
                        conflicts.append(SyncConflict(
                            id: canonical,
                            fullProgressKey: fullKey,
                            materialId: materialId,
                            materialTitle: local.materialTitles[materialId] ?? materialId,
                            remoteDevice: remoteDevice.isEmpty ? "其他设备" : remoteDevice,
                            localProgress: localSafe,
                            remoteProgress: remoteSafe
                        ))
                    } else {
                        var winner = remoteVal.updatedAt > localVal.updatedAt ? remoteVal : localVal
                        winner.drillLaps = mergedLaps
                        winner.blindRounds = mergedBlind
                        if winner.track == localVal.track && winner.step == localVal.step {
                            winner.sevenLaps = max(localVal.sevenLaps, remoteVal.sevenLaps)
                        }
                        mergedProgress[fullKey] = winner
                    }
                } else {
                    mergedProgress[fullKey] = remoteVal
                }
            }
        }

        // 2. Merge Study Stats (non-regressing max per day + union completed courses)
        var mergedStats = local.localStats
        if let rStats = remoteIOS?.stats {
            mergedStats.dailySeconds = mergeMaxDict(mergedStats.dailySeconds, rStats.dailySeconds)
            mergedStats.dailySentences = mergeMaxDict(mergedStats.dailySentences, rStats.dailySentences)
            var completed = Set(mergedStats.completedCourseIds)
            completed.formUnion(rStats.completedCourseIds)
            mergedStats.completedCourseIds = Array(completed).sorted()
        }

        // 3. Merge Course Favorites + Tombstones
        var mergedFavTombstones = mergeMaxDict(local.localFavoriteTombstones, remoteIOS?.favoriteTombstones ?? [:])
        let cutoff = Date().timeIntervalSince1970 - 30 * 86_400
        mergedFavTombstones = mergedFavTombstones.filter { $0.value >= cutoff }
        var mergedFavorites = local.localFavorites
        if let rFavs = remoteIOS?.favorites {
            mergedFavorites.formUnion(rFavs)
        }
        // Also import starred courses from Mac `courseLibrary.entries` if present
        if let rSnap = remote {
            for cid in extractMacStarredCourses(from: rSnap.courseLibrary) {
                mergedFavorites.insert(cid)
            }
        }
        // Apply tombstones (any id explicitly deleted recently stays removed unless re-added locally without tombstone)
        for (cid, _) in mergedFavTombstones {
            if !local.localFavorites.contains(cid) || local.localFavoriteTombstones[cid] != nil {
                mergedFavorites.remove(cid)
            }
        }

        // 4. Merge Saved Expressions (iOS + remote iOS + Mac vocab/phrases) with tombstone delete propagation
        var mergedExprTombstones = mergeMaxDict(local.localExpressionTombstones, remoteIOS?.expressionTombstones ?? [:])
        mergedExprTombstones = mergedExprTombstones.filter { $0.value >= cutoff }

        var byKey: [String: SavedExpression] = [:]
        func ingest(_ expr: SavedExpression) {
            let key = expr.normalizedKey
            if let deletedAt = mergedExprTombstones[key], deletedAt >= expr.updatedAt.timeIntervalSince1970 {
                return
            }
            if let existing = byKey[key] {
                if expr.updatedAt > existing.updatedAt {
                    byKey[key] = expr
                }
            } else {
                byKey[key] = expr
            }
        }
        for item in local.localExpressions { ingest(item) }
        for item in (remoteIOS?.expressions ?? []) { ingest(item) }
        if let rSnap = remote {
            for item in extractMacExpressions(vocab: rSnap.vocab, phrases: rSnap.phrases) {
                ingest(item)
            }
        }
        let mergedExpressions = byKey.values.sorted { $0.createdAt > $1.createdAt }

        // 5. Build Lossless Outgoing Snapshot (preserving all existing Mac fields!)
        let snapshot = buildSnapshot(
            base: remote,
            device: local.localDevice,
            mergedProgress: mergedProgress,
            mergedStats: mergedStats,
            mergedFavorites: mergedFavorites,
            mergedFavoriteTombstones: mergedFavTombstones,
            mergedExpressions: mergedExpressions,
            mergedExpressionTombstones: mergedExprTombstones
        )

        return MergeResult(
            mergedProgress: mergedProgress,
            mergedStats: mergedStats,
            mergedFavorites: mergedFavorites,
            mergedFavoriteTombstones: mergedFavTombstones,
            mergedExpressions: mergedExpressions,
            mergedExpressionTombstones: mergedExprTombstones,
            conflicts: conflicts,
            snapshotToPush: snapshot
        )
    }

    static func buildSnapshot(
        base: LearningProgressSnapshot?,
        device: String,
        mergedProgress: [String: LocalProgress],
        mergedStats: LocalStudyStats,
        mergedFavorites: Set<String>,
        mergedFavoriteTombstones: [String: Double],
        mergedExpressions: [SavedExpression],
        mergedExpressionTombstones: [String: Double],
        srsPayload: JSONValue? = nil
    ) -> LearningProgressSnapshot {
        var snap = base ?? LearningProgressSnapshot(device: device, platform: "iOS")
        snap.schemaVersion = max(1, snap.schemaVersion)
        snap.device = device
        snap.platform = "iOS"
        snap.updatedAt = Date().timeIntervalSince1970

        var canonicalProgress: [String: LocalProgress] = [:]
        for (fullKey, val) in mergedProgress {
            if let canonical = canonicalKey(from: fullKey) {
                canonicalProgress[canonical] = val
            }
        }

        let iosPayload = IOSSyncPayload(
            progressByMaterial: canonicalProgress,
            stats: mergedStats,
            favorites: Array(mergedFavorites).sorted(),
            favoriteTombstones: mergedFavoriteTombstones,
            expressions: mergedExpressions,
            expressionTombstones: mergedExpressionTombstones
        )

        // Embed `iosSync` inside `progress` object losslessly without disturbing Mac's `last/done/focus/scores`
        var progressObj: [String: JSONValue]
        if case .object(let obj) = snap.progress { progressObj = obj } else { progressObj = [:] }
        if let encoded = try? encoder.encode(iosPayload),
           let jsonVal = try? JSONDecoder().decode(JSONValue.self, from: encoded) {
            progressObj["iosSync"] = jsonVal
        }
        snap.progress = .object(progressObj)

        // Also mirror words into `vocab` and phrases into `phrases` so Mac can consume them
        var vocabObj: [String: JSONValue]
        if case .object(let obj) = snap.vocab { vocabObj = obj } else { vocabObj = [:] }
        for item in mergedExpressions where item.kind == .word {
            let k = item.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if vocabObj[k] == nil {
                vocabObj[k] = .object([
                    "word": .string(item.text),
                    "zh": .string(item.translation ?? ""),
                    "source": .string(item.sourceTitle ?? ""),
                    "addedAt": .number(item.createdAt.timeIntervalSince1970),
                    "updatedAt": .number(item.updatedAt.timeIntervalSince1970)
                ])
            }
        }
        // Remove deleted words from vocabObj when tombstoned
        for (tKey, _) in mergedExpressionTombstones where tKey.hasPrefix("word|") {
            let w = String(tKey.dropFirst("word|".count))
            vocabObj.removeValue(forKey: w)
        }
        snap.vocab = .object(vocabObj)

        if let srsPayload {
            snap.srs = srsPayload
        }

        return snap
    }

    // MARK: - Helpers

    static func canonicalKey(from fullKey: String) -> String? {
        // Format: "<serverKey>:<materialId>:<scope>"
        let parts = fullKey.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { return nil }
        return "\(parts[1]):\(parts[2])"
    }

    private static func mergeMaxDict<T: Comparable>(_ a: [String: T], _ b: [String: T]) -> [String: T] {
        var out = a
        for (k, v) in b {
            if let existing = out[k] {
                out[k] = max(existing, v)
            } else {
                out[k] = v
            }
        }
        return out
    }

    private static func extractIOSSync(from snapshot: LearningProgressSnapshot?) -> IOSSyncPayload? {
        guard let snapshot,
              case .object(let progObj) = snapshot.progress,
              let iosVal = progObj["iosSync"],
              let data = try? JSONEncoder().encode(iosVal) else { return nil }
        return try? decoder.decode(IOSSyncPayload.self, from: data)
    }

    private static func extractMacStarredCourses(from courseLibrary: JSONValue) -> [String] {
        guard case .object(let root) = courseLibrary,
              case .object(let entries) = root["entries"] else { return [] }
        var starred: [String] = []
        for (cid, val) in entries {
            if case .object(let obj) = val, case .bool(true) = obj["starred"] {
                starred.append(cid)
            }
        }
        return starred
    }

    private static func extractMacExpressions(vocab: JSONValue, phrases: JSONValue) -> [SavedExpression] {
        var out: [SavedExpression] = []
        if case .object(let vocabMap) = vocab {
            for (k, val) in vocabMap {
                guard case .object(let obj) = val else { continue }
                let word = stringField(obj["word"]) ?? k
                let zh = stringField(obj["zh"]) ?? stringField(obj["meaning"])
                let src = stringField(obj["source"]) ?? stringField(obj["courseTitle"])
                let ts = numberField(obj["updatedAt"]) ?? numberField(obj["addedAt"]) ?? 0
                let date = ts > 0 ? Date(timeIntervalSince1970: ts > 1e12 ? ts / 1000 : ts) : Date(timeIntervalSince1970: 1)
                if !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out.append(SavedExpression(kind: .word, text: word, translation: zh, sourceTitle: src, createdAt: date, updatedAt: date))
                }
            }
        }
        if case .object(let phraseRoot) = phrases, case .object(let itemsMap) = phraseRoot["items"] {
            for (_, val) in itemsMap {
                guard case .object(let obj) = val else { continue }
                let text = stringField(obj["text"]) ?? stringField(obj["phrase"]) ?? ""
                let zh = stringField(obj["zh"]) ?? stringField(obj["translation"])
                let src = stringField(obj["source"]) ?? stringField(obj["courseTitle"])
                let ts = numberField(obj["updatedAt"]) ?? numberField(obj["addedAt"]) ?? 0
                let date = ts > 0 ? Date(timeIntervalSince1970: ts > 1e12 ? ts / 1000 : ts) : Date(timeIntervalSince1970: 1)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let kind: SavedExpression.Kind = text.split(separator: " ").count >= 6 ? .sentence : .phrase
                    out.append(SavedExpression(kind: kind, text: text, translation: zh, sourceTitle: src, createdAt: date, updatedAt: date))
                }
            }
        }
        return out
    }

    private static func stringField(_ value: JSONValue?) -> String? {
        guard case .string(let s) = value, !s.isEmpty else { return nil }
        return s
    }

    private static func numberField(_ value: JSONValue?) -> Double? {
        guard case .number(let n) = value else { return nil }
        return n
    }
}
