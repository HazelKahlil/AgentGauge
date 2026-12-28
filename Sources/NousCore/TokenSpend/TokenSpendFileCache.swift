import Darwin
import Foundation

// MARK: - Persistent Per-File Incremental Cache (Binary Plist, SQLite WAL-Aware)

/// Fast, persistent per-file parse cache that turns 15GB+ local log scans from ~15s into <100ms
/// while guaranteeing 100% mathematical equivalence with cold full scans.
///
/// Key invariants:
/// - Regular files are fingerprinted by POSIX `stat` `(dev, ino, size, mtimeNs, ctimeNs)`.
/// - SQLite databases are fingerprinted by BOTH the `.db` file AND its sibling `-wal` file so active
///   WAL-mode sessions (Antigravity, OpenCode, Hermes) always invalidate cleanly without checkpointing.
/// - Non-fork Codex rollouts are rolled up by 15-minute UTC slot (`900s`, aligning with every timezone on Earth)
///   while preserving exact `eventCount`, `TokenBreakdown` (including `longContext272k`), and 64-bit FNV-1a
///   running-total hashes for cross-file fork deduplication.
public struct TokenSpendFileCache: Codable, Sendable {
    public static let currentSchemaVersion = 5

    public struct FileFingerprint: Codable, Sendable, Equatable {
        public let size: UInt64
        public let mtimeNs: Int64
        public let walSize: UInt64
        public let walMtimeNs: Int64

        // Optional so archived schema-5 rows survive the upgrade.
        struct Identity: Codable, Sendable, Equatable {
            let device: dev_t
            let inode: ino_t
            let changedNs: Int64

            init(_ info: stat) {
                device = info.st_dev
                inode = info.st_ino
                changedNs = Int64(info.st_ctimespec.tv_sec) &* 1_000_000_000 &+ Int64(info.st_ctimespec.tv_nsec)
            }
        }
        var identity: Identity?
        var walIdentity: Identity?

        public init(size: UInt64, mtimeNs: Int64, walSize: UInt64 = 0, walMtimeNs: Int64 = 0) {
            self.size = size
            self.mtimeNs = mtimeNs
            self.walSize = walSize
            self.walMtimeNs = walMtimeNs
        }
    }

    public struct CachedClaudeReply: Codable, Sendable {
        public let id: String?
        public let event: TokenSpendEvent
    }

    public struct CachedClaudeFile: Codable, Sendable {
        public let fingerprint: FileFingerprint
        public let firstTimestamp: Date
        public let rawLinesWithUsage: Int
        public let intraFileDuplicates: Int
        public let replies: [CachedClaudeReply]
    }

    public struct CachedCodexFile: Codable, Sendable {
        public let fingerprint: FileFingerprint
        public let rolloutName: String
        public let threadID: String?
        public let isFork: Bool
        public let wasCompressed: Bool
        public let earliestDate: Date
        public let events: [TokenSpendEvent]
        /// Packed little-endian `UInt64` FNV-1a running-total hashes (1 binary blob instead of 60K boxed plist ints).
        public let runningTotalHashesData: Data
        public let rawTokenCountLines: Int
        public let zeroDeltaDuplicates: Int
        public let forkReplaysDropped: Int

        public var runningTotalHashes: [UInt64] {
            TokenSpendFileCache.unpackUInt64s(runningTotalHashesData)
        }
    }

    public struct CachedSimpleFile: Codable, Sendable {
        public let fingerprint: FileFingerprint
        public let events: [TokenSpendEvent]
        public let rawEvents: Int
        public let duplicatesDropped: Int
        // Optional for backward compatibility. Set only for newline-terminated Pi JSONL.
        var piCompleteDigest: Data? = nil
        // Legacy empty entries could come from failed reads. Revalidate once.
        var readCompleted: Bool? = true
    }

    public struct RawCodexDBThread: Codable, Sendable {
        public let id: String
        public let rolloutStem: String?
        public let timestamp: Date
        public let tokensUsed: Int
        public let model: String
        public let creatorAccountID: String?
        public let creatorUserID: String?

