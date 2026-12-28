import CryptoKit
import Foundation
import SQLite3

// MARK: - Local Token Spend Readers (14 Client Families, Zero Double-Counting)

public enum TokenSpendReaders {
    public struct ClientScanResult: Sendable {
        public let client: TokenSpendClient
        public let events: [TokenSpendEvent]
        public let filesScanned: Int
        public let rawEvents: Int
        public let duplicatesDropped: Int
        public let forkReplaysDropped: Int
        public let compressedDecoded: Int
        public let compressedSkipped: Int
        public let note: String?

        public init(
            client: TokenSpendClient,
            events: [TokenSpendEvent] = [],
            filesScanned: Int = 0,
            rawEvents: Int = 0,
            duplicatesDropped: Int = 0,
            forkReplaysDropped: Int = 0,
            compressedDecoded: Int = 0,
            compressedSkipped: Int = 0,
            note: String? = nil
        ) {
            self.client = client
            self.events = events
            self.filesScanned = filesScanned
            self.rawEvents = rawEvents
            self.duplicatesDropped = duplicatesDropped
            self.forkReplaysDropped = forkReplaysDropped
            self.compressedDecoded = compressedDecoded
            self.compressedSkipped = compressedSkipped
            self.note = note
        }
    }

    /// Scans all supported local AI client stores under `home` cleanly and concurrently.
    /// Pass `existingCache` (resident in-memory cache) or `cacheURL` for 100x faster incremental scans;
    /// pass `nil` for both in isolated tests for stateless cold scanning.
    public static func scanAll(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        cacheURL: URL? = TokenSpendFileCache.defaultCacheURL(),
        existingCache: LockedTokenSpendFileCache? = nil,
        discoveredAccounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil,
        codexProfiles: [String: CodexAccountProfileActivity]? = nil
    ) -> [ClientScanResult] {
        let lockedCache: LockedTokenSpendFileCache?
        if let existingCache {
            existingCache.beginScanPass()
            lockedCache = existingCache
        } else {
            lockedCache = cacheURL.map { LockedTokenSpendFileCache(TokenSpendFileCache.load(from: $0)) }
        }
        let accounts: TokenSpendAccountRegistry.DiscoveredAccounts = discoveredAccounts
            ?? TokenSpendAccountRegistry.discoverLocalAccounts(
                home: home,
                environment: environment,
                registry: (cacheURL != nil || existingCache != nil) ? .shared : nil
            )
        let tasks: [@Sendable () -> ClientScanResult] = [
            { scanClaudeCode(home: home, environment: environment, cache: lockedCache, accounts: accounts) },
            { scanCodex(home: home, environment: environment, cache: lockedCache, accounts: accounts, codexProfiles: codexProfiles) },
            { scanAntigravity(client: .antigravityIDE, home: home, environment: environment, cache: lockedCache, accounts: accounts) },
            { scanAntigravity(client: .antigravityCLI, home: home, environment: environment, cache: lockedCache, accounts: accounts) },
            { scanGeminiCLI(home: home, environment: environment, cache: lockedCache, accounts: accounts) },
            { scanOpenCode(home: home, environment: environment, cache: lockedCache) },
            { scanKimiCode(home: home, environment: environment, cache: lockedCache) },
            { scanHermes(home: home, environment: environment, cache: lockedCache) },
            { scanPiAgent(home: home, environment: environment, cache: lockedCache) },
            { scanClineFamily(home: home, cache: lockedCache) },
            { scanQwenCode(home: home, cache: lockedCache) },
            { scanFactoryDroid(home: home, cache: lockedCache) },
            { scanAmp(home: home, cache: lockedCache) },
            { scanOpenClaw(home: home, cache: lockedCache) },
            { scanGrok(home: home, environment: environment, cache: lockedCache, accounts: accounts) },
            { scanWorkBuddy(home: home, environment: environment, cache: lockedCache, accounts: accounts) },
        ]
        final class LockedResults: @unchecked Sendable {
            private let lock = NSLock()
            var items: [ClientScanResult?]
            init(count: Int) { self.items = Array(repeating: nil, count: count) }
            func set(_ idx: Int, _ val: ClientScanResult) {
                lock.lock()
                items[idx] = val
                lock.unlock()
            }
        }
        let collector = LockedResults(count: tasks.count)
        DispatchQueue.concurrentPerform(iterations: tasks.count) { idx in
            collector.set(idx, tasks[idx]())
        }
        lockedCache?.pruneAndSaveIfDirty(to: cacheURL)
        return collector.items.compactMap { $0 }
    }

    // MARK: - 1. Claude Code (`~/.claude/projects`, `~/.config/claude/projects`)