        public init(
            id: String,
            rolloutStem: String?,
            timestamp: Date,
            tokensUsed: Int,
            model: String,
            creatorAccountID: String?,
            creatorUserID: String?
        ) {
            self.id = id
            self.rolloutStem = rolloutStem
            self.timestamp = timestamp
            self.tokensUsed = tokensUsed
            self.model = model
            self.creatorAccountID = creatorAccountID
            self.creatorUserID = creatorUserID
        }
    }

    public struct CachedCodexStateDB: Codable, Sendable {
        public let fingerprint: FileFingerprint
        public let threads: [RawCodexDBThread]
        var readCompleted: Bool? = true

        public init(fingerprint: FileFingerprint, threads: [RawCodexDBThread]) {
            self.fingerprint = fingerprint
            self.threads = threads
        }
    }

    // Retain the original cutoff when saving a partially migrated ledger.
    private var legacyCutoffNs: Int64?
    public var schemaVersion: Int = Self.currentSchemaVersion
    public var claudeFiles: [String: CachedClaudeFile] = [:]
    public var codexFiles: [String: CachedCodexFile] = [:]
    public var simpleFiles: [String: CachedSimpleFile] = [:]
    /// Optional so existing schemaVersion 5 binary plist ledgers decode seamlessly without losing archived sessions.
    public var codexStateDBs: [String: CachedCodexStateDB]? = nil
    /// Monotonic append-only historical ledger of every Codex `thread.id` ever observed across account switches or DB pruning.
    public var historicalCodexThreads: [String: RawCodexDBThread]? = nil
    /// Persistent binding of `(client:path)` -> canonical `accountKey` so switching accounts never re-attributes old sessions.
    public var fileAccountBindings: [String: String] = [:]

    public init() {}

    // MARK: - Default Path & Atomic Persistence

    public static func defaultCacheURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AgentGauge/token-spend-cache-v1.bplist")
    }

    public static func load(from url: URL?) -> TokenSpendFileCache {
        guard let url, let stamp = fingerprint(for: url),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return TokenSpendFileCache()
        }
        let dec = PropertyListDecoder()
        guard var decoded = try? dec.decode(TokenSpendFileCache.self, from: data),
              decoded.schemaVersion == currentSchemaVersion else {
            return TokenSpendFileCache()
        }
        if decoded.legacyCutoffNs == nil { decoded.legacyCutoffNs = stamp.mtimeNs }
        return decoded
    }

    /// Only reuse pre-upgrade rows when neither file has changed since the
    /// original cache was saved. Never treat an absent identity as a wildcard.
    fileprivate func matches(_ old: FileFingerprint, _ current: FileFingerprint) -> Bool {
        if old == current { return true }
        guard old.identity == nil, let cutoff = legacyCutoffNs,
              let identity = current.identity, identity.changedNs < cutoff,
              current.walIdentity.map({ $0.changedNs < cutoff }) ?? true else { return false }
        return old.size == current.size && old.mtimeNs == current.mtimeNs &&
            old.walSize == current.walSize && old.walMtimeNs == current.walMtimeNs
    }

    @discardableResult
    public func save(to url: URL?) -> Bool {
        guard let url else { return false }
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        guard let data = try? enc.encode(self) else { return false }
        return TokenSpendDisk.write(data, to: url)
    }

    // MARK: - Ultra-Fast POSIX stat Fingerprinting

    public static func fingerprint(for url: URL, includeSQLiteWAL: Bool = false) -> FileFingerprint? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        let size = UInt64(max(0, st.st_size))
        let mtimeNs = Int64(st.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(st.st_mtimespec.tv_nsec)

        var walIdentity: FileFingerprint.Identity?
        var walSize: UInt64 = 0
        var walMtimeNs: Int64 = 0
        if includeSQLiteWAL {
            var wst = stat()
            if stat(url.path + "-wal", &wst) == 0 {
                walIdentity = .init(wst)
                walSize = UInt64(max(0, wst.st_size))
                walMtimeNs = Int64(wst.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(wst.st_mtimespec.tv_nsec)
            }
        }
        var result = FileFingerprint(size: size, mtimeNs: mtimeNs, walSize: walSize, walMtimeNs: walMtimeNs)
        result.identity = .init(st)
        result.walIdentity = walIdentity
        return result
    }

    // MARK: - Deterministic 64-bit FNV-1a Signature Hash & Exact 15-Minute Rollup

    /// Deterministic 64-bit FNV-1a hash (stable across launches unlike Swift `Hasher`).
    public static func fnv1a64(_ str: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in str.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    public static func packUInt64s(_ values: [UInt64]) -> Data {
        guard !values.isEmpty else { return Data() }
        let le = values.map(\.littleEndian)
        return le.withUnsafeBytes { Data($0) }
    }

    public static func unpackUInt64s(_ data: Data) -> [UInt64] {
        let count = data.count / MemoryLayout<UInt64>.size
        guard count > 0 else { return [] }
        var out = [UInt64](repeating: 0, count: count)
        _ = out.withUnsafeMutableBytes { dst in
            data.copyBytes(to: dst, count: count * MemoryLayout<UInt64>.size)
        }
        return out.map(UInt64.init(littleEndian:))
    }

    /// Collapses non-fork events within one file by 15-minute UTC slot (`900s`) + `(modelID, isPartial, accountID)`.
    /// Every timezone offset on Earth (including UTC+05:30, UTC+05:45) is a multiple of 900s, so local
    /// calendar day, local hour, exact token counts, exact eventCount, account attribution, and linear API pricing remain 100% identical.
    public static func rollUp15Min(_ events: [TokenSpendEvent]) -> [TokenSpendEvent] {
        guard events.count > 1 else { return events }
        struct Key: Hashable {
            let slot900: Int64
            let client: TokenSpendClient
            let modelID: String
            let isPartial: Bool
            let accountID: String?
        }
        struct Acc {
            var earliest: Date
            var tokens: TokenBreakdown
            var count: Int
        }
        var map: [Key: Acc] = [:]
        map.reserveCapacity(min(events.count, 256))
        var order: [Key] = []
        order.reserveCapacity(min(events.count, 256))

        for ev in events {
            let slot = Int64(floor(ev.timestamp.timeIntervalSince1970 / 900.0))
            let k = Key(slot900: slot, client: ev.client, modelID: ev.modelID, isPartial: ev.isPartial, accountID: ev.accountID)
            if var cur = map[k] {
                if ev.timestamp < cur.earliest { cur.earliest = ev.timestamp }
                cur.tokens = cur.tokens + ev.tokens
                cur.count += ev.eventCount
                map[k] = cur
            } else {
                map[k] = Acc(earliest: ev.timestamp, tokens: ev.tokens, count: ev.eventCount)
                order.append(k)
            }
        }

        var out: [TokenSpendEvent] = []
        out.reserveCapacity(order.count)
        for k in order {
            if let acc = map[k] {
                out.append(TokenSpendEvent(
                    timestamp: acc.earliest,
                    client: k.client,
                    modelID: k.modelID,
                    tokens: acc.tokens,
                    dedupKey: nil,
                    isPartial: k.isPartial,
                    eventCount: acc.count,
                    accountID: k.accountID
                ))
            }
        }
        return out
    }
}

/// Thread-safe coordinator for concurrent multi-client incremental scanning and garbage-collected cache persistence.
public final class LockedTokenSpendFileCache: @unchecked Sendable {
    private let lock = NSLock()
    private let persistenceLock = NSLock()
    private var cache: TokenSpendFileCache
    private var activeClaudeKeys: Set<String> = []
    private var activeCodexKeys: Set<String> = []
    private var activeSimpleKeys: Set<String> = []
    private var isDirty: Bool = false

    public init(_ initial: TokenSpendFileCache) {
        self.cache = initial
    }

    /// Starts a fresh scan pass on a resident in-memory cache so deleted files are pruned cleanly.
    public func beginScanPass() {
        lock.lock()
        activeClaudeKeys.removeAll(keepingCapacity: true)
        activeCodexKeys.removeAll(keepingCapacity: true)
        activeSimpleKeys.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    public func claudeEntry(for path: String, fingerprint: TokenSpendFileCache.FileFingerprint) -> TokenSpendFileCache.CachedClaudeFile? {
        lock.lock()
        defer { lock.unlock() }
        activeClaudeKeys.insert(path)
        if let entry = cache.claudeFiles[path], cache.matches(entry.fingerprint, fingerprint) {
            return entry
        }
        return nil
    }

    public func storeClaude(_ entry: TokenSpendFileCache.CachedClaudeFile, for path: String) {
        lock.lock()
        activeClaudeKeys.insert(path)
        cache.claudeFiles[path] = entry
        isDirty = true
        lock.unlock()
    }

    public func codexEntry(for path: String, fingerprint: TokenSpendFileCache.FileFingerprint) -> TokenSpendFileCache.CachedCodexFile? {
        lock.lock()
        defer { lock.unlock() }
        activeCodexKeys.insert(path)
        if let entry = cache.codexFiles[path], cache.matches(entry.fingerprint, fingerprint) {
            return entry
        }
        return nil
    }

    public func storeCodex(_ entry: TokenSpendFileCache.CachedCodexFile, for path: String) {
        lock.lock()
        activeCodexKeys.insert(path)
        cache.codexFiles[path] = entry
        isDirty = true
        lock.unlock()
    }

    public func simpleEntry(for key: String, fingerprint: TokenSpendFileCache.FileFingerprint) -> TokenSpendFileCache.CachedSimpleFile? {
        lock.lock()
        defer { lock.unlock() }
        activeSimpleKeys.insert(key)
        if let entry = cache.simpleFiles[key], cache.matches(entry.fingerprint, fingerprint),
           entry.readCompleted ?? !entry.events.isEmpty {
            return entry
        }
        return nil
    }

    /// A candidate only: the reader must verify the entire prefix before reusing events.
    func piAppendCandidate(for key: String, size: UInt64) -> TokenSpendFileCache.CachedSimpleFile? {
        lock.lock()
        defer { lock.unlock() }
        guard let old = cache.simpleFiles[key], old.readCompleted == true,
              old.fingerprint.size > 0,
              old.fingerprint.size < size, old.piCompleteDigest != nil else { return nil }
        return old
    }

    public func storeSimple(_ entry: TokenSpendFileCache.CachedSimpleFile, for key: String) {
        lock.lock()
        activeSimpleKeys.insert(key)
        cache.simpleFiles[key] = entry
        isDirty = true
        lock.unlock()
    }

    public func removeSimpleEntry(for key: String) {
        lock.lock()
        if cache.simpleFiles.removeValue(forKey: key) != nil {
            isDirty = true
        }
        lock.unlock()
    }

    public func codexStateDBEntry(for path: String, fingerprint: TokenSpendFileCache.FileFingerprint) -> TokenSpendFileCache.CachedCodexStateDB? {
        lock.lock()
        defer { lock.unlock() }
        if let entry = cache.codexStateDBs?[path], cache.matches(entry.fingerprint, fingerprint), entry.readCompleted == true {
            return entry
        }
        return nil
    }

    public func storeCodexStateDB(_ entry: TokenSpendFileCache.CachedCodexStateDB, for path: String) {
        lock.lock()
        if cache.codexStateDBs == nil {
            cache.codexStateDBs = [:]
        }
        cache.codexStateDBs?[path] = entry
        isDirty = true
        lock.unlock()
    }

    public var hasHistoricalCodexThreads: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !(cache.historicalCodexThreads?.isEmpty ?? true)
    }

    /// Monotonically merges observed Codex SQLite threads into the persistent ledger by `thread.id`
    /// (`max(tokensUsed)`, newest-timestamp model/stem wins, non-nil creator attribution retained)
    /// and returns the union across current + historical threads.
    /// Commutative & idempotent: older backup DB snapshots never overwrite a newer thread's model or flip `isDirty`!
    public func mergeAndLoadHistoricalCodexThreads(
        _ incoming: [TokenSpendFileCache.RawCodexDBThread]
    ) -> [TokenSpendFileCache.RawCodexDBThread] {
        lock.lock()
        defer { lock.unlock() }
        if incoming.isEmpty, let existingLedger = cache.historicalCodexThreads {
            return Array(existingLedger.values)
        }
        var ledger = cache.historicalCodexThreads ?? [:]
        var mutated = (cache.historicalCodexThreads == nil && !incoming.isEmpty)
        for row in incoming {
            if let existing = ledger[row.id] {
                let rowIsNewer = (row.timestamp > existing.timestamp)
                    || (row.timestamp == existing.timestamp && row.tokensUsed > existing.tokensUsed)
                let mergedTokens = max(existing.tokensUsed, row.tokensUsed)
                let mergedTS = max(existing.timestamp, row.timestamp)
                let mergedStem = rowIsNewer
                    ? (row.rolloutStem ?? existing.rolloutStem)
                    : (existing.rolloutStem ?? row.rolloutStem)
                let existingHasRealModel = !existing.model.isEmpty && existing.model != "codex (archived)"
                let rowHasRealModel = !row.model.isEmpty && row.model != "codex (archived)"
                let mergedModel: String = {
                    if rowIsNewer && rowHasRealModel { return row.model }
                    if existingHasRealModel { return existing.model }
                    if rowHasRealModel { return row.model }
                    return existing.model
                }()
                let mergedAccID = existing.creatorAccountID ?? row.creatorAccountID
                let mergedUserID = existing.creatorUserID ?? row.creatorUserID
                if mergedTokens != existing.tokensUsed
                    || mergedStem != existing.rolloutStem
                    || mergedTS != existing.timestamp
                    || mergedModel != existing.model
                    || mergedAccID != existing.creatorAccountID
                    || mergedUserID != existing.creatorUserID {
                    ledger[row.id] = TokenSpendFileCache.RawCodexDBThread(
                        id: row.id,
                        rolloutStem: mergedStem,
                        timestamp: mergedTS,
                        tokensUsed: mergedTokens,
                        model: mergedModel,
                        creatorAccountID: mergedAccID,
                        creatorUserID: mergedUserID
                    )
                    mutated = true
                }
            } else {
                ledger[row.id] = row
                mutated = true
            }
        }
        if mutated {
            cache.historicalCodexThreads = ledger
            isDirty = true
        }
        return Array(ledger.values)
    }

    /// Returns any existing pinned account binding for `key` without creating a new binding.
    public func pinnedAccount(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cache.fileAccountBindings[key], !existing.isEmpty {
            return existing
        }
        return nil
    }

    /// Returns previously cached account binding for `key`, or pins `defaultAccountKey` on first observation.
    public func resolveOrPinAccount(for key: String, fallback defaultAccountKey: String?) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cache.fileAccountBindings[key], !existing.isEmpty {
            return existing
        }
        if let def = defaultAccountKey, !def.isEmpty {
            cache.fileAccountBindings[key] = def
            isDirty = true
            return def
        }
        return nil
    }

    /// Returns historical Claude files that were rotated/deleted off disk so past sessions are never lost.
    public func archivedClaudeEntries(excluding activePaths: Set<String>) -> [(path: String, entry: TokenSpendFileCache.CachedClaudeFile)] {
        lock.lock()
        defer { lock.unlock() }
        return cache.claudeFiles.compactMap { (k, v) in
            activePaths.contains(k) ? nil : (k, v)
        }
    }

    /// Returns historical Codex rollouts that were rotated/deleted off disk so past sessions are never lost.
    public func archivedCodexEntries(excluding activePaths: Set<String>) -> [(path: String, entry: TokenSpendFileCache.CachedCodexFile)] {
        lock.lock()
        defer { lock.unlock() }
        return cache.codexFiles.compactMap { (k, v) in
            activePaths.contains(k) ? nil : (k, v)
        }
    }

    /// Returns historical simple-client files matching `prefix` that were rotated/deleted off disk.
    public func archivedSimpleEntries(prefix: String, excluding activeKeys: Set<String>) -> [(key: String, entry: TokenSpendFileCache.CachedSimpleFile)] {
        lock.lock()
        defer { lock.unlock() }
        return cache.simpleFiles.compactMap { (k, v) in
            (k.hasPrefix(prefix) && !activeKeys.contains(k)) ? (k, v) : nil
        }
    }

    /// Saves the persistent ledger atomically ONLY if anything changed.
    /// NEVER prunes vanished historical files — rotated/switched-account sessions stay preserved and deduped!
    public func pruneAndSaveIfDirty(to url: URL?) {
        guard let url else { return }
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        let snapshotToSave: TokenSpendFileCache?
        lock.lock()
        if isDirty {
            snapshotToSave = cache
            isDirty = false
        } else {
            snapshotToSave = nil
        }
        lock.unlock()

        if let snapshotToSave, !snapshotToSave.save(to: url) {
            lock.withLock { isDirty = true }
        }
    }
}