    public static func scanClaudeCode(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil
    ) -> ClientScanResult {
        var roots: [URL] = []
        if let custom = environment["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            roots.append(URL(fileURLWithPath: custom).appendingPathComponent("projects", isDirectory: true))
        } else {
            roots.append(home.appendingPathComponent(".claude/projects", isDirectory: true))
            roots.append(home.appendingPathComponent(".config/claude/projects", isDirectory: true))
        }

        let files = enumerateFiles(in: roots, extensions: ["jsonl"])
        let livePaths = Set(files.map(\.path))
        let archived = cache?.archivedClaudeEntries(excluding: livePaths) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .claudeCode) }

        struct ParsedFile: Sendable {
            let path: String
            let firstTimestamp: Date
            let replies: [(id: String?, event: TokenSpendEvent)]
            let rawLinesWithUsage: Int
            let intraFileDuplicates: Int
        }

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var parsedFiles: [ParsedFile] = []
            var totalRaw = 0
            var intraDups = 0
            func append(_ pf: ParsedFile?, raw: Int, dups: Int) {
                lock.lock()
                totalRaw += raw
                intraDups += dups
                if let pf { parsedFiles.append(pf) }
                lock.unlock()
            }
        }
        let collector = Collector()
        let activeAcc = accounts?.activeByClient[.claudeCode]

        DispatchQueue.concurrentPerform(iterations: files.count) { idx in
            let file = files[idx]
            let path = file.path
            let accountKey = cache?.resolveOrPinAccount(for: "claude_code:\(path)", fallback: activeAcc) ?? activeAcc
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp, let cached = cache?.claudeEntry(for: path, fingerprint: fp) {
                let pf: ParsedFile? = cached.replies.isEmpty ? nil : ParsedFile(
                    path: path,
                    firstTimestamp: cached.firstTimestamp,
                    replies: cached.replies.map { ($0.id, $0.event.accountID == nil ? $0.event.withAccountID(accountKey) : $0.event) },
                    rawLinesWithUsage: cached.rawLinesWithUsage,
                    intraFileDuplicates: cached.intraFileDuplicates
                )
                collector.append(pf, raw: cached.rawLinesWithUsage, dups: cached.intraFileDuplicates)
                return
            }

            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                let res = parseClaudeCodeJSONL(data)
                let stamped = res.replies.map { ($0.id, $0.event.withAccountID(accountKey)) }
                let earliest = stamped.map(\.1.timestamp).min() ?? .distantFuture
                if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                    cache?.storeClaude(
                        TokenSpendFileCache.CachedClaudeFile(
                            fingerprint: fp,
                            firstTimestamp: earliest,
                            rawLinesWithUsage: res.rawLinesWithUsage,
                            intraFileDuplicates: res.intraFileDuplicates,
                            replies: stamped.map { TokenSpendFileCache.CachedClaudeReply(id: $0.0, event: $0.1) }
                        ),
                        for: path
                    )
                }
                let pf: ParsedFile? = stamped.isEmpty ? nil : ParsedFile(
                    path: path,
                    firstTimestamp: earliest,
                    replies: stamped,
                    rawLinesWithUsage: res.rawLinesWithUsage,
                    intraFileDuplicates: res.intraFileDuplicates
                )
                collector.append(pf, raw: res.rawLinesWithUsage, dups: res.intraFileDuplicates)
            }
        }

        // Preserve rotated/switched-account Claude sessions stored in the persistent ledger
        for (path, cached) in archived {
            let pf: ParsedFile? = cached.replies.isEmpty ? nil : ParsedFile(
                path: path,
                firstTimestamp: cached.firstTimestamp,
                replies: cached.replies.map { ($0.id, $0.event) },
                rawLinesWithUsage: cached.rawLinesWithUsage,
                intraFileDuplicates: cached.intraFileDuplicates
            )
            collector.append(pf, raw: cached.rawLinesWithUsage, dups: cached.intraFileDuplicates)
        }

        var parsedFiles = collector.parsedFiles
        let totalRaw = collector.totalRaw
        let intraDups = collector.intraDups

        // Process oldest files first so original conversations claim each `message.id`
        // before resumed or subagent copies of the same transcript.
        parsedFiles.sort {
            if $0.firstTimestamp != $1.firstTimestamp { return $0.firstTimestamp < $1.firstTimestamp }
            return $0.path < $1.path
        }

        var claimedIDs: Set<String> = []
        var events: [TokenSpendEvent] = []
        var crossFileDups = 0

        for pf in parsedFiles {
            for item in pf.replies {
                if let msgID = item.id {
                    if !claimedIDs.insert(msgID).inserted {
                        crossFileDups += 1
                        continue
                    }
                }
                events.append(item.event)
            }
        }

        return ClientScanResult(
            client: .claudeCode,
            events: events,
            filesScanned: files.count + archived.count,
            rawEvents: totalRaw,
            duplicatesDropped: intraDups + crossFileDups
        )
    }

    /// Parses one Claude Code JSONL file:
    /// - Groups streaming multi-line assistant chunks by `message.id`: placed at first timestamp,
    ///   overwritten with the LAST chunk's cumulative token counts.
    /// - Separates Anthropic 1-hour ephemeral cache writes (`cache_creation.ephemeral_1h_input_tokens`).
    /// - Tags single-request context size for >200K tiered pricing.
    /// - Skips `model == "<synthetic>"` error placeholders.
    public static func parseClaudeCodeJSONL(_ data: Data) -> (
        replies: [(id: String?, event: TokenSpendEvent)],
        rawLinesWithUsage: Int,
        intraFileDuplicates: Int
    ) {
        var byID: [String: (firstAt: Date, model: String, tokens: TokenBreakdown)] = [:]
        var idOrder: [String] = []
        var unkeyed: [TokenSpendEvent] = []
        var rawLines = 0
        var intraDups = 0

        let usageNeedle = "\"usage\""

        forEachLine(in: data) { line in
            guard containsASCII(line, usageNeedle) else { return }
            guard let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  (root["type"] as? String) == "assistant",
                  let message = root["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let model = nonEmptyString(message["model"]),
                  model != "<synthetic>",
                  let at = parseDate(root["timestamp"]) else {
                return
            }

            let freshIn = intVal(usage["input_tokens"])
            let cwTotal = intVal(usage["cache_creation_input_tokens"])
            let cw1h = min(intVal((usage["cache_creation"] as? [String: Any])?["ephemeral_1h_input_tokens"]), cwTotal)
            let cr = intVal(usage["cache_read_input_tokens"])
            let out = intVal(usage["output_tokens"])
            let total = freshIn + cwTotal + cr + out
            guard total > 0 else { return }

            rawLines += 1
            let ctx = freshIn + cwTotal + cr
            let breakdown = TokenBreakdown(
                input: freshIn,
                cacheWrite: cwTotal,
                cacheWrite1h: cw1h,
                cacheRead: cr,
                output: out
            ).taggedForSingleRequestContext(ctx)

            if let msgID = nonEmptyString(message["id"]) {
                if let existing = byID[msgID] {
                    intraDups += 1
                    byID[msgID] = (firstAt: existing.firstAt, model: model, tokens: breakdown)
                } else {
                    byID[msgID] = (firstAt: at, model: model, tokens: breakdown)
                    idOrder.append(msgID)
                }
            } else {
                unkeyed.append(TokenSpendEvent(
                    timestamp: at, client: .claudeCode, modelID: model, tokens: breakdown
                ))
            }
        }

        var result: [(id: String?, event: TokenSpendEvent)] = []
        result.reserveCapacity(idOrder.count + unkeyed.count)
        for id in idOrder {
            if let entry = byID[id] {
                result.append((
                    id: id,
                    event: TokenSpendEvent(
                        timestamp: entry.firstAt,
                        client: .claudeCode,
                        modelID: entry.model,
                        tokens: entry.tokens,
                        dedupKey: "claude:\(id)"
                    )
                ))
            }
        }
        for ev in unkeyed {
            result.append((id: nil, event: ev))
        }
        return (result, rawLines, intraDups)
    }

    // MARK: - 2. Codex CLI & Desktop (`~/.codex/sessions` + `archived_sessions` + `state_5.sqlite` historical recovery)

    /// Largest remainders; ties use the caller's stable model/day order.
    static func allocate(_ total: Int, weights: [Int]) -> [Int] {
        var result = Array(repeating: 0, count: weights.count)
        guard total > 0 else { return result }
        let sum = weights.reduce(0) { $0 + max(0, $1) }
        guard sum > 0 else { return result }
        var remainder = result
        var left = total
        for i in weights.indices where weights[i] > 0 {
            let part = sum.dividingFullWidth(total.multipliedFullWidth(by: weights[i]))
            result[i] = part.quotient
            remainder[i] = part.remainder
            left -= part.quotient
        }
        if left > 0 {
            let order = weights.indices.sorted {
                remainder[$0] == remainder[$1] ? $0 < $1 : remainder[$0] > remainder[$1]
            }
            for i in order.prefix(left) { result[i] += 1 }
        }
        return result
    }

    public static func scanCodex(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil,
        codexProfiles: [String: CodexAccountProfileActivity]? = nil
    ) -> ClientScanResult {
        let codexHome: URL
        if let custom = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            codexHome = URL(fileURLWithPath: custom)
        } else {
            codexHome = home.appendingPathComponent(".codex", isDirectory: true)
        }

        let roots = [
            codexHome.appendingPathComponent("sessions", isDirectory: true),
            codexHome.appendingPathComponent("archived_sessions", isDirectory: true),
        ]
        let allFiles = enumerateFiles(in: roots, extensions: ["jsonl", "zst"])

        // Deduplicate same rollout name across `sessions/` and `archived_sessions/`:
        // prefer non-empty plain `.jsonl` over `.zst` (a 0-byte `.jsonl` must NEVER clobber a valid `.zst`).
        var bestByRollout: [String: (url: URL, isZst: Bool, size: Int64)] = [:]
        for file in allFiles {
            let name = canonicalCodexRolloutName(file)
            let isZst = file.pathExtension.lowercased() == "zst"
            let size = Int64(TokenSpendFileCache.fingerprint(for: file)?.size ?? 0)
            if let existing = bestByRollout[name] {
                if (!isZst && existing.isZst && size > 0) || (isZst && !existing.isZst && existing.size == 0 && size > 0) || (isZst == existing.isZst && size > existing.size) {
                    bestByRollout[name] = (file, isZst, size)
                }
            } else {
                bestByRollout[name] = (file, isZst, size)
            }
        }

        let livePaths = Set(bestByRollout.values.map(\.url.path))
        let archivedRollouts = cache?.archivedCodexEntries(excluding: livePaths) ?? []
        let dbThreads = loadCodexStateDBThreads(codexHome: codexHome, cache: cache, accounts: accounts)
        let isRealHome = home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let effectiveProfiles: [String: CodexAccountProfileActivity] = codexProfiles
            ?? ((isRealHome && cache != nil) ? CodexProfileActivityStore.shared.allActivities() : [:])
        let syncedProfiles = effectiveProfiles.filter { !$0.value.dailyTokensByDate.isEmpty }

        guard !bestByRollout.isEmpty || !archivedRollouts.isEmpty || !dbThreads.threads.isEmpty || !syncedProfiles.isEmpty else {
            return ClientScanResult(client: .codex)
        }

        let sortedRollouts = bestByRollout.sorted(by: { $0.key < $1.key })

        struct CompactCodexRollout: Sendable {
            let rolloutName: String
            let rolloutStem: String
            let threadID: String?
            let isFork: Bool
            let earliestDate: Date
            let events: [TokenSpendEvent]
            /// Kept in packed binary form so warm scans with zero forks skip unpacking 75K+ UInt64 arrays!
            let runningTotalHashesData: Data
            let rawTokenCountLines: Int
            let zeroDeltaDuplicates: Int
            let forkReplaysDropped: Int
        }

        final class CodexCollector: @unchecked Sendable {
            private let lock = NSLock()
            var rollouts: [CompactCodexRollout] = []
            var compressedDecoded = 0
            var compressedSkipped = 0
            var totalRaw = 0
            var zeroDeltaDups = 0
            var forkReplays = 0
            func record(decoded: Bool, skipped: Bool, item: CompactCodexRollout?) {
                lock.lock()
                if decoded { compressedDecoded += 1 }
                if skipped { compressedSkipped += 1 }
                if let item {
                    totalRaw += item.rawTokenCountLines
                    zeroDeltaDups += item.zeroDeltaDuplicates
                    forkReplays += item.forkReplaysDropped
                    rollouts.append(item)
                }
                lock.unlock()
            }
        }
        let collector = CodexCollector()

        // Fast pass: check cache hits first so we don't even search for `zstd` when all `.zst` archives are cached!
        var cacheMisses: [(url: URL, isZst: Bool, path: String, fp: TokenSpendFileCache.FileFingerprint?)] = []
        var liveStems: Set<String> = []
        for (stem, info) in sortedRollouts {
            liveStems.insert(stem)
            let path = info.url.path
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: info.url) : nil
            if let fp, let hit = cache?.codexEntry(for: path, fingerprint: fp) {
                let tid = hit.threadID ?? extractCodexThreadID(fromRolloutStem: stem)
                collector.record(
                    decoded: hit.wasCompressed,
                    skipped: false,
                    item: CompactCodexRollout(
                        rolloutName: hit.rolloutName,
                        rolloutStem: stem,
                        threadID: tid,
                        isFork: hit.isFork,
                        earliestDate: hit.earliestDate,
                        events: hit.events,
                        runningTotalHashesData: hit.runningTotalHashesData,
                        rawTokenCountLines: hit.rawTokenCountLines,
                        zeroDeltaDuplicates: hit.zeroDeltaDuplicates,
                        forkReplaysDropped: hit.forkReplaysDropped
                    )
                )
            } else {
                cacheMisses.append((info.url, info.isZst, path, fp))
            }
        }

        // Preserve rotated/archived rollouts from persistent ledger (skip if same rollout stem still exists live)
        var archivedRolloutCount = 0
        for (_, hit) in archivedRollouts {
            let stem = canonicalCodexRolloutName(URL(fileURLWithPath: hit.rolloutName))
            if liveStems.contains(stem) { continue }
            liveStems.insert(stem)
            archivedRolloutCount += 1
            let tid = hit.threadID ?? extractCodexThreadID(fromRolloutStem: stem)
            collector.record(
                decoded: hit.wasCompressed,
                skipped: false,
                item: CompactCodexRollout(
                    rolloutName: hit.rolloutName,
                    rolloutStem: stem,
                    threadID: tid,
                    isFork: hit.isFork,
                    earliestDate: hit.earliestDate,
                    events: hit.events,
                    runningTotalHashesData: hit.runningTotalHashesData,
                    rawTokenCountLines: hit.rawTokenCountLines,
                    zeroDeltaDuplicates: hit.zeroDeltaDuplicates,
                    forkReplaysDropped: hit.forkReplaysDropped
                )
            )
        }

        if !cacheMisses.isEmpty {
            let misses = cacheMisses
            let zstdBinary = misses.contains(where: \.isZst)
                ? ProviderHTTPClient.findExecutable(names: ["zstd"], extraPaths: ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"])
                : nil
            let zstdSem = DispatchSemaphore(value: min(max(2, ProcessInfo.processInfo.activeProcessorCount / 2), 6))

            DispatchQueue.concurrentPerform(iterations: misses.count) { idx in
                let miss = misses[idx]
                autoreleasepool {
                    let parsed: ParsedCodexRollout?
                    var didDecodeZst = false
                    var didSkipZst = false
                    if miss.isZst {
                        if let zstdBinary {
                            zstdSem.wait()
                            defer { zstdSem.signal() }
                            if let streamed = streamZstdCodexRollout(file: miss.url, zstdPath: zstdBinary, rolloutName: miss.url.lastPathComponent) {
                                didDecodeZst = true
                                parsed = streamed
                            } else {
                                didSkipZst = true
                                parsed = nil
                            }
                        } else {
                            didSkipZst = true
                            parsed = nil
                        }
                    } else if let rawData = try? Data(contentsOf: miss.url, options: .mappedIfSafe) {
                        parsed = parseCodexJSONL(rawData, rolloutName: miss.url.lastPathComponent)
                    } else {
                        parsed = nil
                    }

                    guard let parsed else {
                        collector.record(decoded: didDecodeZst, skipped: didSkipZst, item: nil)
                        return
                    }
                    let stem = canonicalCodexRolloutName(miss.url)
                    let tid = parsed.threadID ?? extractCodexThreadID(fromRolloutStem: stem)
                    let compactEvents = parsed.isFork ? parsed.events : TokenSpendFileCache.rollUp15Min(parsed.events)
                    let hashesData = TokenSpendFileCache.packUInt64s(parsed.runningTotalSignatures.map(TokenSpendFileCache.fnv1a64))
                    if let fp = miss.fp,
                       TokenSpendFileCache.fingerprint(for: miss.url) == fp {
                        cache?.storeCodex(
                            TokenSpendFileCache.CachedCodexFile(
                                fingerprint: fp,
                                rolloutName: parsed.rolloutName,
                                threadID: tid,
                                isFork: parsed.isFork,
                                wasCompressed: didDecodeZst,
                                earliestDate: parsed.earliestDate,
                                events: compactEvents,
                                runningTotalHashesData: hashesData,
                                rawTokenCountLines: parsed.rawTokenCountLines,
                                zeroDeltaDuplicates: parsed.zeroDeltaDuplicates,
                                forkReplaysDropped: parsed.forkReplaysDropped
                            ),
                            for: miss.path
                        )
                    }
                    collector.record(
                        decoded: didDecodeZst,
                        skipped: didSkipZst,
                        item: CompactCodexRollout(
                            rolloutName: parsed.rolloutName,
                            rolloutStem: stem,
                            threadID: tid,
                            isFork: parsed.isFork,
                            earliestDate: parsed.earliestDate,
                            events: compactEvents,
                            runningTotalHashesData: hashesData,
                            rawTokenCountLines: parsed.rawTokenCountLines,
                            zeroDeltaDuplicates: parsed.zeroDeltaDuplicates,
                            forkReplaysDropped: parsed.forkReplaysDropped
                        )
                    )
                }
            }
        }

        var parsedRollouts = collector.rollouts
        let compressedDecoded = collector.compressedDecoded
        let compressedSkipped = collector.compressedSkipped
        let totalRaw = collector.totalRaw
        let zeroDeltaDups = collector.zeroDeltaDups
        let forkReplays = collector.forkReplays

        // Map `state_5.sqlite` thread -> accountID so live rollout events inherit exact multi-account attribution
        var accountByThreadID: [String: String] = [:]
        var accountByRolloutStem: [String: String] = [:]
        var attributedThreadCounts: [String: Int] = [:]
        var totalAttributedThreads = 0
        for t in dbThreads.threads {
            if let acc = t.accountID {
                accountByThreadID[t.id] = acc
                if let stem = t.rolloutStem { accountByRolloutStem[stem] = acc }
                attributedThreadCounts[acc, default: 0] += 1
                totalAttributedThreads += 1
            }
        }
        let defaultCodexAccount = accounts?.activeByClient[.codex]
        let codexAccountCount = accounts?.profiles.values.filter { $0.client == .codex }.count ?? 0
        let dominantHistoricalCodexAccount: String? = {
            guard totalAttributedThreads > 0,
                  let best = attributedThreadCounts.max(by: {
                      if $0.value != $1.value { return $0.value < $1.value }
                      return $0.key > $1.key
                  }),
                  attributedThreadCounts.count == 1 || Double(best.value) / Double(totalAttributedThreads) >= 0.80 else {
                return nil
            }
            return best.key
        }()
        let scanNow = Date()
        func resolveUnattributedCodexAccount(bindingKey: String, itemTimestamp: Date) -> String? {
            if let pinned = cache?.pinnedAccount(for: bindingKey) {
                return pinned
            }
            // Single-account machine OR brand-new live session started within the last 15 minutes -> current active account.
            // Pre-existing historical `NULL`-creator sessions on a multi-account machine NEVER teleport onto a newly
            // switched unused account; they pin permanently to the dominant attributed historical owner (or `codex:__local__`).
            let fallback: String?
            if codexAccountCount <= 1 || scanNow.timeIntervalSince(itemTimestamp) <= 900 {
                fallback = defaultCodexAccount
            } else {
                fallback = dominantHistoricalCodexAccount ?? TokenSpendAccountRegistry.defaultAccountKey(for: .codex)
            }
            return cache?.resolveOrPinAccount(for: bindingKey, fallback: fallback) ?? fallback
        }

        // CRITICAL: Process ALL non-fork rollouts BEFORE any forked rollouts so parent
        // running-total signatures are registered first and never re-counted in child forks!
        parsedRollouts.sort { lhs, rhs in
            if lhs.isFork != rhs.isFork { return !lhs.isFork }
            if lhs.earliestDate != rhs.earliestDate { return lhs.earliestDate < rhs.earliestDate }
            return lhs.rolloutName < rhs.rolloutName
        }

        // Renamed archive copies can have different stems but the same session ID.
        // Codex counters are cumulative. Keep the most complete copy, including
        // its original timestamps and model breakdown, with a stable tie-break.
        var bestByThread: [String: Int] = [:]
        for (index, row) in parsedRollouts.enumerated() {
            guard let id = row.threadID, !row.events.isEmpty else { continue }
            if let prior = bestByThread[id] {
                let previous = parsedRollouts[prior]
                let total = row.events.reduce(0) { $0 + $1.tokens.total }
                let oldTotal = previous.events.reduce(0) { $0 + $1.tokens.total }
                if total <= oldTotal { continue }
            }
            bestByThread[id] = index
        }
        let hasAnyFork = parsedRollouts.contains(where: \.isFork)
        var parentRunningTotals: Set<UInt64> = []
        var events: [TokenSpendEvent] = []
        var forkCrossFileDups = 0
        var coveredThreadIDs: Set<String> = []
        var coveredRolloutStems: Set<String> = []

        var repeatedSessionEvents = 0
        for (index, r) in parsedRollouts.enumerated() {
            // A placeholder has not covered the DB thread. Keep replay-only forks
            // covered so inherited parent history cannot re-enter via SQLite.
            guard !r.events.isEmpty || r.isFork else { continue }
            if let tid = r.threadID { coveredThreadIDs.insert(tid) }
            coveredRolloutStems.insert(r.rolloutStem)
            if let tid = r.threadID, let best = bestByThread[tid], best != index {
                repeatedSessionEvents += r.events.reduce(0) { $0 + $1.eventCount }
                continue
            }

            let resolvedAcc = r.threadID.flatMap { accountByThreadID[$0] }
                ?? accountByRolloutStem[r.rolloutStem]
                ?? resolveUnattributedCodexAccount(bindingKey: "codex:\(r.rolloutStem)", itemTimestamp: r.earliestDate)

            if !r.isFork {
                if hasAnyFork {
                    parentRunningTotals.formUnion(TokenSpendFileCache.unpackUInt64s(r.runningTotalHashesData))
                }
                if let resolvedAcc {
                    events.append(contentsOf: r.events.map { $0.accountID == nil ? $0.withAccountID(resolvedAcc) : $0 })
                } else {
                    events.append(contentsOf: r.events)
                }
            } else {
                let unpackedHashes = TokenSpendFileCache.unpackUInt64s(r.runningTotalHashesData)
                for (ev, sig) in zip(r.events, unpackedHashes) {
                    if parentRunningTotals.contains(sig) {
                        forkCrossFileDups += 1
                        continue
                    }
                    parentRunningTotals.insert(sig)
                    events.append(ev.accountID == nil ? ev.withAccountID(resolvedAcc) : ev)
                }
            }
        }

        // Local calendar helper matching Codex App's `/wham/profiles/me` `daily_usage_buckets` local-date bucketing
        var cal = Calendar.current
        cal.timeZone = .current
        func localDayKey(_ date: Date) -> String {
            let comps = cal.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
        }
        func localNoon(from dayKey: String) -> Date? {
            let parts = dayKey.split(separator: "-")
            guard parts.count == 3,
                  let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
            return cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12, minute: 0, second: 0))
        }

        // The profile snapshot is immutable throughout a scan. Compute each account's
        // cutoff once, rather than walking its entire daily history for every DB row.
        let profileCutoffs = syncedProfiles.compactMapValues { $0.dailyTokensByDate.keys.max() }
        let maxGlobalProfileCutoff = profileCutoffs.values.max()

        // Measure empirical Codex prompt-cache & output composition from parsed `.jsonl` rollouts (per account + global fallback).
        // Real Codex agentic sessions are ~98.3% prompt-cache reads, ~1.5% fresh input, ~0.2% output; decomposing historical
        // aggregate totals (`state_5.sqlite` & `/wham/profiles/me`) prevents both `$0.00` unpriced gaps and 10x uncached inflation.
        let defaultCodexShares = (inShare: 0.015, outShare: 0.002)
        var jsonlTotalsByAcc: [String: (inp: Int, out: Int, classified: Int)] = [:]
        var jsonlGlobal = (inp: 0, out: 0, classified: 0)
        for ev in events {
            let cl = ev.tokens.classifiedTotal
            guard cl > 0 else { continue }
            jsonlGlobal.inp += ev.tokens.input
            jsonlGlobal.out += ev.tokens.output
            jsonlGlobal.classified += cl
            if let acc = ev.accountID {
                var cur = jsonlTotalsByAcc[acc] ?? (0, 0, 0)
                cur.inp += ev.tokens.input
                cur.out += ev.tokens.output
                cur.classified += cl
                jsonlTotalsByAcc[acc] = cur
            }
        }
        let globalMeasuredShares: (inShare: Double, outShare: Double) = {
            guard jsonlGlobal.classified >= 1_000_000 else { return defaultCodexShares }
            let rawIn = Double(jsonlGlobal.inp) / Double(jsonlGlobal.classified)
            let rawOut = Double(jsonlGlobal.out) / Double(jsonlGlobal.classified)
            return (min(0.15, max(0.005, rawIn)), min(0.05, max(0.001, rawOut)))
        }()
        func codexShares(for accountKey: String?) -> (inShare: Double, outShare: Double) {
            if let accountKey,
               let accStats = jsonlTotalsByAcc[accountKey],
               accStats.classified >= 1_000_000 {
                let rawIn = Double(accStats.inp) / Double(accStats.classified)
                let rawOut = Double(accStats.out) / Double(accStats.classified)
                return (min(0.15, max(0.005, rawIn)), min(0.05, max(0.001, rawOut)))
            }
            return globalMeasuredShares
        }
        func fallbackCodexModel(forDayKey dayKey: String) -> String {
            if dayKey < "2026-07-15" { return "gpt-5.4" }
            if dayKey < "2026-10-15" { return "gpt-5.6-sol" }
            return "gpt-6.1-terra"
        }

        // Index per-day model distributions from `state_5.sqlite` so `/wham/profiles/me` historical gap days
        // inherit the exact models recorded locally on those dates before falling back to era defaults.
        var dbAccountDayModels: [String: [String: [String: Int]]] = [:]
        var dbUnattributedDayModels: [String: [String: Int]] = [:]
        // Recover rotated/pruned historical Codex threads from `state_5.sqlite` (+ backups) with ZERO double-counting!
        // When official `/wham/profiles/me` daily buckets are available for an account (or globally for legacy `NULL`-creator threads),
        // only recover `state_5.sqlite` threads strictly newer than that account's official cutoff date.
        var dbRecoveredCount = 0
        var dbRecoveredTokens = 0
        var dbOverlapSkipped = 0
        for t in dbThreads.threads {
            // Even covered rows contribute to the distribution of historical profile
            // gaps. Without profiles only an unnamed recovered model needs a day.
            let hasModel = !t.model.isEmpty && t.model != "codex (archived)"
            let profileDay = profileCutoffs.isEmpty || t.tokensUsed <= 0 ? nil : localDayKey(t.timestamp)
            if let day = profileDay, hasModel {
                if let acc = t.accountID {
                    dbAccountDayModels[acc, default: [:]][day, default: [:]][t.model, default: 0] += t.tokensUsed
                } else {
                    dbUnattributedDayModels[day, default: [:]][t.model, default: 0] += t.tokensUsed
                }
            }

            if coveredThreadIDs.contains(t.id) || (t.rolloutStem.map { coveredRolloutStems.contains($0) } ?? false) {
                dbOverlapSkipped += 1
                continue
            }
            coveredThreadIDs.insert(t.id)
            if let stem = t.rolloutStem { coveredRolloutStems.insert(stem) }
            guard t.tokensUsed > 0 else { continue }

            if let tDay = profileDay {
                if let explicitAcc = t.accountID {
                    if let accCutoff = profileCutoffs[explicitAcc], tDay <= accCutoff {
                        dbOverlapSkipped += 1
                        continue
                    }
                } else if let globalCutoff = maxGlobalProfileCutoff, tDay <= globalCutoff {
                    dbOverlapSkipped += 1
                    continue
                }
            }

            dbRecoveredCount += 1
            dbRecoveredTokens += t.tokensUsed
            let resolvedThreadAcc = t.accountID
                ?? resolveUnattributedCodexAccount(bindingKey: "codex:thread:\(t.id)", itemTimestamp: t.timestamp)
            let resolvedModel = hasModel ? t.model
                : fallbackCodexModel(forDayKey: profileDay ?? localDayKey(t.timestamp))
            let shares = codexShares(for: resolvedThreadAcc)
            events.append(TokenSpendEvent(
                timestamp: t.timestamp,
                client: .codex,
                modelID: resolvedModel,
                tokens: decomposeAggregateAgentTokens(t.tokensUsed, inputShare: shares.inShare, outputShare: shares.outShare),
                dedupKey: "codex:thread:\(t.id)",
                isPartial: true,
                eventCount: 1,
                accountID: resolvedThreadAcc
            ))
        }

        // Reconcile each synced Codex account's official `/wham/profiles/me` daily & lifetime totals
        // against local `.jsonl` rollouts so pruned/cloud sessions (e.g. 66.9 亿 / 694.0 亿) match Codex App 100%
        // while keeping 100% of priced `.jsonl` model breakdowns, real per-day DB model weights, and ZERO timezone-boundary over-counting.
        var profileReconciledAccounts = 0
        var profileReconciledTokens = 0
        var profileBucketEvents = 0
        func appendPricedProfileGap(totalGap: Int, dayKey: String, timestamp: Date, accountKey: String) {
            guard totalGap > 0 else { return }
            let shares = codexShares(for: accountKey)
            let canUseUnattributedDB = (accountKey == dominantHistoricalCodexAccount || codexAccountCount <= 1)
            let modelWeights: [String: Int]? = {
                if let exact = dbAccountDayModels[accountKey]?[dayKey], !exact.isEmpty { return exact }
                if canUseUnattributedDB, let legacy = dbUnattributedDayModels[dayKey], !legacy.isEmpty { return legacy }
                return nil
            }()

            if let modelWeights, !modelWeights.isEmpty {
                let ordered = modelWeights.sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                let modelAllocs = allocate(totalGap, weights: ordered.map(\.value))
                for (mIdx, entry) in ordered.enumerated() {
                    let mTok = modelAllocs[mIdx]
                    guard mTok > 0 else { continue }
                    events.append(TokenSpendEvent(
                        timestamp: timestamp,
                        client: .codex,
                        modelID: entry.key,
                        tokens: decomposeAggregateAgentTokens(mTok, inputShare: shares.inShare, outputShare: shares.outShare),
                        dedupKey: "codex:profile:\(accountKey):\(dayKey):\(entry.key)",
                        isPartial: true,
                        eventCount: 1,
                        accountID: accountKey
                    ))
                    profileBucketEvents += 1
                }
            } else {
                let model = fallbackCodexModel(forDayKey: dayKey)
                events.append(TokenSpendEvent(
                    timestamp: timestamp,
                    client: .codex,
                    modelID: model,
                    tokens: decomposeAggregateAgentTokens(totalGap, inputShare: shares.inShare, outputShare: shares.outShare),
                    dedupKey: "codex:profile:\(accountKey):\(dayKey)",
                    isPartial: true,
                    eventCount: 1,
                    accountID: accountKey
                ))
                profileBucketEvents += 1
            }
        }

        for (accKey, prof) in syncedProfiles.sorted(by: { $0.key < $1.key }) {
            guard let cutoffDay = profileCutoffs[accKey] else { continue }
            var localThroughCutoff = 0
            var localByDay: [String: Int] = [:]
            for ev in events where ev.accountID == accKey {
                let dKey = localDayKey(ev.timestamp)
                if dKey <= cutoffDay {
                    localThroughCutoff += ev.tokens.total
                    localByDay[dKey, default: 0] += ev.tokens.total
                }
            }

            let officialTotal = max(prof.lifetimeTokens, prof.dailyTokensByDate.values.reduce(0, +))
            let missingTotal = max(0, officialTotal - localThroughCutoff)
            guard missingTotal > 0 else {
                profileReconciledAccounts += 1
                continue
            }

            let rawGaps: [(day: String, gap: Int)] = prof.dailyTokensByDate
                .sorted(by: { $0.key < $1.key })
                .compactMap { (day, officialDayTok) in
                    let gap = officialDayTok - (localByDay[day] ?? 0)
                    return gap > 0 ? (day, gap) : nil
                }

            if rawGaps.isEmpty {
                if let ts = localNoon(from: cutoffDay) {
                    appendPricedProfileGap(totalGap: missingTotal, dayKey: cutoffDay, timestamp: ts, accountKey: accKey)
                }
            } else {
                let allocated = allocate(missingTotal, weights: rawGaps.map(\.gap))
                for (idx, item) in rawGaps.enumerated() {
                    let tok = allocated[idx]
                    guard tok > 0, let ts = localNoon(from: item.day) else { continue }
                    appendPricedProfileGap(totalGap: tok, dayKey: item.day, timestamp: ts, accountKey: accKey)
                }
            }
            profileReconciledAccounts += 1
            profileReconciledTokens += missingTotal
        }

        var notes: [String] = []
        if compressedSkipped > 0 {
            notes.append("\(compressedSkipped) 个 .zst 未解压（缺少 zstd）")
        }
        if profileReconciledAccounts > 0 {
            notes.append("含 \(profileReconciledAccounts) 账号官方主页对齐（回补 \(TokenSpendReport.formatCompactTokens(profileReconciledTokens))）")
        } else if dbRecoveredCount > 0 {
            notes.append("含历史库回补 \(dbRecoveredCount) 会话（\(TokenSpendReport.formatCompactTokens(dbRecoveredTokens))）")
        }

        return ClientScanResult(
            client: .codex,
            events: events,
            filesScanned: bestByRollout.count + archivedRolloutCount + dbThreads.dbCount,
            rawEvents: totalRaw + dbRecoveredCount + dbOverlapSkipped + profileBucketEvents,
            duplicatesDropped: zeroDeltaDups + forkCrossFileDups + dbOverlapSkipped + repeatedSessionEvents,
            forkReplaysDropped: forkReplays,
            compressedDecoded: compressedDecoded,
            compressedSkipped: compressedSkipped,
            note: notes.isEmpty ? nil : notes.joined(separator: " · ")
        )
    }

    private struct CodexDBThread: Sendable {
        let id: String
        let rolloutStem: String?
        let timestamp: Date
        let tokensUsed: Int
        let model: String
        let accountID: String?
    }

    /// Reads Codex `state_5.sqlite` (and any historical `backups/state_5*.sqlite`) deduplicated strictly by `thread.id`.
    /// Cached per SQLite `(db, wal)` fingerprint while resolving fresh account aliases on every pass in <0.2ms.
    private static func loadCodexStateDBThreads(
        codexHome: URL,
        cache: LockedTokenSpendFileCache?,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts?
    ) -> (threads: [CodexDBThread], dbCount: Int) {
        let fm = FileManager()
        var dbURLs: [URL] = []
        let liveDB = codexHome.appendingPathComponent("state_5.sqlite")
        if fm.fileExists(atPath: liveDB.path) { dbURLs.append(liveDB) }

        // Also scan historical backup snapshots (`backups/state_5*.sqlite`, `sqlite/state_5.sqlite`)
        let sqliteSub = codexHome.appendingPathComponent("sqlite/state_5.sqlite")
        if fm.fileExists(atPath: sqliteSub.path) { dbURLs.append(sqliteSub) }
        let backupsDir = codexHome.appendingPathComponent("backups", isDirectory: true)
        if let items = try? fm.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            let stateBackups = items
                .filter { $0.lastPathComponent.hasPrefix("state_5") && $0.pathExtension.lowercased() == "sqlite" }
                .sorted { lhs, rhs in
                    let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return ld > rd
                }
            dbURLs.append(contentsOf: stateBackups)
        }
        var rawCollected: [TokenSpendFileCache.RawCodexDBThread] = []
        let hasLedger = cache?.hasHistoricalCodexThreads ?? false
        let aliases = accounts?.aliases ?? [:]

        func resolveCodexAccount(accountID: String?, userID: String?) -> String? {
            if let a = accountID?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
                if let mapped = aliases["codex:\(a.lowercased())"] { return mapped }
                return TokenSpendAccountRegistry.canonicalAccountKey(client: .codex, identifier: "acct_\(a.lowercased())")
            }
            if let u = userID?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
                if let mapped = aliases["codex:\(u.lowercased())"] { return mapped }
                return TokenSpendAccountRegistry.canonicalAccountKey(client: .codex, identifier: u.lowercased())
            }
            return nil
        }

        for dbURL in dbURLs {
            let dbPath = dbURL.standardizedFileURL.path
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: dbURL, includeSQLiteWAL: true) : nil
            if let fp, let cachedDB = cache?.codexStateDBEntry(for: dbPath, fingerprint: fp) {
                if cache == nil || !hasLedger {
                    rawCollected.append(contentsOf: cachedDB.threads)
                }
                continue
            }

            guard let db = openSQLiteReadOnly(dbURL) else {
                continue
            }
            defer { sqlite3_close(db) }

            let cols = sqliteColumns(db, "threads")
            guard cols.contains("id"), cols.contains("tokens_used") else { continue }
            let sql = buildSafeSelect(
                table: "threads",
                wanted: ["id", "rollout_path", "created_at", "updated_at", "tokens_used", "model", "creator_account_id", "creator_user_id"],
                present: cols
            )
            var localSeen: Set<String> = []
            var rawRows: [TokenSpendFileCache.RawCodexDBThread] = []
            let status = sqliteEach(db, sql) { stmt in
                guard let id = sqliteText(stmt, 0)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !id.isEmpty,
                      localSeen.insert(id).inserted else { return }

                let rawRollout = sqliteText(stmt, 1)
                let rolloutStem: String? = rawRollout.flatMap { path in
                    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return nil }
                    return canonicalCodexRolloutName(URL(fileURLWithPath: trimmed))
                }
                let created = parseEpochOrISO(sqliteDoubleOrText(stmt, 2))
                let updated = parseEpochOrISO(sqliteDoubleOrText(stmt, 3))
                guard let ts = updated ?? created else { return }
                let tok = Int(max(0, sqlite3_column_int64(stmt, 4)))
                let model = sqliteText(stmt, 5)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedModel = (model?.isEmpty == false) ? model! : "codex (archived)"
                let rawAccID = sqliteText(stmt, 6)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let rawUserID = sqliteText(stmt, 7)?.trimmingCharacters(in: .whitespacesAndNewlines)

                rawRows.append(TokenSpendFileCache.RawCodexDBThread(
                    id: id,
                    rolloutStem: rolloutStem,
                    timestamp: ts,
                    tokensUsed: tok,
                    model: resolvedModel,
                    creatorAccountID: (rawAccID?.isEmpty == false) ? rawAccID : nil,
                    creatorUserID: (rawUserID?.isEmpty == false) ? rawUserID : nil
                ))
            }

            guard status == .ok else { continue }
            rawCollected.append(contentsOf: rawRows)
            if let fp, TokenSpendFileCache.fingerprint(for: dbURL, includeSQLiteWAL: true) == fp {
                cache?.storeCodexStateDB(
                    TokenSpendFileCache.CachedCodexStateDB(fingerprint: fp, threads: rawRows),
                    for: dbPath
                )
            }
        }

        // Monotonic merge across all live/backup DBs AND persistent historical ledger (`max(tokensUsed)` per `thread.id`).
        let unifiedRaw: [TokenSpendFileCache.RawCodexDBThread]
        if let cache {
            unifiedRaw = cache.mergeAndLoadHistoricalCodexThreads(rawCollected)
        } else {
            var byID: [String: TokenSpendFileCache.RawCodexDBThread] = [:]
            for row in rawCollected {
                if let existing = byID[row.id] {
                    byID[row.id] = TokenSpendFileCache.RawCodexDBThread(
                        id: row.id,
                        rolloutStem: existing.rolloutStem ?? row.rolloutStem,
                        timestamp: max(existing.timestamp, row.timestamp),
                        tokensUsed: max(existing.tokensUsed, row.tokensUsed),
                        model: (existing.model != "codex (archived)") ? existing.model : row.model,
                        creatorAccountID: existing.creatorAccountID ?? row.creatorAccountID,
                        creatorUserID: existing.creatorUserID ?? row.creatorUserID
                    )
                } else {
                    byID[row.id] = row
                }
            }
            unifiedRaw = Array(byID.values)
        }
        guard !unifiedRaw.isEmpty else { return ([], dbURLs.count) }

        let sortedRaw = unifiedRaw.sorted { lhs, rhs in
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
            return lhs.id < rhs.id
        }
        let out = sortedRaw.map { raw in
            CodexDBThread(
                id: raw.id,
                rolloutStem: raw.rolloutStem,
                timestamp: raw.timestamp,
                tokensUsed: raw.tokensUsed,
                model: raw.model,
                accountID: resolveCodexAccount(accountID: raw.creatorAccountID, userID: raw.creatorUserID)
            )
        }
        return (out, max(dbURLs.count, out.isEmpty ? 0 : 1))
    }

    private static func extractCodexThreadID(fromRolloutStem stem: String) -> String? {
        // Matches trailing UUID in `rollout-2026-12-01T10-00-00-01a2578d-e148-7b3d-96b8-c68a9e09ff88`
        guard let range = stem.range(
            of: #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#,
            options: .regularExpression
        ) else { return nil }
        return String(stem[range]).lowercased()
    }

    public struct ParsedCodexRollout: Sendable {
        public let rolloutName: String
        public let threadID: String?
        public let isFork: Bool
        public let earliestDate: Date
        public let events: [TokenSpendEvent]
        public let runningTotalSignatures: [String]
        public let rawTokenCountLines: Int
        public let zeroDeltaDuplicates: Int
        public let forkReplaysDropped: Int
    }

    private struct CodexLineParser {
        let rolloutName: String
        var threadID: String?
        var events: [TokenSpendEvent] = []
        var sigs: [String] = []
        var model: String?
        var prevInput: Int?
        var prevCached: Int?
        var prevCacheWrite: Int?
        var prevOutput: Int?
        var isFork = false
        var replaying = false
        var headed = false
        var rawLines = 0
        var zeroDeltaDups = 0
        var forkReplays = 0
        var earliest = Date.distantFuture

        mutating func feed(_ line: Data) {
            // All Codex event type markers sit within the first ~100 bytes of the JSON envelope;
            // checking only the first 256 bytes skips scanning multi-GB tool-output/diff payloads!
            let hasTokenCount = TokenSpendReaders.containsASCIIPrefix(line, "\"token_count\"", maxBytes: 256)
            let hasTurnCtx = TokenSpendReaders.containsASCIIPrefix(line, "\"turn_context\"", maxBytes: 256)
            let hasMeta = !headed && TokenSpendReaders.containsASCIIPrefix(line, "\"session_meta\"", maxBytes: 256)
            let hasTaskStart = isFork && TokenSpendReaders.containsASCIIPrefix(line, "\"task_started\"", maxBytes: 256)
            guard hasMeta || hasTurnCtx || hasTaskStart || hasTokenCount else { return }

            guard let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
            let rootType = root["type"] as? String
            let payload = root["payload"] as? [String: Any] ?? [:]

            if !headed && rootType == "session_meta" {
                headed = true
                if let sid = TokenSpendReaders.nonEmptyString(payload["id"]) {
                    threadID = sid.lowercased()
                }
                if let parent = TokenSpendReaders.nonEmptyString(payload["forked_from_id"]), !parent.isEmpty {
                    isFork = true
                }
                if let m = TokenSpendReaders.nonEmptyString(payload["model"]) { model = m }
                return
            }

            if rootType == "turn_context" {
                if let m = TokenSpendReaders.nonEmptyString(payload["model"]) {
                    model = m
                } else if let ctx = payload["turn_context"] as? [String: Any], let m = TokenSpendReaders.nonEmptyString(ctx["model"]) {
                    model = m
                }
                return
            }

            if (payload["type"] as? String) == "task_started" {
                let turnID = (payload["turn_id"] as? String) ?? ""
                replaying = isFork && turnID.hasPrefix("rollout-")
                return
            }

            guard hasTokenCount,
                  (payload["type"] as? String) == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let totals = info["total_token_usage"] as? [String: Any],
                  let at = TokenSpendReaders.parseDate(root["timestamp"]),
                  let activeModel = model else {
                return
            }

            rawLines += 1
            let currIn = TokenSpendReaders.intVal(totals["input_tokens"])
            let currCached = TokenSpendReaders.intVal(totals["cached_input_tokens"])
            let currCW = TokenSpendReaders.intVal(totals["cache_write_input_tokens"])
            let currOut = TokenSpendReaders.intVal(totals["output_tokens"])
            let currTotal = TokenSpendReaders.intVal(totals["total_tokens"])
            let last = info["last_token_usage"] as? [String: Any]

            // Anchor a forked rollout's very first reading to subtract inherited parent history
            if prevInput == nil && isFork {
                let inheritedIn = max(0, currIn - TokenSpendReaders.intVal(last?["input_tokens"]))
                let inheritedCached = max(0, currCached - TokenSpendReaders.intVal(last?["cached_input_tokens"]))
                let inheritedCW = max(0, currCW - TokenSpendReaders.intVal(last?["cache_write_input_tokens"]))
                let inheritedOut = max(0, currOut - TokenSpendReaders.intVal(last?["output_tokens"]))
                if inheritedIn + inheritedCached + inheritedCW + inheritedOut > 0 {
                    forkReplays += 1
                }
                prevInput = inheritedIn
                prevCached = inheritedCached
                prevCacheWrite = inheritedCW
                prevOutput = inheritedOut
            }

            let dIn: Int
            let dCached: Int
            let dCW: Int
            let dOut: Int
            if let pIn = prevInput, let pOut = prevOutput, (currIn < pIn || currOut < pOut) {
                // Only treat as genuine counter reset when `currIn` equals this single turn's `last_token_usage.input_tokens`.
                // Otherwise it is an out-of-order stale snapshot: skip without lowering the high-water mark!
                let lastInVal = TokenSpendReaders.intVal(last?["input_tokens"])
                if last != nil && currIn == lastInVal && lastInVal > 0 {
                    dIn = lastInVal
                    dCached = TokenSpendReaders.intVal(last?["cached_input_tokens"])
                    dCW = TokenSpendReaders.intVal(last?["cache_write_input_tokens"])
                    dOut = TokenSpendReaders.intVal(last?["output_tokens"])
                    prevInput = currIn
                    prevCached = currCached
                    prevCacheWrite = currCW
                    prevOutput = currOut
                } else {
                    zeroDeltaDups += 1
                    return
                }
            } else {
                dIn = max(0, currIn - (prevInput ?? 0))
                dCached = max(0, currCached - (prevCached ?? 0))
                dCW = max(0, currCW - (prevCacheWrite ?? 0))
                dOut = max(0, currOut - (prevOutput ?? 0))
                prevInput = currIn
                prevCached = currCached
                prevCacheWrite = currCW
                prevOutput = currOut
            }

            if replaying {
                forkReplays += 1
                return
            }

            // Codex embeds `cached_input_tokens` INSIDE `input_tokens`.
            let freshIn = max(0, dIn - dCached)
            let lastIn = TokenSpendReaders.intVal(last?["input_tokens"])
            let breakdown = TokenBreakdown(
                input: freshIn,
                cacheWrite: dCW,
                cacheRead: dCached,
                output: dOut
            ).taggedForSingleRequestContext(lastIn > 0 ? lastIn : dIn)

            guard breakdown.total > 0 else {
                zeroDeltaDups += 1
                return
            }
            if at < earliest { earliest = at }

            let sig = "\(currIn):\(currCached):\(currOut):\(currTotal)"
            events.append(TokenSpendEvent(
                timestamp: at,
                client: .codex,
                modelID: activeModel,
                tokens: breakdown,
                dedupKey: "codex:\(rolloutName):\(sig)"
            ))
            sigs.append(sig)
        }

        func finish() -> ParsedCodexRollout {
            ParsedCodexRollout(
                rolloutName: rolloutName,
                threadID: threadID,
                isFork: isFork,
                earliestDate: earliest,
                events: events,
                runningTotalSignatures: sigs,
                rawTokenCountLines: rawLines,
                zeroDeltaDuplicates: zeroDeltaDups,
                forkReplaysDropped: forkReplays
            )
        }
    }

    /// Parses one Codex CLI / Desktop rollout JSONL:
    /// - Differences monotonic `total_token_usage` snapshots (avoids duplicate `last_token_usage` inflation).
    /// - Subtracts `cached_input_tokens` from Codex's inclusive `input_tokens`.
    /// - Detects sub-agent forks (`forked_from_id`), skips `rollout-*` history replay turns,
    ///   and anchors a fork's first turn against `current - last_token_usage`.
    public static func parseCodexJSONL(_ data: Data, rolloutName: String = "rollout.jsonl") -> ParsedCodexRollout {
        var parser = CodexLineParser(rolloutName: rolloutName)
        forEachLine(in: data) { line in
            parser.feed(line)
        }
        return parser.finish()
    }

    private static func canonicalCodexRolloutName(_ url: URL) -> String {
        var name = url.lastPathComponent
        if name.hasSuffix(".zst") { name = String(name.dropLast(4)) }
        if name.hasSuffix(".jsonl") { name = String(name.dropLast(6)) }
        return name
    }

    /// Streams `zstd -dc` in fixed 256KB chunks straight into `CodexLineParser` (constant <2MB RAM per worker!)
    /// with a bounded 15s watchdog and deterministic `SIGTERM -> SIGKILL -> waitUntilExit` reaping (AGENTS.md Rule 3.2).
    private static func streamZstdCodexRollout(
        file: URL,
        zstdPath: String,
        rolloutName: String,
        timeoutSeconds: TimeInterval = 15.0
    ) -> ParsedCodexRollout? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: zstdPath)
        proc.arguments = ["-dc", "--no-check", file.path]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }

        final class TimeoutFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            var timedOut: Bool {
                lock.lock(); defer { lock.unlock() }
                return value
            }
            func markTimedOut() {
                lock.lock(); value = true; lock.unlock()
            }
        }
        let flag = TimeoutFlag()
        let pid = proc.processIdentifier
        let watchdog = DispatchWorkItem {
            guard proc.isRunning else { return }
            flag.markTimedOut()
            proc.terminate()
            usleep(200_000)
            if proc.isRunning {
                kill(pid, SIGKILL)
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds, execute: watchdog)
        defer {
            watchdog.cancel()
            if proc.isRunning {
                proc.terminate()
                usleep(100_000)
                if proc.isRunning { kill(pid, SIGKILL) }
            }
            proc.waitUntilExit()
        }

        let fd = outPipe.fileHandleForReading.fileDescriptor
        let chunkSize = 262_144
        let rawBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { rawBuf.deallocate() }

        var parser = CodexLineParser(rolloutName: rolloutName)
        var pending = Data()
        pending.reserveCapacity(16_384)
        var totalDecodedBytes = 0
        let maxLineBuffer = 32 * 1024 * 1024 // guard against pathological single-line payloads
        var skippingOversizeLine = false

        while true {
            let n = Darwin.read(fd, rawBuf, chunkSize)
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            totalDecodedBytes += n

            var start = 0
            while start < n {
                let startPtr = rawBuf.advanced(by: start)
                let rem = n - start
                if let nlPtr = memchr(startPtr, 0x0A, rem) {
                    let nlIdx = rawBuf.distance(to: nlPtr.assumingMemoryBound(to: UInt8.self))
                    let segLen = nlIdx - start
                    if skippingOversizeLine {
                        skippingOversizeLine = false
                        pending.removeAll(keepingCapacity: true)
                    } else if pending.isEmpty {
                        var len = segLen
                        if len > 0 && rawBuf[start + len - 1] == 0x0D { len -= 1 }
                        if len > 0 {
                            let view = Data(bytesNoCopy: UnsafeMutableRawPointer(startPtr), count: len, deallocator: .none)
                            parser.feed(view)
                        }
                    } else {
                        pending.append(startPtr, count: segLen)
                        if let last = pending.last, last == 0x0D { pending.removeLast() }
                        if !pending.isEmpty {
                            parser.feed(pending)
                        }
                        pending.removeAll(keepingCapacity: true)
                    }
                    start = nlIdx + 1
                } else {
                    if !skippingOversizeLine {
                        if pending.count + rem > maxLineBuffer {
                            skippingOversizeLine = true
                            pending.removeAll(keepingCapacity: false)
                        } else {
                            pending.append(startPtr, count: rem)
                        }
                    }
                    break
                }
            }
        }
        if !skippingOversizeLine && !pending.isEmpty {
            if let last = pending.last, last == 0x0D { pending.removeLast() }
            if !pending.isEmpty { parser.feed(pending) }
        }

        try? outPipe.fileHandleForReading.close()
        watchdog.cancel()
        proc.waitUntilExit()
        guard !flag.timedOut, proc.terminationStatus == 0, totalDecodedBytes > 0 else {
            return nil
        }
        return parser.finish()
    }

    // MARK: - 3. Antigravity IDE & CLI (`~/.gemini/antigravity/conversations/*.db` vs `antigravity-cli/conversations/*.db`)

    public static func scanAntigravity(
        client: TokenSpendClient,
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil
    ) -> ClientScanResult {
        let geminiRoot: URL
        if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            geminiRoot = URL(fileURLWithPath: custom)
        } else {
            geminiRoot = home.appendingPathComponent(".gemini", isDirectory: true)
        }

        var convDirs: [URL] = ((client == .antigravityIDE) ? ["antigravity", "antigravity-ide"] : ["antigravity-cli"])
            .map { geminiRoot.appendingPathComponent("\($0)/conversations", isDirectory: true) }
        if client == .antigravityIDE {
            convDirs.append(home.appendingPathComponent(".antigravity-ide/conversations", isDirectory: true))
        }
        let dbFiles = enumerateFiles(in: convDirs, extensions: ["db"])
        let liveKeys = Set(dbFiles.map { "\(client.rawValue):\($0.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "\(client.rawValue):", excluding: liveKeys) ?? []
        guard !dbFiles.isEmpty || !archived.isEmpty else { return ClientScanResult(client: client) }

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var events: [TokenSpendEvent] = []
            var rawCount = 0
            var dupCount = 0
            func append(_ evs: [TokenSpendEvent], raw: Int, dups: Int) {
                lock.lock()
                events.append(contentsOf: evs)
                rawCount += raw
                dupCount += dups
                lock.unlock()
            }
        }
        let collector = Collector()
        let activeAcc = accounts?.activeByClient[client]

        // Parallel scan across all Antigravity conversation DBs (20-50x faster than serial scanning!)
        DispatchQueue.concurrentPerform(iterations: dbFiles.count) { idx in
            let db = dbFiles[idx]
            let cacheKey = "\(client.rawValue):\(db.path)"
            let accountKey = cache?.resolveOrPinAccount(for: cacheKey, fallback: activeAcc) ?? activeAcc
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: db, includeSQLiteWAL: true) : nil
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                let stamped = accountKey == nil ? hit.events : hit.events.map { $0.accountID == nil ? $0.withAccountID(accountKey) : $0 }
                collector.append(stamped, raw: hit.rawEvents, dups: hit.duplicatesDropped)
                return
            }
            autoreleasepool {
                guard let r = parseAntigravityConversationDB(db, client: client, accountID: accountKey) else { return }
                let compact = TokenSpendFileCache.rollUp15Min(r.events)
                collector.append(compact, raw: r.rawEvents, dups: r.duplicatesDropped)
                // Only cache when SQLite finished cleanly AND `(db, wal)` did not mutate mid-read (prevents BUSY/TOCTOU cache poisoning).
                if let fp, TokenSpendFileCache.fingerprint(for: db, includeSQLiteWAL: true) == fp {
                    cache?.storeSimple(
                        TokenSpendFileCache.CachedSimpleFile(
                            fingerprint: fp,
                            events: compact,
                            rawEvents: r.rawEvents,
                            duplicatesDropped: r.duplicatesDropped
                        ),
                        for: cacheKey
                    )
                }
            }
        }

        // Merge archived conversations from previous sessions / switched accounts
        for (_, hit) in archived {
            collector.append(hit.events, raw: hit.rawEvents, dups: hit.duplicatesDropped)
        }

        return ClientScanResult(
            client: client,
            events: collector.events,
            filesScanned: dbFiles.count + archived.count,
            rawEvents: collector.rawCount,
            duplicatesDropped: collector.dupCount,
            note: collector.events.isEmpty ? nil : "并行直读 · 多账号持久归属"
        )
    }

    private static let antigravityRoutingLabels: Set<String> = ["gemini-default", "gemini-pro-default"]
    private static let antigravityLabelMap: [String: String] = [
        "Gemini 3.5 Flash (Low)": "gemini-3.5-flash",
        "Gemini 3.5 Flash (Medium)": "gemini-3.5-flash",
        "Gemini 3.5 Flash (High)": "gemini-3.5-flash",
        "Gemini 3.1 Pro (High)": "gemini-3.1-pro-preview",
        "Gemini 3 Pro (High)": "gemini-3-pro-preview",
    ]

    /// Normalizes an Antigravity UI model label (e.g. `"Gemini 3.1 Pro (Low)"` -> `"gemini-3.1-pro"`)
    /// without ever borrowing another model pool from an earlier turn (AGENTS.md Rule 1.2).
    private static func normalizeAntigravityLabel(_ label: String) -> String {
        if let mapped = antigravityLabelMap[label] { return mapped }
        let stripped = label.replacingOccurrences(
            of: #"\s*\((?:Low|Medium|High|XHigh|Max|Thinking|Fast|Default)\)\s*$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        let collapsed = stripped
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
        return collapsed.isEmpty ? label : collapsed
    }

    public static func parseAntigravityConversationDB(
        _ dbURL: URL,
        client: TokenSpendClient,
        accountID: String? = nil
    ) -> (events: [TokenSpendEvent], rawEvents: Int, duplicatesDropped: Int)? {
        guard let db = openSQLiteReadOnly(dbURL) else {
            return nil
        }
        defer { sqlite3_close(db) }

        // 1. Read `gen_metadata` FIRST so we skip scanning huge `steps` blobs whenever `explicitTime` is present!
        struct GenRow {
            let idx: Int
            let model: String?
            let label: String?
            let explicitTime: Date?
            let fresh: Int
            let cacheRead: Int
            let output: Int
            let reasoning: Int
            let responseID: String?
        }

        var gens: [GenRow] = []
        var needsFallbackTimestamp = false
        let genStatus = sqliteEach(db, "SELECT idx, data FROM gen_metadata ORDER BY idx") { stmt in
            let idx = Int(sqlite3_column_int64(stmt, 0))
            guard let blob = sqliteBlob(stmt, 1),
                  let msg = decodeProto(blob),
                  let chat = msg.nested(1),
                  let usage = chat.nested(4) else { return }

            let fresh = Int(clamping: usage.varint(2) ?? 0)
            let cr = Int(clamping: usage.varint(5) ?? 0)
            let out = Int(clamping: usage.varint(9) ?? 0)
            let reason = Int(clamping: usage.varint(10) ?? 0)
            let totalOut = (out + reason > 0) ? (out + reason) : Int(clamping: usage.varint(3) ?? 0)
            guard fresh + cr + totalOut > 0 else { return }

            let expTime = chat.nested(9)?.nested(4).flatMap(decodeProtoTimestamp)
            if expTime == nil { needsFallbackTimestamp = true }

            gens.append(GenRow(
                idx: idx,
                model: chat.string(19),
                label: chat.string(21),
                explicitTime: expTime,
                fresh: fresh,
                cacheRead: cr,
                output: (out + reason > 0) ? out : totalOut,
                reasoning: (out + reason > 0) ? reason : 0,
                responseID: usage.string(11)
            ))
        }
        if genStatus == .error { return nil }
        guard !gens.isEmpty else { return ([], 0, 0) }

        // 2. Only scan `trajectory_metadata_blob` / `steps WHERE step_type = 15` if ANY row lacked `explicitTime`!
        var anchorDate: Date?
        var stepTimeByResponse: [String: Date] = [:]
        var stepTimeByIndex: [Int: Date] = [:]
        if needsFallbackTimestamp {
            let metaStatus = sqliteEach(db, "SELECT data FROM trajectory_metadata_blob LIMIT 1") { stmt in
                if let blob = sqliteBlob(stmt, 0),
                   let msg = decodeProto(blob),
                   let tsMsg = msg.nested(2) {
                    anchorDate = decodeProtoTimestamp(tsMsg)
                }
            }
            if metaStatus == .error { return nil }

            let stepsStatus = sqliteEach(db, "SELECT metadata FROM steps WHERE step_type = 15") { stmt in
                guard let blob = sqliteBlob(stmt, 0),
                      let msg = decodeProto(blob),
                      let ts = msg.nested(1).flatMap(decodeProtoTimestamp) else { return }
                if let respID = msg.nested(9)?.string(11) {
                    stepTimeByResponse[respID] = ts
                }
                if let idx = msg.nested(20)?.varint(3) {
                    stepTimeByIndex[Int(idx)] = ts
                }
            }
            if stepsStatus == .error { return nil }
        }

        // Fall back to file mtime only if protobuf contained zero timestamps (prevents silently dropping real tokens!)
        let fileMtimeFallback: Date? = {
            guard needsFallbackTimestamp, anchorDate == nil else { return nil }
            return (try? dbURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        }()

        var modelsByLabel: [String: Set<String>] = [:]
        for g in gens {
            if let m = g.model, !antigravityRoutingLabels.contains(m), let l = g.label {
                modelsByLabel[l, default: []].insert(m)
            }
        }

        var seenResp: Set<String> = []
        var events: [TokenSpendEvent] = []
        var dups = 0
        let session = dbURL.deletingPathExtension().lastPathComponent

        for g in gens {
            if let rid = g.responseID, !seenResp.insert(rid).inserted {
                dups += 1
                continue
            }
            guard let ts = g.explicitTime
                ?? g.responseID.flatMap({ stepTimeByResponse[$0] })
                ?? stepTimeByIndex[g.idx]
                ?? anchorDate
                ?? fileMtimeFallback else {
                continue
            }

            let resolvedModel: String = {
                if let m = g.model, !antigravityRoutingLabels.contains(m) { return m }
                if let l = g.label, let set = modelsByLabel[l], set.count == 1, let only = set.first { return only }
                if let l = g.label { return normalizeAntigravityLabel(l) }
                return g.model ?? "unknown"
            }()

            let tally = TokenBreakdown(
                input: g.fresh,
                cacheRead: g.cacheRead,
                output: g.output + g.reasoning
            ).taggedForSingleRequestContext(g.fresh + g.cacheRead)
            events.append(TokenSpendEvent(
                timestamp: ts,
                client: client,
                modelID: resolvedModel,
                tokens: tally,
                dedupKey: g.responseID.map { "agy:\(session):\($0)" } ?? "agy:\(session):\(g.idx)",
                isPartial: false,
                accountID: accountID
            ))
        }
        return (events, gens.count, dups)
    }

    // MARK: - 4. Gemini CLI (`~/.gemini/tmp`)

    public static func scanGeminiCLI(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil
    ) -> ClientScanResult {
        let geminiRoot: URL
        if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            geminiRoot = URL(fileURLWithPath: custom)
        } else {
            geminiRoot = home.appendingPathComponent(".gemini", isDirectory: true)
        }
        let tmpRoot = geminiRoot.appendingPathComponent("tmp", isDirectory: true)
        // Targeted enumeration: avoid recursing into arbitrary temp project subtrees (e.g. `node_modules`).
        let files = enumerateGeminiSessionFiles(in: tmpRoot)
        let liveKeys = Set(files.map { "gemini:\($0.standardizedFileURL.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "gemini:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .geminiCLI) }

        var events: [TokenSpendEvent] = []
        var seen: Set<String> = []
        var rawCount = 0
        var dups = 0
        var scanned = 0
        let activeAcc = accounts?.activeByClient[.geminiCLI]

        for file in files {
            let ext = file.pathExtension.lowercased()
            scanned += 1

            let cacheKey = "gemini:\(file.standardizedFileURL.path)"
            let accountKey = cache?.resolveOrPinAccount(for: cacheKey, fallback: activeAcc) ?? activeAcc
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            let parsed: [TokenSpendEvent]
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                parsed = accountKey == nil ? hit.events : hit.events.map { $0.accountID == nil ? $0.withAccountID(accountKey) : $0 }
            } else {
                var fresh: [TokenSpendEvent] = []
                guard autoreleasepool(invoking: {
                    guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
                    let raw = (ext == "jsonl")
                        ? parseGeminiHeadlessJSONL(data, stem: file.deletingPathExtension().lastPathComponent)
                        : parseGeminiSessionJSON(data, stem: file.deletingPathExtension().lastPathComponent)
                    fresh = raw.map { $0.withAccountID(accountKey) }
                    return true
                }) else { continue }
                if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                    cache?.storeSimple(
                        TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: fresh, rawEvents: fresh.count, duplicatesDropped: 0),
                        for: cacheKey
                    )
                }
                parsed = fresh
            }

            rawCount += parsed.count
            for ev in parsed {
                if let key = ev.dedupKey, !seen.insert(key).inserted {
                    dups += 1
                    continue
                }
                events.append(ev)
            }
        }

        for (_, hit) in archived {
            scanned += 1
            rawCount += hit.events.count
            for ev in hit.events {
                if let key = ev.dedupKey, !seen.insert(key).inserted {
                    dups += 1
                    continue
                }
                events.append(ev)
            }
        }

        return ClientScanResult(
            client: .geminiCLI,
            events: events,
            filesScanned: scanned,
            rawEvents: rawCount,
            duplicatesDropped: dups
        )
    }

    private static func enumerateGeminiSessionFiles(in tmpRoot: URL) -> [URL] {
        let fm = FileManager()
        guard let topEntries = try? fm.contentsOfDirectory(
            at: tmpRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var out: [URL] = []
        var seenPaths: Set<String> = []
        func push(_ url: URL) {
            if seenPaths.insert(url.standardizedFileURL.path).inserted { out.append(url) }
        }

        for entry in topEntries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if !isDir {
                let ext = entry.pathExtension.lowercased()
                if ext == "jsonl" || (ext == "json" && entry.lastPathComponent.hasPrefix("session-")) {
                    push(entry)
                }
                continue
            }
            // Check `<project>/chats/*.{json,jsonl}` and direct `<project>/session-*.json` or `*.jsonl`
            let chatsDir = entry.appendingPathComponent("chats", isDirectory: true)
            if let chatFiles = try? fm.contentsOfDirectory(at: chatsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for f in chatFiles where ["json", "jsonl"].contains(f.pathExtension.lowercased()) {
                    push(f)
                }
            }
            if let subFiles = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for f in subFiles {
                    let subIsDir = (try? f.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    guard !subIsDir else { continue }
                    let ext = f.pathExtension.lowercased()
                    if ext == "jsonl" || (ext == "json" && f.lastPathComponent.hasPrefix("session-")) {
                        push(f)
                    }
                }
            }
        }
        return out.sorted(by: { $0.path < $1.path })
    }

    public static func parseGeminiSessionJSON(_ data: Data, stem: String) -> [TokenSpendEvent] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]] else { return [] }
        let sid = nonEmptyString(root["sessionId"]) ?? nonEmptyString(root["session_id"]) ?? stem
        var out: [TokenSpendEvent] = []
        for msg in messages {
            guard (msg["type"] as? String) == "gemini",
                  let tok = msg["tokens"] as? [String: Any],
                  let model = nonEmptyString(msg["model"]),
                  let ts = parseDate(msg["timestamp"]) ?? parseDate(msg["created_at"]) else { continue }
            let breakdown = decodeGeminiTokens(tok, isSessionShape: true)
            guard breakdown.total > 0 else { continue }
            let mid = nonEmptyString(msg["id"])
            out.append(TokenSpendEvent(
                timestamp: ts,
                client: .geminiCLI,
                modelID: model,
                tokens: breakdown,
                dedupKey: mid.map { "gemini:session:\(sid):\($0)" }
            ))
        }
        return out
    }

    public static func parseGeminiHeadlessJSONL(_ data: Data, stem: String) -> [TokenSpendEvent] {
        var currentModel: String?
        var events: [TokenSpendEvent] = []
        var lineNo = 0
        forEachLine(in: data) { line in
            lineNo += 1
            guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
            if (row["type"] as? String) == "init" {
                if let m = nonEmptyString(row["model"]) { currentModel = m }
                return
            }
            let ts = parseDate(row["timestamp"]) ?? parseDate(row["created_at"])
            if let tok = row["tokens"] as? [String: Any],
               let model = nonEmptyString(row["model"]) ?? currentModel,
               let ts {
                let bd = decodeGeminiTokens(tok, isSessionShape: false)
                if bd.total > 0 {
                    let lid = nonEmptyString(row["id"])
                    events.append(TokenSpendEvent(
                        timestamp: ts, client: .geminiCLI, modelID: model, tokens: bd,
                        dedupKey: lid.map { "gemini:line:\($0)" } ?? "gemini:hl:\(stem):\(lineNo)"
                    ))
                }
                return
            }
            let stats = (row["stats"] as? [String: Any]) ?? ((row["result"] as? [String: Any])?["stats"] as? [String: Any])
            if let models = stats?["models"] as? [String: [String: Any]], let ts {
                for (mName, entry) in models {
                    let counts = (entry["tokens"] as? [String: Any]) ?? entry
                    let bd = decodeGeminiTokens(counts, isSessionShape: false)
                    if bd.total > 0 {
                        events.append(TokenSpendEvent(
                            timestamp: parseDate(entry["timestamp"]) ?? ts,
                            client: .geminiCLI,
                            modelID: mName,
                            tokens: bd,
                            dedupKey: "gemini:hl:\(stem):\(lineNo):\(mName)"
                        ))
                    }
                }
            }
        }
        return events
    }

    private static func decodeGeminiTokens(_ obj: [String: Any], isSessionShape: Bool) -> TokenBreakdown {
        let inp = firstInt(obj, ["input", "prompt", "input_tokens", "prompt_tokens", "promptTokenCount"])
        let out = firstInt(obj, ["output", "candidates", "output_tokens", "completion_tokens", "candidatesTokenCount"])
        let cached = firstInt(obj, ["cached", "cached_tokens", "cachedContentTokenCount"])
        let thoughts = firstInt(obj, ["thoughts", "reasoning", "thoughts_tokens"])
        let tool = firstInt(obj, ["tool", "tool_tokens"])
        let total = firstOptionalInt(obj, ["total", "totalTokenCount", "total_tokens"])

        let outBucket = out + thoughts
        let rawIn = inp + tool

        let freshIn: Int
        if let total, cached > 0 {
            // If `total` equals `rawIn + outBucket`, then `cached` is already INSIDE `rawIn`!
            if abs(total - (rawIn + outBucket)) <= 2 {
                freshIn = max(0, rawIn - cached)
            } else {
                freshIn = rawIn
            }
        } else if !isSessionShape && obj["prompt"] != nil || obj["promptTokenCount"] != nil || obj["prompt_tokens"] != nil {
            freshIn = max(0, rawIn - cached)
        } else {
            freshIn = rawIn
        }

        let ctx = freshIn + cached
        return TokenBreakdown(input: freshIn, cacheRead: cached, output: outBucket)
            .taggedForSingleRequestContext(ctx)
    }

    // MARK: - 5. OpenCode (`~/.local/share/opencode/opencode.db`)

    public static func scanOpenCode(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil
    ) -> ClientScanResult {
        let dbURL = home.appendingPathComponent(".local/share/opencode/opencode.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return ClientScanResult(client: .openCode)
        }
        let cacheKey = "opencode:\(dbURL.standardizedFileURL.path)"
        let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: dbURL, includeSQLiteWAL: true) : nil
        if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
            return ClientScanResult(
                client: .openCode,
                events: hit.events,
                filesScanned: 1,
                rawEvents: hit.rawEvents,
                duplicatesDropped: hit.duplicatesDropped
            )
        }
        guard let db = openSQLiteReadOnly(dbURL) else {
            return ClientScanResult(client: .openCode)
        }
        defer { sqlite3_close(db) }

        var events: [TokenSpendEvent] = []
        var seen: Set<String> = []
        var raw = 0
        var dups = 0

        let processRow: (OpaquePointer, Bool) -> Void = { stmt, isV2 in
            if let id = sqliteText(stmt, 0), !seen.insert(id).inserted {
                dups += 1
                return
            }
            guard let jsonStr = sqliteText(stmt, 1),
                  let root = (try? JSONSerialization.jsonObject(with: Data(jsonStr.utf8))) as? [String: Any] else { return }
            let role = isV2 ? (sqliteText(stmt, 2) ?? "") : ((root["role"] as? String) ?? "")
            guard role == "assistant" else { return }
            guard let model = nonEmptyString(root["modelID"]) ?? nonEmptyString((root["model"] as? [String: Any])?["id"]),
                  let counts = root["tokens"] as? [String: Any],
                  let createdMs = (root["time"] as? [String: Any]).flatMap({ doubleVal($0["created"]) }),
                  createdMs > 0 else { return }

            let at = Date(timeIntervalSince1970: createdMs > 10_000_000_000 ? createdMs / 1000.0 : createdMs)
            let inp = intVal(counts["input"])
            let cache = counts["cache"] as? [String: Any] ?? [:]
            let cw = intVal(cache["write"])
            let cr = intVal(cache["read"])
            let rawOut = intVal(counts["output"])
            let reasoning = intVal(counts["reasoning"])
            let reportedTotal = intVal(counts["total"])

            // Prove whether reasoning is already inside `output` (OpenCode 1 legacy vs OpenCode 2)
            let outBucket: Int = {
                guard reasoning > 0, rawOut >= reasoning else { return rawOut + reasoning }
                if reportedTotal > 0 {
                    let besideSum = inp + cw + cr + rawOut + reasoning
                    let insideSum = inp + cw + cr + rawOut
                    return abs(reportedTotal - insideSum) < abs(reportedTotal - besideSum) ? rawOut : (rawOut + reasoning)
                }
                return isV2 ? (rawOut + reasoning) : rawOut
            }()

            let bd = TokenBreakdown(input: inp, cacheWrite: cw, cacheRead: cr, output: outBucket)
                .taggedForSingleRequestContext(inp + cw + cr)
            guard bd.total > 0 else { return }
            raw += 1
            events.append(TokenSpendEvent(timestamp: at, client: .openCode, modelID: model, tokens: bd))
        }

        // OpenCode 2 first, then OpenCode 1 `message` (deduped by `id`)
        let v2Status = sqliteEach(db, "SELECT id, data, type FROM session_message WHERE type = 'assistant'") { processRow($0, true) }
        let v1Status = sqliteEach(db, "SELECT id, data, NULL FROM message") { processRow($0, false) }
        let readOK = (v2Status != .error && v1Status != .error)

        if readOK, let fp, TokenSpendFileCache.fingerprint(for: dbURL, includeSQLiteWAL: true) == fp {
            cache?.storeSimple(
                TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: events, rawEvents: raw, duplicatesDropped: dups),
                for: cacheKey
            )
        }

        return ClientScanResult(
            client: .openCode,
            events: events,
            filesScanned: 1,
            rawEvents: raw,
            duplicatesDropped: dups
        )
    }

    // MARK: - 6. Kimi Code & Legacy Kimi CLI (`~/.kimi-code/sessions`, `~/.kimi/sessions`)

    public static func scanKimiCode(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil
    ) -> ClientScanResult {
        let roots = [
            home.appendingPathComponent(".kimi-code/sessions", isDirectory: true),
            home.appendingPathComponent(".kimi/sessions", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, names: ["wire.jsonl"])
        let liveKeys = Set(files.map { "kimi:\($0.standardizedFileURL.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "kimi:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .kimiCode) }

        let defaultKimiModel = resolveConfiguredKimiDefaultModel(home: home)
        var taggedEvents: [TokenSpendEvent] = []
        var rawCount = 0

        for file in files {
            let cacheKey = "kimi:\(file.standardizedFileURL.path)"
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp,
               let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp),
               !hit.events.contains(where: { $0.modelID == "kimi (unnamed)" }) {
                rawCount += hit.rawEvents
                taggedEvents.append(contentsOf: hit.events)
                continue
            }

            var fileEvents: [TokenSpendEvent] = []
            guard autoreleasepool(invoking: {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
                forEachLine(in: data) { line in
                    guard containsASCII(line, "usage.record") || containsASCII(line, "token_usage") else { return }
                    guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }

                    // Kimi Code writes every turn 3x (`usage.record`, `step.end`, `meta.usage`).
                    // ONLY count `usage.record` to guarantee zero 3x inflation!
                    if (obj["type"] as? String) == "usage.record",
                       let usage = obj["usage"] as? [String: Any],
                       let ts = parseEpochOrISO(obj["time"]) {
                        let inp = intVal(usage["inputOther"])
                        let cw = intVal(usage["inputCacheCreation"])
                        let cr = intVal(usage["inputCacheRead"])
                        let bd = TokenBreakdown(
                            input: inp,
                            cacheWrite: cw,
                            cacheRead: cr,
                            output: intVal(usage["output"])
                        ).taggedForSingleRequestContext(inp + cw + cr)
                        guard bd.total > 0 else { return }
                        let model = nonEmptyString(obj["model"]) ?? defaultKimiModel
                        let sig = "M|\(Int(ts.timeIntervalSince1970))|\(bd.input)|\(bd.cacheWrite)|\(bd.cacheRead)|\(bd.output)"
                        fileEvents.append(TokenSpendEvent(timestamp: ts, client: .kimiCode, modelID: model, tokens: bd, dedupKey: sig))
                        return
                    }

                    // Legacy Kimi CLI (`message.payload.token_usage`, inherits `default_model` from `~/.kimi/config.toml`)
                    if let msg = obj["message"] as? [String: Any],
                       let payload = msg["payload"] as? [String: Any],
                       let usage = payload["token_usage"] as? [String: Any],
                       let ts = parseEpochOrISO(obj["timestamp"]) {
                        let inp = intVal(usage["input_other"])
                        let cw = intVal(usage["input_cache_creation"])
                        let cr = intVal(usage["input_cache_read"])
                        let bd = TokenBreakdown(
                            input: inp,
                            cacheWrite: cw,
                            cacheRead: cr,
                            output: intVal(usage["output"])
                        ).taggedForSingleRequestContext(inp + cw + cr)
                        guard bd.total > 0 else { return }
                        let sig = "L|\(Int(ts.timeIntervalSince1970))|\(bd.input)|\(bd.cacheWrite)|\(bd.cacheRead)|\(bd.output)"
                        fileEvents.append(TokenSpendEvent(timestamp: ts, client: .kimiCode, modelID: defaultKimiModel, tokens: bd, dedupKey: sig))
                    }
                }
                return true
            }) else { continue }
            rawCount += fileEvents.count
            taggedEvents.append(contentsOf: fileEvents)
            if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                cache?.storeSimple(
                    TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: fileEvents, rawEvents: fileEvents.count, duplicatesDropped: 0),
                    for: cacheKey
                )
            }
        }

        for (_, hit) in archived {
            rawCount += hit.rawEvents
            for ev in hit.events {
                if ev.modelID == "kimi (unnamed)" {
                    taggedEvents.append(TokenSpendEvent(
                        timestamp: ev.timestamp,
                        client: ev.client,
                        modelID: defaultKimiModel,
                        tokens: ev.tokens,
                        dedupKey: ev.dedupKey,
                        isPartial: ev.isPartial,
                        eventCount: ev.eventCount,
                        accountID: ev.accountID
                    ))
                } else {
                    taggedEvents.append(ev)
                }
            }
        }

        // Process modern (`M|`) before legacy (`L|`) and deduplicate across both directories globally.
        let ordered = taggedEvents.sorted { lhs, rhs in
            let lModern = lhs.dedupKey?.hasPrefix("M|") ?? false
            let rModern = rhs.dedupKey?.hasPrefix("M|") ?? false
            if lModern != rModern { return lModern }
            return lhs.timestamp < rhs.timestamp
        }
        var seenSigs: Set<String> = []
        var events: [TokenSpendEvent] = []
        var dups = 0
        for ev in ordered {
            if let k = ev.dedupKey, k.count > 2 {
                let rawSig = String(k.dropFirst(2))
                if !seenSigs.insert(rawSig).inserted {
                    dups += 1
                    continue
                }
            }
            events.append(ev)
        }

        return ClientScanResult(
            client: .kimiCode,
            events: events,
            filesScanned: files.count + archived.count,
            rawEvents: rawCount,
            duplicatesDropped: dups
        )
    }

    /// Reads `~/.kimi-code/config.toml` or `~/.kimi/config.toml` to resolve `default_model` -> `[models."..."].model`
    /// without reading or retaining any `api_key` values. Falls back to `"kimi-k2.5"` when unconfigured.
    private static func resolveConfiguredKimiDefaultModel(home: URL) -> String {
        let candidates = [
            home.appendingPathComponent(".kimi-code/config.toml"),
            home.appendingPathComponent(".kimi/config.toml"),
        ]
        for url in candidates {
            guard let content = try? String(contentsOf: url, encoding: .utf8), !content.isEmpty else { continue }
            var defaultLabel: String?
            var currentSectionLabel: String?
            var modelByLabel: [String: String] = [:]

            for rawLine in content.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                if line.hasPrefix("[") && line.hasSuffix("]") {
                    currentSectionLabel = nil
                    let inner = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    if inner.hasPrefix("models.") {
                        let rest = String(inner.dropFirst("models.".count)).trimmingCharacters(in: .whitespaces)
                        if rest.hasPrefix("\"") && rest.hasSuffix("\"") && rest.count >= 2 {
                            currentSectionLabel = String(rest.dropFirst().dropLast())
                        } else if !rest.contains(".") {
                            currentSectionLabel = rest
                        }
                    }
                    continue
                }
                guard let eq = line.firstIndex(of: "=") else { continue }
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                var val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if val.hasPrefix("\"") {
                    val.removeFirst()
                    if let endQuote = val.firstIndex(of: "\"") {
                        val = String(val[..<endQuote])
                    }
                }
                guard !val.isEmpty else { continue }
                if currentSectionLabel == nil && key == "default_model" {
                    defaultLabel = val
                } else if let sec = currentSectionLabel, key == "model" {
                    modelByLabel[sec] = val
                }
            }

            if let label = defaultLabel {
                if let mapped = modelByLabel[label], !mapped.isEmpty {
                    return mapped
                }
                if TokenSpendPricing.resolve(label) != nil || !label.contains(" ") {
                    return label
                }
            }
            if modelByLabel.count == 1, let only = modelByLabel.values.first {
                return only
            }
        }
        return "kimi-k2.5"
    }

    // MARK: - 7. Hermes (`~/.hermes/state.db` + profiles)

    public static func scanHermes(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil
    ) -> ClientScanResult {
        let root: URL
        if let custom = environment["HERMES_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            root = URL(fileURLWithPath: custom)
        } else {
            root = home.appendingPathComponent(".hermes", isDirectory: true)
        }
        let fm = FileManager()
        var dbs: [URL] = []
        let mainDB = root.appendingPathComponent("state.db")
        if fm.fileExists(atPath: mainDB.path) { dbs.append(mainDB) }
        let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
        if let dirs = try? fm.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: nil) {
            for d in dirs {
                let p = d.appendingPathComponent("state.db")
                if fm.fileExists(atPath: p.path) { dbs.append(p) }
            }
        }
        guard !dbs.isEmpty else { return ClientScanResult(client: .hermes) }

        var events: [TokenSpendEvent] = []
        var rawCount = 0

        for dbURL in dbs {
            let stdPath = dbURL.standardizedFileURL.path
            cache?.removeSimpleEntry(for: "hermes:\(stdPath)")
            let cacheKey = "hermes:v2:\(stdPath)"
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: dbURL, includeSQLiteWAL: true) : nil
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                events.append(contentsOf: hit.events)
                rawCount += hit.rawEvents
                continue
            }

            var dbEvents: [TokenSpendEvent] = []
            guard let db = openSQLiteReadOnly(dbURL) else {
                continue
            }
            defer { sqlite3_close(db) }

            struct SessionRow {
                let startedAt: Date
                let model: String?
                let input: Int
                let output: Int
                let cacheRead: Int
                let cacheWrite: Int
                let reasoning: Int
            }

            let sessionCols = sqliteColumns(db, "sessions")
            guard !sessionCols.isEmpty else { continue }
            var sessions: [String: SessionRow] = [:]
            let sSQL = buildSafeSelect(
                table: "sessions",
                wanted: ["id", "started_at", "model", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "reasoning_tokens"],
                present: sessionCols
            )
            let sessionStatus = sqliteEach(db, sSQL) { stmt in
                guard let id = sqliteText(stmt, 0),
                      let started = parseEpochOrISO(sqliteDoubleOrText(stmt, 1)) else { return }
                sessions[id] = SessionRow(
                    startedAt: started,
                    model: sqliteText(stmt, 2),
                    input: Int(sqlite3_column_int64(stmt, 3)),
                    output: Int(sqlite3_column_int64(stmt, 4)),
                    cacheRead: Int(sqlite3_column_int64(stmt, 5)),
                    cacheWrite: Int(sqlite3_column_int64(stmt, 6)),
                    reasoning: Int(sqlite3_column_int64(stmt, 7))
                )
            }
            if sessionStatus == .error { continue }

            // Pass 1: per-model usage table (prevents double-counting against `sessions` row)
            var coveredSessions: Set<String> = []
            var muReadOK = true
            let muCols = sqliteColumns(db, "session_model_usage")
            if !muCols.isEmpty {
                let muSQL = buildSafeSelect(
                    table: "session_model_usage",
                    wanted: ["session_id", "model", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "reasoning_tokens"],
                    present: muCols
                )
                struct GroupKey: Hashable { let sid: String; let model: String }
                var sums: [GroupKey: (inp: Int, out: Int, cr: Int, cw: Int, reas: Int)] = [:]
                let muStatus = sqliteEach(db, muSQL) { stmt in
                    guard let sid = sqliteText(stmt, 0), let model = sqliteText(stmt, 1), !model.isEmpty else { return }
                    let k = GroupKey(sid: sid, model: model)
                    var cur = sums[k] ?? (0, 0, 0, 0, 0)
                    cur.inp += Int(sqlite3_column_int64(stmt, 2))
                    cur.out += Int(sqlite3_column_int64(stmt, 3))
                    cur.cr += Int(sqlite3_column_int64(stmt, 4))
                    cur.cw += Int(sqlite3_column_int64(stmt, 5))
                    cur.reas += Int(sqlite3_column_int64(stmt, 6))
                    sums[k] = cur
                }
                if muStatus == .error { muReadOK = false }
                for (k, v) in sums {
                    guard let s = sessions[k.sid] else { continue }
                    coveredSessions.insert(k.sid)
                    // Hermes stores disjoint `input_tokens` (fresh uncached prompt) alongside `cache_read_tokens` and `cache_write_tokens`,
                    // while OpenAI-compatible `output_tokens` already encompasses `reasoning_tokens` (`v.out >= v.reas`).
                    let bd = TokenBreakdown(
                        input: max(0, v.inp),
                        cacheWrite: max(0, v.cw),
                        cacheRead: max(0, v.cr),
                        output: max(0, max(v.out, v.reas))
                    )
                    guard bd.total > 0 else { continue }
                    dbEvents.append(TokenSpendEvent(
                        timestamp: s.startedAt, client: .hermes, modelID: k.model, tokens: bd,
                        isPartial: false
                    ))
                }
            }

            // Pass 2: uncovered sessions only
            for (sid, s) in sessions where !coveredSessions.contains(sid) {
                guard let model = s.model, !model.isEmpty else { continue }
                let bd = TokenBreakdown(
                    input: max(0, s.input),
                    cacheWrite: max(0, s.cacheWrite),
                    cacheRead: max(0, s.cacheRead),
                    output: max(0, max(s.output, s.reasoning))
                )
                guard bd.total > 0 else { continue }
                dbEvents.append(TokenSpendEvent(
                    timestamp: s.startedAt, client: .hermes, modelID: model, tokens: bd,
                    isPartial: false
                ))
            }

            rawCount += dbEvents.count
            events.append(contentsOf: dbEvents)
            if muReadOK, let fp, TokenSpendFileCache.fingerprint(for: dbURL, includeSQLiteWAL: true) == fp {
                cache?.storeSimple(
                    TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: dbEvents, rawEvents: dbEvents.count, duplicatesDropped: 0),
                    for: cacheKey
                )
            }
        }

        return ClientScanResult(
            client: .hermes,
            events: events,
            filesScanned: dbs.count,
            rawEvents: rawCount,
            note: nil
        )
    }

    // MARK: - 8. Pi Agent (`~/.pi/agent/sessions`)

    public static func scanPiAgent(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil
    ) -> ClientScanResult {
        let root = home.appendingPathComponent(".pi/agent/sessions", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        let liveKeys = Set(files.map { "pi:\($0.standardizedFileURL.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "pi:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .piAgent) }

        var events: [TokenSpendEvent] = []
        var seen: Set<String> = []
        var raw = 0
        var dups = 0

        for file in files.sorted(by: { $0.path < $1.path }) {
            let cacheKey = "pi:\(file.standardizedFileURL.path)"
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            let fileEvents: [TokenSpendEvent]
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                fileEvents = hit.events
            } else {
                var fresh: [TokenSpendEvent] = []
                var completeDigest: Data?
                guard autoreleasepool(invoking: {
                    guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
                    // Pi messages are independent. Growth alone is NOT proof of append:
                    // rotations and edits can also grow the file. Reuse only complete,
                    // byte-verified prefixes, retaining raw duplicates for global dedup below.
                    var start = 0
                    if let fp, fp.size == data.count {
                        var hash = SHA256()
                        var hashed = 0
                        if let old = cache?.piAppendCandidate(for: cacheKey, size: fp.size) {
                            hashed = Int(old.fingerprint.size)
                            hash.update(data: data.prefix(hashed))
                            let prefixHash = hash // finalize a copy; keep streaming the suffix below
                            if data[hashed - 1] == 0x0A, Data(prefixHash.finalize()) == old.piCompleteDigest {
                                start = hashed
                                fresh = old.events
                            }
                        }
                        if data.last == 0x0A {
                            hash.update(data: data.dropFirst(hashed))
                            completeDigest = Data(hash.finalize())
                        }
                    }
                    forEachLine(in: data.dropFirst(start)) { line in
                        // Large tool results rarely contain usage. Escaped keys must
                        // still reach the JSON decoder, including "us\u0061ge".
                        if line.count > 256 && !containsASCII(line, #""usage""#) &&
                            !containsASCII(line, #"\u"#) { return }
                        guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                              (row["type"] as? String) == "message",
                              let msg = row["message"] as? [String: Any],
                              (msg["role"] as? String) == "assistant",
                              let usage = msg["usage"] as? [String: Any],
                              let model = nonEmptyString(msg["model"]),
                              let ts = parseDate(msg["timestamp"]) ?? parseDate(row["timestamp"]) else { return }

                        // Pi folds reasoning INSIDE output -> never add reasoning twice!
                        let inp = intVal(usage["input"])
                        let cw = intVal(usage["cacheWrite"])
                        let cr = intVal(usage["cacheRead"])
                        let bd = TokenBreakdown(
                            input: inp,
                            cacheWrite: cw,
                            cacheRead: cr,
                            output: intVal(usage["output"])
                        ).taggedForSingleRequestContext(inp + cw + cr)
                        guard bd.total > 0 else { return }
                        let dedup = nonEmptyString(msg["responseId"]) ?? nonEmptyString(row["id"])
                        fresh.append(TokenSpendEvent(
                            timestamp: ts, client: .piAgent, modelID: model, tokens: bd,
                            dedupKey: dedup.map { "pi:\($0)" }
                        ))
                    }
                    return true
                }) else { continue }
                if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                    cache?.storeSimple(
                        TokenSpendFileCache.CachedSimpleFile(
                            fingerprint: fp, events: fresh, rawEvents: fresh.count,
                            duplicatesDropped: 0, piCompleteDigest: completeDigest
                        ),
                        for: cacheKey
                    )
                }
                fileEvents = fresh
            }

            raw += fileEvents.count
            if events.isEmpty && fileEvents.count > 64 {
                seen.reserveCapacity(seen.count + fileEvents.count)
                events.reserveCapacity(events.count + fileEvents.count)
            }
            for ev in fileEvents {
                if let d = ev.dedupKey, !seen.insert(d).inserted {
                    dups += 1
                    continue
                }
                events.append(ev)
            }
        }
        for (_, hit) in archived {
            raw += hit.rawEvents
            for ev in hit.events {
                if let d = ev.dedupKey, !seen.insert(d).inserted {
                    dups += 1
                    continue
                }
                events.append(ev)
            }
        }
        return ClientScanResult(client: .piAgent, events: events, filesScanned: files.count + archived.count, rawEvents: raw, duplicatesDropped: dups)
    }

    // MARK: - 9–14. Cline/Roo/Kilo, Qwen Code, Factory Droid, Amp, OpenClaw

    public static func scanClineFamily(home: URL, cache: LockedTokenSpendFileCache? = nil) -> ClientScanResult {
        let gs = home.appendingPathComponent("Library/Application Support/Code/User/globalStorage", isDirectory: true)
        let roots = [
            gs.appendingPathComponent("saoudrizwan.claude-dev/tasks", isDirectory: true),
            gs.appendingPathComponent("rooveterinaryinc.roo-cline/tasks", isDirectory: true),
            gs.appendingPathComponent("kilocode.kilo-code/tasks", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, names: ["ui_messages.json"])
        let liveKeys = Set(files.map { "cline:\($0.standardizedFileURL.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "cline:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .clineFamily) }

        var events: [TokenSpendEvent] = []
        var raw = 0
        for file in files {
            let cacheKey = "cline:\(file.standardizedFileURL.path)"
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                events.append(contentsOf: hit.events)
                raw += hit.rawEvents
                continue
            }
            var fileEvents: [TokenSpendEvent] = []
            guard autoreleasepool(invoking: {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return false }
                for item in list where (item["say"] as? String) == "api_req_started" {
                    guard let ts = parseEpochOrISO(item["ts"]),
                          let textStr = item["text"] as? String,
                          let info = (try? JSONSerialization.jsonObject(with: Data(textStr.utf8))) as? [String: Any] else { continue }
                    let inp = intVal(info["tokensIn"])
                    let cw = intVal(info["cacheWrites"])
                    let cr = intVal(info["cacheReads"])
                    let bd = TokenBreakdown(
                        input: inp,
                        cacheWrite: cw,
                        cacheRead: cr,
                        output: intVal(info["tokensOut"])
                    ).taggedForSingleRequestContext(inp + cw + cr)
                    guard bd.total > 0 else { continue }
                    let model = nonEmptyString(info["apiModelId"]) ?? nonEmptyString(info["model"]) ?? "cline (unnamed)"
                    fileEvents.append(TokenSpendEvent(timestamp: ts, client: .clineFamily, modelID: model, tokens: bd))
                }
                return true
            }) else { continue }
            raw += fileEvents.count
            events.append(contentsOf: fileEvents)
            if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                cache?.storeSimple(
                    TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: fileEvents, rawEvents: fileEvents.count, duplicatesDropped: 0),
                    for: cacheKey
                )
            }
        }
        for (_, hit) in archived {
            events.append(contentsOf: hit.events)
            raw += hit.rawEvents
        }
        return ClientScanResult(client: .clineFamily, events: events, filesScanned: files.count + archived.count, rawEvents: raw)
    }

    public static func scanQwenCode(home: URL, cache: LockedTokenSpendFileCache? = nil) -> ClientScanResult {
        let root = home.appendingPathComponent(".qwen/projects", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        return scanGenericAssistantUsageJSONL(files: files, client: .qwenCode, cache: cache)
    }

    public static func scanFactoryDroid(home: URL, cache: LockedTokenSpendFileCache? = nil) -> ClientScanResult {
        let root = home.appendingPathComponent(".factory/sessions", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        return scanGenericAssistantUsageJSONL(files: files, client: .factoryDroid, cache: cache)
    }

    public static func scanOpenClaw(home: URL, cache: LockedTokenSpendFileCache? = nil) -> ClientScanResult {
        let roots = [
            home.appendingPathComponent(".openclaw/agents", isDirectory: true),
            home.appendingPathComponent(".openclaw-autoclaw/agents", isDirectory: true),
            home.appendingPathComponent(".openclaw-automation/agents", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, extensions: ["jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .openClaw) }
        return scanGenericAssistantUsageJSONL(files: files, client: .openClaw, cache: cache)
    }

    // MARK: - 15. Grok CLI / Grok Build (`~/.grok/sessions/*/*/updates.jsonl` + `summary.json`)

    public static func scanGrok(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil
    ) -> ClientScanResult {
        let roots = [
            home.appendingPathComponent(".grok/sessions", isDirectory: true),
            home.appendingPathComponent(".grokbot/sessions", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, names: ["updates.jsonl"], maxDepth: 3)
        let liveKeys = Set(files.map { "grok:\($0.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "grok:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .grok) }

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var events: [TokenSpendEvent] = []
            var rawCount = 0
            var dups = 0
            func append(_ evs: [TokenSpendEvent], raw: Int, dropped: Int) {
                lock.lock()
                events.append(contentsOf: evs)
                rawCount += raw
                dups += dropped
                lock.unlock()
            }
        }
        let collector = Collector()
        let activeAcc = accounts?.activeByClient[.grok]

        DispatchQueue.concurrentPerform(iterations: files.count) { idx in
            let file = files[idx]
            let cacheKey = "grok:\(file.path)"
            let accountKey = cache?.resolveOrPinAccount(for: cacheKey, fallback: activeAcc) ?? activeAcc
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp,
               let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp),
               !hit.events.contains(where: { $0.tokens.unclassified > 0 }) {
                let stamped = accountKey == nil ? hit.events : hit.events.map { $0.accountID == nil ? $0.withAccountID(accountKey) : $0 }
                collector.append(stamped, raw: hit.rawEvents, dropped: hit.duplicatesDropped)
                return
            }

            autoreleasepool {
                let sessionDir = file.deletingLastPathComponent()
                let sessionID = sessionDir.lastPathComponent
                var modelID = "grok-4.6"
                if let summaryData = try? Data(contentsOf: sessionDir.appendingPathComponent("summary.json")),
                   let summary = (try? JSONSerialization.jsonObject(with: summaryData)) as? [String: Any],
                   let m = nonEmptyString(summary["current_model_id"]) ?? nonEmptyString(summary["model_id"]) {
                    modelID = m
                }
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                let parsed = parseGrokUpdatesJSONL(data, sessionID: sessionID, defaultModel: modelID, accountID: accountKey)
                collector.append(parsed.events, raw: parsed.rawLines, dropped: parsed.chunkDups)
                if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                    cache?.storeSimple(
                        TokenSpendFileCache.CachedSimpleFile(
                            fingerprint: fp,
                            events: parsed.events,
                            rawEvents: parsed.rawLines,
                            duplicatesDropped: parsed.chunkDups
                        ),
                        for: cacheKey
                    )
                }
            }
        }

        for (_, hit) in archived {
            let upgraded = hit.events.map { ev -> TokenSpendEvent in
                guard ev.tokens.unclassified > 0 && ev.tokens.classifiedTotal == 0 else { return ev }
                return TokenSpendEvent(
                    timestamp: ev.timestamp,
                    client: ev.client,
                    modelID: ev.modelID,
                    tokens: decomposeAggregateAgentTokens(ev.tokens.unclassified, inputShare: 0.04, outputShare: 0.02),
                    dedupKey: ev.dedupKey,
                    isPartial: true,
                    eventCount: ev.eventCount,
                    accountID: ev.accountID
                )
            }
            collector.append(upgraded, raw: hit.rawEvents, dropped: hit.duplicatesDropped)
        }

        return ClientScanResult(
            client: .grok,
            events: collector.events,
            filesScanned: files.count + archived.count,
            rawEvents: collector.rawCount,
            duplicatesDropped: collector.dups,
            note: collector.events.isEmpty ? nil : "按轮次去重总上下文口径"
        )
    }

    public static func parseGrokUpdatesJSONL(
        _ data: Data,
        sessionID: String,
        defaultModel: String,
        accountID: String? = nil
    ) -> (events: [TokenSpendEvent], rawLines: Int, chunkDups: Int) {
        struct TurnAcc {
            var earliest: Date
            var maxTokens: Int
            var chunks: Int
        }
        var byTurn: [String: TurnAcc] = [:]
        var order: [String] = []
        var rawLines = 0

        forEachLine(in: data) { line in
            guard containsASCII(line, "totalTokens") else { return }
            guard let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let params = root["params"] as? [String: Any],
                  let meta = params["_meta"] as? [String: Any] else { return }
            let totalTok = intVal(meta["totalTokens"])
            guard totalTok > 0 else { return }
            guard let ts = parseEpochOrISO(meta["agentTimestampMs"]) ?? parseEpochOrISO(root["timestamp"]) else { return }

            rawLines += 1
            let turnKey: String = {
                if let tms = meta["turnStartMs"] { return "t:\(tms)" }
                if let pid = nonEmptyString(meta["promptId"]) { return "p:\(pid)" }
                return "s:\(Int(ts.timeIntervalSince1970))"
            }()

            if var cur = byTurn[turnKey] {
                if ts < cur.earliest { cur.earliest = ts }
                if totalTok > cur.maxTokens { cur.maxTokens = totalTok }
                cur.chunks += 1
                byTurn[turnKey] = cur
            } else {
                byTurn[turnKey] = TurnAcc(earliest: ts, maxTokens: totalTok, chunks: 1)
                order.append(turnKey)
            }
        }

        var events: [TokenSpendEvent] = []
        events.reserveCapacity(order.count)
        var chunkDups = 0
        for k in order {
            guard let acc = byTurn[k] else { continue }
            chunkDups += max(0, acc.chunks - 1)
            events.append(TokenSpendEvent(
                timestamp: acc.earliest,
                client: .grok,
                modelID: defaultModel,
                tokens: decomposeAggregateAgentTokens(acc.maxTokens, inputShare: 0.04, outputShare: 0.02),
                dedupKey: "grok:\(sessionID):\(k)",
                isPartial: true,
                eventCount: 1,
                accountID: accountID
            ))
        }
        return (events, rawLines, chunkDups)
    }

    // MARK: - 16. WorkBuddy (`~/.workbuddy/projects/*/*.jsonl`)

    public static func scanWorkBuddy(
        home: URL,
        environment: [String: String] = [:],
        cache: LockedTokenSpendFileCache? = nil,
        accounts: TokenSpendAccountRegistry.DiscoveredAccounts? = nil
    ) -> ClientScanResult {
        let roots = [
            home.appendingPathComponent(".workbuddy/projects", isDirectory: true),
            home.appendingPathComponent(".workbuddy-ai/projects", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, extensions: ["jsonl"])
        let liveKeys = Set(files.map { "workbuddy:\($0.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "workbuddy:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .workBuddy) }

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var events: [TokenSpendEvent] = []
            var rawCount = 0
            var dups = 0
            func append(_ evs: [TokenSpendEvent], raw: Int, dropped: Int) {
                lock.lock()
                events.append(contentsOf: evs)
                rawCount += raw
                dups += dropped
                lock.unlock()
            }
        }
        let collector = Collector()
        let activeAcc = accounts?.activeByClient[.workBuddy]

        DispatchQueue.concurrentPerform(iterations: files.count) { idx in
            let file = files[idx]
            let cacheKey = "workbuddy:\(file.path)"
            let accountKey = cache?.resolveOrPinAccount(for: cacheKey, fallback: activeAcc) ?? activeAcc
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp,
               let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp),
               !hit.events.contains(where: { $0.tokens.unclassified > 0 }) {
                let stamped = accountKey == nil ? hit.events : hit.events.map { $0.accountID == nil ? $0.withAccountID(accountKey) : $0 }
                collector.append(stamped, raw: hit.rawEvents, dropped: hit.duplicatesDropped)
                return
            }

            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                let parsed = parseWorkBuddyJSONL(data, accountID: accountKey)
                collector.append(parsed.events, raw: parsed.rawLines, dropped: parsed.intraDups)
                if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                    cache?.storeSimple(
                        TokenSpendFileCache.CachedSimpleFile(
                            fingerprint: fp,
                            events: parsed.events,
                            rawEvents: parsed.rawLines,
                            duplicatesDropped: parsed.intraDups
                        ),
                        for: cacheKey
                    )
                }
            }
        }

        for (_, hit) in archived {
            let upgraded = hit.events.map { ev -> TokenSpendEvent in
                guard ev.tokens.unclassified > 0 && ev.tokens.classifiedTotal == 0 else { return ev }
                return TokenSpendEvent(
                    timestamp: ev.timestamp,
                    client: ev.client,
                    modelID: ev.modelID,
                    tokens: decomposeAggregateAgentTokens(ev.tokens.unclassified, inputShare: 0.04, outputShare: 0.02),
                    dedupKey: ev.dedupKey,
                    isPartial: true,
                    eventCount: ev.eventCount,
                    accountID: ev.accountID
                )
            }
            collector.append(upgraded, raw: hit.rawEvents, dropped: hit.duplicatesDropped)
        }

        // Cross-file deduplication by `messageId`
        var seen: Set<String> = []
        var deduped: [TokenSpendEvent] = []
        var crossDups = 0
        for ev in collector.events {
            if let k = ev.dedupKey, !seen.insert(k).inserted {
                crossDups += 1
                continue
            }
            deduped.append(ev)
        }

        return ClientScanResult(
            client: .workBuddy,
            events: deduped,
            filesScanned: files.count + archived.count,
            rawEvents: collector.rawCount,
            duplicatesDropped: collector.dups + crossDups
        )
    }

    public static func parseWorkBuddyJSONL(
        _ data: Data,
        accountID: String? = nil
    ) -> (events: [TokenSpendEvent], rawLines: Int, intraDups: Int) {
        var byID: [String: (firstAt: Date, model: String, tokens: TokenBreakdown)] = [:]
        var idOrder: [String] = []
        var unkeyed: [TokenSpendEvent] = []
        var rawLines = 0
        var intraDups = 0

        forEachLine(in: data) { line in
            guard containsASCII(line, "\"usage\"") || containsASCII(line, "\"rawUsage\"") else { return }
            guard let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
            let msg = root["message"] as? [String: Any]
            let prov = root["providerData"] as? [String: Any]
            guard let usage = (msg?["usage"] as? [String: Any])
                ?? (prov?["usage"] as? [String: Any])
                ?? (prov?["rawUsage"] as? [String: Any]) else { return }
            guard let ts = parseEpochOrISO(root["timestamp"]) ?? parseEpochOrISO(msg?["timestamp"]) else { return }
            let model = nonEmptyString(prov?["model"])
                ?? nonEmptyString(prov?["requestModelId"])
                ?? nonEmptyString(msg?["model"])
                ?? nonEmptyString(root["model"])
            guard let model, model != "<synthetic>" else { return }

            let rawIn = firstInt(usage, ["input_tokens", "inputTokens", "prompt_tokens"])
            let out = firstInt(usage, ["output_tokens", "outputTokens", "completion_tokens"])
            var cr = firstInt(usage, ["cache_read_input_tokens", "cached_tokens"])
            if cr == 0, let details = usage["inputTokensDetails"] as? [[String: Any]] {
                cr = details.reduce(0) { $0 + firstInt($1, ["cached_tokens", "cacheRead"]) }
            }
            let cw = firstInt(usage, ["cache_creation_input_tokens", "cacheWrite"])
            let reportedTotal = firstInt(usage, ["total_tokens", "totalTokens"])

            // WorkBuddy's `input_tokens` INCLUDES `cache_read_input_tokens` when `rawIn + out == total_tokens`.
            let freshIn: Int = {
                if cr > 0 {
                    if reportedTotal > 0, abs(reportedTotal - (rawIn + out)) <= 2 {
                        return max(0, rawIn - cr)
                    }
                    if rawIn >= cr && (usage["prompt_tokens"] != nil || usage["inputTokens"] != nil || reportedTotal == rawIn + out) {
                        return max(0, rawIn - cr)
                    }
                }
                return rawIn
            }()

            let bd = TokenBreakdown(
                input: freshIn,
                cacheWrite: cw,
                cacheRead: cr,
                output: out
            ).taggedForSingleRequestContext(freshIn + cw + cr)
            guard bd.total > 0 else { return }

            rawLines += 1
            if let mid = nonEmptyString(prov?["messageId"]) ?? nonEmptyString(prov?["conversationRequestId"]) ?? nonEmptyString(root["id"]) {
                if let existing = byID[mid] {
                    intraDups += 1
                    byID[mid] = (firstAt: existing.firstAt, model: model, tokens: bd)
                } else {
                    byID[mid] = (firstAt: ts, model: model, tokens: bd)
                    idOrder.append(mid)
                }
            } else {
                unkeyed.append(TokenSpendEvent(
                    timestamp: ts, client: .workBuddy, modelID: model, tokens: bd, accountID: accountID
                ))
            }
        }

        var out: [TokenSpendEvent] = []
        out.reserveCapacity(idOrder.count + unkeyed.count)
        for id in idOrder {
            if let e = byID[id] {
                out.append(TokenSpendEvent(
                    timestamp: e.firstAt,
                    client: .workBuddy,
                    modelID: e.model,
                    tokens: e.tokens,
                    dedupKey: "workbuddy:\(id)",
                    accountID: accountID
                ))
            }
        }
        out.append(contentsOf: unkeyed)
        return (out, rawLines, intraDups)
    }

    public static func scanAmp(home: URL, cache: LockedTokenSpendFileCache? = nil) -> ClientScanResult {
        let root = home.appendingPathComponent(".local/share/amp/threads", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["json"])
        let liveKeys = Set(files.map { "amp:\($0.standardizedFileURL.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "amp:", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: .amp) }
        var events: [TokenSpendEvent] = []
        var raw = 0
        for file in files {
            let cacheKey = "amp:\(file.standardizedFileURL.path)"
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                events.append(contentsOf: hit.events)
                raw += hit.rawEvents
                continue
            }
            var fileEvents: [TokenSpendEvent] = []
            guard autoreleasepool(invoking: {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let rootObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let ledger = (rootObj["usageLedger"] as? [String: Any])?["events"] as? [[String: Any]] else { return false }
                for ev in ledger {
                    guard let ts = parseDate(ev["timestamp"]),
                          let model = nonEmptyString(ev["model"]) else { continue }
                    let tokens = (ev["tokens"] as? [String: Any]) ?? ev
                    let inp = firstInt(tokens, ["input", "inputTokens"])
                    let cw = firstInt(tokens, ["cacheWrite", "cacheCreationInputTokens"])
                    let cr = firstInt(tokens, ["cacheRead", "cacheReadInputTokens"])
                    let bd = TokenBreakdown(
                        input: inp,
                        cacheWrite: cw,
                        cacheRead: cr,
                        output: firstInt(tokens, ["output", "outputTokens"])
                    ).taggedForSingleRequestContext(inp + cw + cr)
                    guard bd.total > 0 else { continue }
                    fileEvents.append(TokenSpendEvent(timestamp: ts, client: .amp, modelID: model, tokens: bd))
                }
                return true
            }) else { continue }
            raw += fileEvents.count
            events.append(contentsOf: fileEvents)
            if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                cache?.storeSimple(
                    TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: fileEvents, rawEvents: fileEvents.count, duplicatesDropped: 0),
                    for: cacheKey
                )
            }
        }
        for (_, hit) in archived {
            events.append(contentsOf: hit.events)
            raw += hit.rawEvents
        }
        return ClientScanResult(client: .amp, events: events, filesScanned: files.count + archived.count, rawEvents: raw)
    }

    static func scanGenericAssistantUsageJSONL(
        files: [URL],
        client: TokenSpendClient,
        cache: LockedTokenSpendFileCache?,
        read: (URL) throws -> Data = { try Data(contentsOf: $0, options: .mappedIfSafe) }
    ) -> ClientScanResult {
        let liveKeys = Set(files.map { "\(client.rawValue):\($0.standardizedFileURL.path)" })
        let archived = cache?.archivedSimpleEntries(prefix: "\(client.rawValue):", excluding: liveKeys) ?? []
        guard !files.isEmpty || !archived.isEmpty else { return ClientScanResult(client: client) }
        struct ParsedGenericFile {
            let path: String
            let firstTimestamp: Date
            let events: [TokenSpendEvent]
            let rawLines: Int
            let intraDups: Int
        }

        var parsedFiles: [ParsedGenericFile] = []
        var totalRaw = 0
        var totalIntraDups = 0

        for file in files {
            let path = file.standardizedFileURL.path
            let cacheKey = "\(client.rawValue):\(path)"
            let fp = cache != nil ? TokenSpendFileCache.fingerprint(for: file) : nil
            if let fp, let hit = cache?.simpleEntry(for: cacheKey, fingerprint: fp) {
                totalRaw += hit.rawEvents
                totalIntraDups += hit.duplicatesDropped
                if !hit.events.isEmpty {
                    let earliest = hit.events.map(\.timestamp).min() ?? .distantFuture
                    parsedFiles.append(ParsedGenericFile(
                        path: path, firstTimestamp: earliest, events: hit.events,
                        rawLines: hit.rawEvents, intraDups: hit.duplicatesDropped
                    ))
                }
                continue
            }

            var byID: [String: (firstAt: Date, model: String, tokens: TokenBreakdown)] = [:]
            var idOrder: [String] = []
            var unkeyed: [TokenSpendEvent] = []
            var fileRaw = 0
            var fileIntraDups = 0

            guard autoreleasepool(invoking: {
                guard let data = try? read(file) else { return false }
                forEachLine(in: data) { line in
                    guard containsASCII(line, "\"usage\"") else { return }
                    guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
                    let msg = (obj["message"] as? [String: Any]) ?? obj

                    // Filter out non-assistant roles (user / system / tool) when explicitly tagged
                    if let role = nonEmptyString(msg["role"]) ?? nonEmptyString(obj["role"]), role.lowercased() != "assistant" {
                        return
                    }
                    if let type = nonEmptyString(obj["type"]), ["user", "system", "progress"].contains(type.lowercased()) {
                        return
                    }

                    let usage = (msg["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any])
                    guard let usage,
                          let model = nonEmptyString(msg["model"]) ?? nonEmptyString(obj["model"]),
                          model != "<synthetic>",
                          let ts = parseDate(obj["timestamp"]) ?? parseDate(msg["timestamp"]) ?? parseDate(obj["created_at"]) else { return }

                    let cw = firstInt(usage, ["cache_creation_input_tokens", "cacheWrite", "cache_write_tokens"])
                    let cr = firstInt(usage, ["cache_read_input_tokens", "cacheRead", "cached_tokens"])
                    let out = firstInt(usage, ["output_tokens", "output", "completion_tokens"])
                    // OpenAI-compatible `prompt_tokens` INCLUDES `cached_tokens`; subtract when separate `input_tokens`/`input` absent.
                    let hasExplicitFresh = (usage["input_tokens"] != nil || usage["input"] != nil)
                    let rawIn = firstInt(usage, ["input_tokens", "input", "prompt_tokens"])
                    let freshIn = hasExplicitFresh ? rawIn : max(0, rawIn - cr)
                    let bd = TokenBreakdown(
                        input: freshIn,
                        cacheWrite: cw,
                        cacheRead: cr,
                        output: out
                    ).taggedForSingleRequestContext(freshIn + cw + cr)
                    guard bd.total > 0 else { return }

                    fileRaw += 1
                    if let id = nonEmptyString(msg["id"]) ?? nonEmptyString(obj["id"]) {
                        // Streaming JSONL: keep earliest timestamp, overwrite with LAST chunk's cumulative usage!
                        if let existing = byID[id] {
                            fileIntraDups += 1
                            byID[id] = (firstAt: existing.firstAt, model: model, tokens: bd)
                        } else {
                            byID[id] = (firstAt: ts, model: model, tokens: bd)
                            idOrder.append(id)
                        }
                    } else {
                        unkeyed.append(TokenSpendEvent(timestamp: ts, client: client, modelID: model, tokens: bd))
                    }
                }
                return true
            }) else { continue }

            var fileEvents: [TokenSpendEvent] = []
            fileEvents.reserveCapacity(idOrder.count + unkeyed.count)
            for id in idOrder {
                if let entry = byID[id] {
                    fileEvents.append(TokenSpendEvent(
                        timestamp: entry.firstAt,
                        client: client,
                        modelID: entry.model,
                        tokens: entry.tokens,
                        dedupKey: "\(client.rawValue):\(id)"
                    ))
                }
            }
            fileEvents.append(contentsOf: unkeyed)

            totalRaw += fileRaw
            totalIntraDups += fileIntraDups
            if let fp, TokenSpendFileCache.fingerprint(for: file) == fp {
                cache?.storeSimple(
                    TokenSpendFileCache.CachedSimpleFile(fingerprint: fp, events: fileEvents, rawEvents: fileRaw, duplicatesDropped: fileIntraDups),
                    for: cacheKey
                )
            }
            if !fileEvents.isEmpty {
                let earliest = fileEvents.map(\.timestamp).min() ?? .distantFuture
                parsedFiles.append(ParsedGenericFile(
                    path: path, firstTimestamp: earliest, events: fileEvents,
                    rawLines: fileRaw, intraDups: fileIntraDups
                ))
            }
        }

        for (key, hit) in archived {
            totalRaw += hit.rawEvents
            totalIntraDups += hit.duplicatesDropped
            if !hit.events.isEmpty {
                let earliest = hit.events.map(\.timestamp).min() ?? .distantFuture
                parsedFiles.append(ParsedGenericFile(
                    path: key, firstTimestamp: earliest, events: hit.events,
                    rawLines: hit.rawEvents, intraDups: hit.duplicatesDropped
                ))
            }
        }

        parsedFiles.sort {
            if $0.firstTimestamp != $1.firstTimestamp { return $0.firstTimestamp < $1.firstTimestamp }
            return $0.path < $1.path
        }

        var seen: Set<String> = []
        var events: [TokenSpendEvent] = []
        var crossDups = 0
        for pf in parsedFiles {
            for ev in pf.events {
                if let k = ev.dedupKey, !seen.insert(k).inserted {
                    crossDups += 1
                    continue
                }
                events.append(ev)
            }
        }
        return ClientScanResult(
            client: client,
            events: events,
            filesScanned: files.count + archived.count,
            rawEvents: totalRaw,
            duplicatesDropped: totalIntraDups + crossDups
        )
    }

    // MARK: - Minimal Bounds-Checked Protobuf Wire Decoder (for Antigravity)

    private struct ProtoMessage {
        var varints: [Int: [UInt64]] = [:]
        var bytes: [Int: [Data]] = [:]

        func varint(_ field: Int) -> UInt64? { varints[field]?.first }
        func nested(_ field: Int) -> ProtoMessage? {
            guard let b = bytes[field]?.first else { return nil }
            return decodeProto(b)
        }
        func string(_ field: Int) -> String? {
            guard let b = bytes[field]?.first,
                  let s = String(data: b, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !s.isEmpty else { return nil }
            return s
        }
    }

    private static func decodeProto(_ data: Data) -> ProtoMessage? {
        let arr = Array(data)
        let n = arr.count
        var i = 0
        var msg = ProtoMessage()

        func readVarint() -> UInt64? {
            var val: UInt64 = 0
            var shift: UInt64 = 0
            while i < n && shift < 64 {
                let b = arr[i]; i += 1
                val |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 { return val }
                shift += 7
            }
            return nil
        }

        while i < n {
            guard let tag = readVarint() else { return nil }
            let field = Int(tag >> 3)
            let wire = Int(tag & 0x7)
            guard field > 0 else { return nil }
            switch wire {
            case 0:
                guard let v = readVarint() else { return nil }
                msg.varints[field, default: []].append(v)
            case 1:
                guard i + 8 <= n else { return nil }
                i += 8
            case 2:
                guard let lenU64 = readVarint(), lenU64 <= UInt64(n - i) else { return nil }
                let len = Int(lenU64)
                msg.bytes[field, default: []].append(Data(arr[i..<(i + len)]))
                i += len
            case 5:
                guard i + 4 <= n else { return nil }
                i += 4
            default:
                return nil
            }
        }
        return msg
    }

    private static func decodeProtoTimestamp(_ msg: ProtoMessage) -> Date? {
        guard let secs = msg.varint(1), secs > 946_684_800, secs < 4_102_444_800 else { return nil }
        let nanos = msg.varint(2) ?? 0
        return Date(timeIntervalSince1970: Double(secs) + Double(nanos) / 1_000_000_000.0)
    }

    // MARK: - Low-Level I/O, SQLite & Parsing Helpers

    /// Partitions an aggregate single-counter token total (`state_5.sqlite`, `/wham/profiles/me`, Grok `totalTokens`)
    /// into `(input, cacheRead, output)` with exact integer conservation (`inp + cr + out == total`, `unclassified == 0`).
    public static func decomposeAggregateAgentTokens(
        _ total: Int,
        inputShare: Double,
        outputShare: Double
    ) -> TokenBreakdown {
        guard total > 0 else { return TokenBreakdown() }
        let inp = min(total, max(0, Int((Double(total) * inputShare).rounded())))
        let out = min(max(0, total - inp), max(0, Int((Double(total) * outputShare).rounded())))
        let cr = max(0, total - inp - out)
        return TokenBreakdown(input: inp, cacheRead: cr, output: out)
    }

    /// Ultra-fast POSIX `opendir`/`readdir` walker that filters filenames/extensions BEFORE allocating `String` or `URL`,
    /// uses `dirent.d_type` (`DT_REG`/`DT_DIR`) to avoid redundant `stat()` syscalls on non-matching files,
    /// follows symlinks safely (`DT_LNK`/`DT_UNKNOWN` `stat` fallback with visited-inode cycle protection),
    /// and skips macOS package bundles / `.git` / `node_modules` subtrees.
    private static func enumerateFiles(
        in roots: [URL],
        extensions: Set<String>? = nil,
        names: Set<String>? = nil,
        maxDepth: Int = 16
    ) -> [URL] {
        struct InodeID: Hashable {
            let dev: dev_t
            let ino: ino_t
        }

        var out: [URL] = []
        var seenPaths: Set<String> = []
        let skipDirSuffixes = [".app", ".framework", ".bundle", ".plugin", ".xcodeproj", ".xcworkspace", ".playground"]
        let skipDirExact: Set<String> = [".git", "node_modules", "__pycache__"]

        func matchesFile(_ fileName: String) -> Bool {
            if let names {
                return names.contains(fileName)
            }
            if let extensions {
                guard let dot = fileName.lastIndex(of: "."), dot < fileName.index(before: fileName.endIndex) else {
                    return false
                }
                let ext = fileName[fileName.index(after: dot)...].lowercased()
                return extensions.contains(ext)
            }
            return true
        }

        func walkDirectory(_ dirPath: String, depth: Int, visitedDirs: inout Set<InodeID>) {
            guard depth <= maxDepth, let dp = Darwin.opendir(dirPath) else { return }
            defer { Darwin.closedir(dp) }

            while let entryPtr = Darwin.readdir(dp) {
                let dType = entryPtr.pointee.d_type
                let namLen = Int(entryPtr.pointee.d_namlen)
                guard namLen > 0 else { continue }

                let name: String = withUnsafePointer(to: entryPtr.pointee.d_name) { tuplePtr in
                    tuplePtr.withMemoryRebound(to: UInt8.self, capacity: namLen) { utf8Ptr in
                        if namLen == 1 && utf8Ptr[0] == 0x2E { return "" } // "."
                        if namLen == 2 && utf8Ptr[0] == 0x2E && utf8Ptr[1] == 0x2E { return "" } // ".."
                        return String(decoding: UnsafeBufferPointer(start: utf8Ptr, count: namLen), as: UTF8.self)
                    }
                }
                if name.isEmpty { continue }

                if dType == UInt8(DT_REG) {
                    guard matchesFile(name) else { continue }
                    let full = dirPath + "/" + name
                    if seenPaths.insert(full).inserted {
                        out.append(URL(fileURLWithPath: full, isDirectory: false))
                    }
                } else if dType == UInt8(DT_DIR) {
                    guard depth < maxDepth else { continue }
                    if skipDirExact.contains(name) { continue }
                    let lower = name.lowercased()
                    if skipDirSuffixes.contains(where: { lower.hasSuffix($0) }) { continue }
                    walkDirectory(dirPath + "/" + name, depth: depth + 1, visitedDirs: &visitedDirs)
                } else if dType == UInt8(DT_LNK) || dType == UInt8(DT_UNKNOWN) {
                    let full = dirPath + "/" + name
                    var st = stat()
                    guard stat(full, &st) == 0 else { continue }
                    let mode = st.st_mode & S_IFMT
                    if mode == S_IFREG {
                        guard matchesFile(name) else { continue }
                        if seenPaths.insert(full).inserted {
                            out.append(URL(fileURLWithPath: full, isDirectory: false))
                        }
                    } else if mode == S_IFDIR && depth < maxDepth {
                        if skipDirExact.contains(name) { continue }
                        let lower = name.lowercased()
                        if skipDirSuffixes.contains(where: { lower.hasSuffix($0) }) { continue }
                        let inode = InodeID(dev: st.st_dev, ino: st.st_ino)
                        if visitedDirs.insert(inode).inserted {
                            walkDirectory(full, depth: depth + 1, visitedDirs: &visitedDirs)
                        }
                    }
                }
            }
        }

        for root in roots {
            let stdPath = root.standardizedFileURL.path
            var st = stat()
            guard stat(stdPath, &st) == 0 else { continue }
            let mode = st.st_mode & S_IFMT
            if mode == S_IFREG {
                let fileName = (stdPath as NSString).lastPathComponent
                if matchesFile(fileName), seenPaths.insert(stdPath).inserted {
                    out.append(URL(fileURLWithPath: stdPath, isDirectory: false))
                }
            } else if mode == S_IFDIR {
                var visited: Set<InodeID> = [InodeID(dev: st.st_dev, ino: st.st_ino)]
                let cleanRoot = stdPath.count > 1 && stdPath.hasSuffix("/") ? String(stdPath.dropLast()) : stdPath
                walkDirectory(cleanRoot, depth: 1, visitedDirs: &visited)
            }
        }
        return out
    }

    private static func forEachLine(in data: Data, _ body: (Data) -> Void) {
        data.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = raw.count
            var start = 0
            while start < count {
                let remaining = count - start
                let startPtr = base.advanced(by: start)
                let end: Int
                if let found = memchr(startPtr, 0x0A, remaining) {
                    end = base.distance(to: found.assumingMemoryBound(to: UInt8.self))
                } else {
                    end = count
                }
                var trimmedEnd = end
                if trimmedEnd > start && base[trimmedEnd - 1] == 0x0D { trimmedEnd -= 1 }
                if trimmedEnd > start {
                    body(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: startPtr), count: trimmedEnd - start, deallocator: .none))
                }
                start = end + 1
            }
        }
    }

    private static func containsASCII(_ data: Data, _ needle: String) -> Bool {
        let needleCount = needle.utf8.count
        guard needleCount > 0, data.count >= needleCount else { return false }
        return data.withUnsafeBytes { hayRaw in
            guard let hayBase = hayRaw.baseAddress else { return false }
            return needle.withCString { cStr in
                memmem(hayBase, hayRaw.count, cStr, needleCount) != nil
            }
        }
    }

    private static func containsASCIIPrefix(_ data: Data, _ needle: String, maxBytes: Int) -> Bool {
        let needleCount = needle.utf8.count
        let hayLen = min(data.count, maxBytes)
        guard needleCount > 0, hayLen >= needleCount else { return false }
        return data.withUnsafeBytes { hayRaw in
            guard let hayBase = hayRaw.baseAddress else { return false }
            return needle.withCString { cStr in
                memmem(hayBase, hayLen, cStr, needleCount) != nil
            }
        }
    }

    private enum SQLiteQueryStatus {
        case ok
        case missingTable
        case error
    }

    /// Opens a SQLite database safely read-only even when it is a closed WAL-mode file without a sibling `-shm`.
    /// On macOS, `SQLITE_OPEN_READONLY` alone fails with `SQLITE_CANTOPEN (14)` on closed WAL files unless `immutable=1` is passed.
    private static func openSQLiteReadOnly(_ url: URL) -> OpaquePointer? {
        let path = url.path
        var walStat = stat()
        let hasLiveWAL = (stat(path + "-wal", &walStat) == 0 && walStat.st_size > 0)

        func openImmutable() -> OpaquePointer? {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "?#")
            guard let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            let uri = "file:\(encoded)?mode=ro&immutable=1"
            var handle: OpaquePointer?
            guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
                  let db = handle else {
                sqlite3_close(handle)
                return nil
            }
            sqlite3_busy_timeout(db, 200)
            return db
        }

        if !hasLiveWAL {
            return openImmutable()
        }

        var handle: OpaquePointer?
        if sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
           let db = handle {
            sqlite3_busy_timeout(db, 200)
            // Verify the handle can actually prepare a query (catches SQLITE_CANTOPEN on WAL without -shm)
            var probeStmt: OpaquePointer?
            let probeRC = sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master LIMIT 1", -1, &probeStmt, nil)
            sqlite3_finalize(probeStmt)
            if probeRC == SQLITE_OK {
                return db
            }
            sqlite3_close(db)
        } else {
            sqlite3_close(handle)
        }
        return openImmutable()
    }

    @discardableResult
    private static func sqliteEach(_ db: OpaquePointer, _ sql: String, _ row: (OpaquePointer) -> Void) -> SQLiteQueryStatus {
        var stmt: OpaquePointer?
        let prepRC = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepRC == SQLITE_OK, let s = stmt else {
            if let errPtr = sqlite3_errmsg(db) {
                let msg = String(cString: errPtr).lowercased()
                if msg.contains("no such table") || msg.contains("no such column") {
                    return .missingTable
                }
            }
            return .error
        }
        defer { sqlite3_finalize(s) }
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_ROW {
                row(s)
            } else if rc == SQLITE_DONE {
                return .ok
            } else {
                return .error
            }
        }
    }

    private static func sqliteText(_ stmt: OpaquePointer, _ col: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: c)
    }

    private static func sqliteBlob(_ stmt: OpaquePointer, _ col: Int32) -> Data? {
        let len = Int(sqlite3_column_bytes(stmt, col))
        guard len > 0, let ptr = sqlite3_column_blob(stmt, col) else { return nil }
        return Data(bytes: ptr, count: len)
    }

    private static func sqliteDoubleOrText(_ stmt: OpaquePointer, _ col: Int32) -> Any? {
        switch sqlite3_column_type(stmt, col) {
        case SQLITE_INTEGER: return Double(sqlite3_column_int64(stmt, col))
        case SQLITE_FLOAT: return sqlite3_column_double(stmt, col)
        case SQLITE_TEXT: return sqliteText(stmt, col)
        default: return nil
        }
    }

    private static func sqliteColumns(_ db: OpaquePointer, _ table: String) -> Set<String> {
        var cols: Set<String> = []
        sqliteEach(db, "PRAGMA table_info(\(table))") { stmt in
            if let name = sqliteText(stmt, 1) { cols.insert(name) }
        }
        return cols
    }

    private static func buildSafeSelect(table: String, wanted: [String], present: Set<String>) -> String {
        let exprs = wanted.map { present.contains($0) ? $0 : "NULL" }
        return "SELECT \(exprs.joined(separator: ", ")) FROM \(table)"
    }

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let s = raw as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func intVal(_ raw: Any?) -> Int {
        if let i = raw as? Int { return max(0, i) }
        if let d = raw as? Double, d.isFinite { return max(0, Int(d.rounded())) }
        if let n = raw as? NSNumber { return max(0, n.intValue) }
        if let s = raw as? String, let d = Double(s), d.isFinite { return max(0, Int(d.rounded())) }
        return 0
    }

    private static func doubleVal(_ raw: Any?) -> Double? {
        if let d = raw as? Double, d.isFinite { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }

    private static func firstInt(_ dict: [String: Any], _ keys: [String]) -> Int {
        for k in keys {
            if let v = dict[k] {
                let n = intVal(v)
                if n > 0 || v is Int || v is Double || v is NSNumber { return n }
            }
        }
        return 0
    }

    private static func firstOptionalInt(_ dict: [String: Any], _ keys: [String]) -> Int? {
        for k in keys {
            if let v = dict[k], !(v is NSNull) { return intVal(v) }
        }
        return nil
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        if let s = raw as? String {
            return parseISO8601(s)
        }
        return parseEpochOrISO(raw)
    }

    private static func parseEpochOrISO(_ raw: Any?) -> Date? {
        if let d = doubleVal(raw), d > 946_684_800 {
            let secs = d > 10_000_000_000 ? d / 1000.0 : d
            guard secs > 946_684_800, secs < 4_102_444_800 else { return nil }
            return Date(timeIntervalSince1970: secs)
        }
        if let s = raw as? String {
            return parseISO8601(s)
        }
        return nil
    }

    private static let isoWithFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let isoPlain = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    /// Ultra-fast RFC3339 / ISO-8601 timestamp parser (~40x faster than Foundation formatters across 30K+ JSONL lines).
    private static func parseISO8601(_ str: String) -> Date? {
        if let fast = parseFastRFC3339(str) { return fast }
        let t = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if let d = try? isoWithFractional.parse(t) { return d }
        if let d = try? isoPlain.parse(t) { return d }
        if let num = Double(t) { return parseEpochOrISO(num) }
        return nil
    }

    private static func parseFastRFC3339(_ str: String) -> Date? {
        let b = Array(str.utf8)
        let n = b.count
        guard n >= 20, b[4] == 45, b[7] == 45, (b[10] == 84 || b[10] == 32), b[13] == 58, b[16] == 58 else {
            return nil
        }
        func d2(_ i: Int) -> Int? {
            let a = Int(b[i]) - 48, c = Int(b[i + 1]) - 48
            guard a >= 0, a <= 9, c >= 0, c <= 9 else { return nil }
            return a * 10 + c
        }
        guard let yHi = d2(0), let yLo = d2(2), let mon = d2(5), let day = d2(8),
              let hr = d2(11), let min = d2(14), let sec = d2(17) else { return nil }
        let year = yHi * 100 + yLo
        guard year >= 2000, year <= 2099, (1...12).contains(mon), (1...31).contains(day),
              (0...23).contains(hr), (0...59).contains(min), (0...60).contains(sec) else { return nil }

        var idx = 19
        var frac = 0.0
        if idx < n && b[idx] == 46 {
            idx += 1
            var scale = 0.1
            while idx < n {
                let d = Int(b[idx]) - 48
                guard d >= 0 && d <= 9 else { break }
                frac += Double(d) * scale
                scale *= 0.1
                idx += 1
            }
        }

        var tzOffsetSeconds = 0
        guard idx < n else { return nil }
        if b[idx] == 90 || b[idx] == 122 { // 'Z' / 'z'
            tzOffsetSeconds = 0
        } else if (b[idx] == 43 || b[idx] == 45) && idx + 4 < n {
            let sign = b[idx] == 43 ? 1 : -1
            let offH: Int?
            let offM: Int?
            if b[idx + 3] == 58 {
                guard idx + 5 < n else { return nil }
                offH = d2(idx + 1)
                offM = d2(idx + 4)
            } else {
                offH = d2(idx + 1)
                offM = d2(idx + 3)
            }
            guard let oh = offH, let om = offM else { return nil }
            tzOffsetSeconds = sign * (oh * 3600 + om * 60)
        } else {
            return nil
        }

        // Howard Hinnant civil-from-days formula (exact UTC days since 1970-01-01)
        let y = mon <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (mon + (mon > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let daysSinceEpoch = era * 146097 + doe - 719468
        let totalSecs = Double(daysSinceEpoch * 86_400 + hr * 3600 + min * 60 + sec - tzOffsetSeconds) + frac
        return Date(timeIntervalSince1970: totalSecs)
    }
}
