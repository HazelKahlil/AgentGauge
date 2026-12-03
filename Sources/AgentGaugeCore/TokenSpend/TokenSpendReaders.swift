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
    public static func scanAll(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [ClientScanResult] {
        let tasks: [@Sendable () -> ClientScanResult] = [
            { scanClaudeCode(home: home, environment: environment) },
            { scanCodex(home: home, environment: environment) },
            { scanAntigravity(client: .antigravityIDE, home: home, environment: environment) },
            { scanAntigravity(client: .antigravityCLI, home: home, environment: environment) },
            { scanGeminiCLI(home: home, environment: environment) },
            { scanOpenCode(home: home, environment: environment) },
            { scanKimiCode(home: home, environment: environment) },
            { scanHermes(home: home, environment: environment) },
            { scanPiAgent(home: home, environment: environment) },
            { scanClineFamily(home: home) },
            { scanQwenCode(home: home) },
            { scanFactoryDroid(home: home) },
            { scanAmp(home: home) },
            { scanOpenClaw(home: home) },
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
        return collector.items.compactMap { $0 }
    }

    // MARK: - 1. Claude Code (`~/.claude/projects`, `~/.config/claude/projects`)

    public static func scanClaudeCode(
        home: URL,
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        var roots: [URL] = []
        if let custom = environment["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            roots.append(URL(fileURLWithPath: custom).appendingPathComponent("projects", isDirectory: true))
        } else {
            roots.append(home.appendingPathComponent(".claude/projects", isDirectory: true))
            roots.append(home.appendingPathComponent(".config/claude/projects", isDirectory: true))
        }

        let files = enumerateFiles(in: roots, extensions: ["jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .claudeCode) }

        struct ParsedFile {
            let path: String
            let firstTimestamp: Date
            let replies: [(id: String?, event: TokenSpendEvent)]
            let rawLinesWithUsage: Int
            let intraFileDuplicates: Int
        }

        var parsedFiles: [ParsedFile] = []
        var totalRaw = 0
        var intraDups = 0

        for file in files {
            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                let res = parseClaudeCodeJSONL(data)
                totalRaw += res.rawLinesWithUsage
                intraDups += res.intraFileDuplicates
                if !res.replies.isEmpty {
                    let earliest = res.replies.map(\.event.timestamp).min() ?? .distantFuture
                    parsedFiles.append(ParsedFile(
                        path: file.path,
                        firstTimestamp: earliest,
                        replies: res.replies,
                        rawLinesWithUsage: res.rawLinesWithUsage,
                        intraFileDuplicates: res.intraFileDuplicates
                    ))
                }
            }
        }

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
            filesScanned: files.count,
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

    // MARK: - 2. Codex CLI & Desktop (`~/.codex/sessions` + `~/.codex/archived_sessions`, `.jsonl` & `.zst`)

    public static func scanCodex(
        home: URL,
        environment: [String: String] = [:]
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
        guard !allFiles.isEmpty else { return ClientScanResult(client: .codex) }

        // Deduplicate same rollout name across `sessions/` and `archived_sessions/`:
        // prefer plain `.jsonl` (or larger file) when both copies exist.
        var bestByRollout: [String: (url: URL, isZst: Bool, size: Int64)] = [:]
        var duplicateRolloutFiles = 0
        for file in allFiles {
            let name = canonicalCodexRolloutName(file)
            let isZst = file.pathExtension.lowercased() == "zst"
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            if let existing = bestByRollout[name] {
                duplicateRolloutFiles += 1
                // Prefer uncompressed plain copy if larger or equal; else larger copy
                if (!isZst && existing.isZst) || (isZst == existing.isZst && size > existing.size) {
                    bestByRollout[name] = (file, isZst, size)
                }
            } else {
                bestByRollout[name] = (file, isZst, size)
            }
        }

        let zstdBinary = allFiles.contains(where: { $0.pathExtension.lowercased() == "zst" })
            ? ProviderHTTPClient.findExecutable(names: ["zstd"], extraPaths: ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd"])
            : nil

        let sortedRollouts = bestByRollout.sorted(by: { $0.key < $1.key })
        final class CodexCollector: @unchecked Sendable {
            private let lock = NSLock()
            var parsedRollouts: [ParsedCodexRollout] = []
            var compressedDecoded = 0
            var compressedSkipped = 0
            var totalRaw = 0
            var zeroDeltaDups = 0
            var forkReplays = 0
            func record(decoded: Bool, skipped: Bool, parsed: ParsedCodexRollout?) {
                lock.lock()
                if decoded { compressedDecoded += 1 }
                if skipped { compressedSkipped += 1 }
                if let parsed {
                    totalRaw += parsed.rawTokenCountLines
                    zeroDeltaDups += parsed.zeroDeltaDuplicates
                    forkReplays += parsed.forkReplaysDropped
                    parsedRollouts.append(parsed)
                }
                lock.unlock()
            }
        }
        let collector = CodexCollector()

        DispatchQueue.concurrentPerform(iterations: sortedRollouts.count) { idx in
            let (_, info) = sortedRollouts[idx]
            autoreleasepool {
                let rawData: Data?
                var didDecodeZst = false
                var didSkipZst = false
                if info.isZst {
                    if let zstdBinary, let decoded = decompressZstd(file: info.url, zstdPath: zstdBinary) {
                        didDecodeZst = true
                        rawData = decoded
                    } else {
                        didSkipZst = true
                        rawData = nil
                    }
                } else {
                    rawData = try? Data(contentsOf: info.url, options: .mappedIfSafe)
                }

                let parsed = rawData.map { parseCodexJSONL($0, rolloutName: info.url.lastPathComponent) }
                collector.record(decoded: didDecodeZst, skipped: didSkipZst, parsed: parsed)
            }
        }

        var parsedRollouts = collector.parsedRollouts
        let compressedDecoded = collector.compressedDecoded
        let compressedSkipped = collector.compressedSkipped
        let totalRaw = collector.totalRaw
        let zeroDeltaDups = collector.zeroDeltaDups
        let forkReplays = collector.forkReplays

        // CRITICAL: Process ALL non-fork rollouts BEFORE any forked rollouts so parent
        // running-total signatures are registered first and never re-counted in child forks!
        parsedRollouts.sort { lhs, rhs in
            if lhs.isFork != rhs.isFork { return !lhs.isFork }
            if lhs.earliestDate != rhs.earliestDate { return lhs.earliestDate < rhs.earliestDate }
            return lhs.rolloutName < rhs.rolloutName
        }

        var parentRunningTotals: Set<String> = []
        var events: [TokenSpendEvent] = []
        var forkCrossFileDups = 0

        for r in parsedRollouts {
            if !r.isFork {
                parentRunningTotals.formUnion(r.runningTotalSignatures)
                events.append(contentsOf: r.events)
            } else {
                for (ev, sig) in zip(r.events, r.runningTotalSignatures) {
                    if parentRunningTotals.contains(sig) {
                        forkCrossFileDups += 1
                        continue
                    }
                    parentRunningTotals.insert(sig)
                    events.append(ev)
                }
            }
        }

        let note: String? = compressedSkipped > 0
            ? "\(compressedSkipped) 个 .zst 归档未解压（未检测到 zstd 命令）"
            : nil

        return ClientScanResult(
            client: .codex,
            events: events,
            filesScanned: bestByRollout.count,
            rawEvents: totalRaw,
            duplicatesDropped: duplicateRolloutFiles + zeroDeltaDups + forkCrossFileDups,
            forkReplaysDropped: forkReplays,
            compressedDecoded: compressedDecoded,
            compressedSkipped: compressedSkipped,
            note: note
        )
    }

    public struct ParsedCodexRollout: Sendable {
        public let rolloutName: String
        public let isFork: Bool
        public let earliestDate: Date
        public let events: [TokenSpendEvent]
        public let runningTotalSignatures: [String]
        public let rawTokenCountLines: Int
        public let zeroDeltaDuplicates: Int
        public let forkReplaysDropped: Int
    }

    /// Parses one Codex CLI / Desktop rollout JSONL:
    /// - Differences monotonic `total_token_usage` snapshots (avoids duplicate `last_token_usage` inflation).
    /// - Subtracts `cached_input_tokens` from Codex's inclusive `input_tokens`.
    /// - Detects sub-agent forks (`forked_from_id`), skips `rollout-*` history replay turns,
    ///   and anchors a fork's first turn against `current - last_token_usage`.
    public static func parseCodexJSONL(_ data: Data, rolloutName: String = "rollout.jsonl") -> ParsedCodexRollout {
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

        let sessionMetaNeedle = "\"session_meta\""
        let turnContextNeedle = "\"turn_context\""
        let taskStartedNeedle = "\"task_started\""
        let tokenCountNeedle = "\"token_count\""

        forEachLine(in: data) { line in
            let hasMeta = !headed && containsASCII(line, sessionMetaNeedle)
            let hasTurnCtx = containsASCII(line, turnContextNeedle)
            let hasTaskStart = isFork && containsASCII(line, taskStartedNeedle)
            let hasTokenCount = containsASCII(line, tokenCountNeedle)
            guard hasMeta || hasTurnCtx || hasTaskStart || hasTokenCount else { return }

            guard let root = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
            let rootType = root["type"] as? String
            let payload = root["payload"] as? [String: Any] ?? [:]

            if !headed && rootType == "session_meta" {
                headed = true
                if let parent = nonEmptyString(payload["forked_from_id"]), !parent.isEmpty {
                    isFork = true
                }
                if let m = nonEmptyString(payload["model"]) { model = m }
                return
            }

            if hasTurnCtx {
                if let m = nonEmptyString(payload["model"]) {
                    model = m
                } else if let ctx = payload["turn_context"] as? [String: Any], let m = nonEmptyString(ctx["model"]) {
                    model = m
                }
                if !hasTokenCount && !hasTaskStart { return }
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
                  let at = parseDate(root["timestamp"]),
                  let activeModel = model else {
                return
            }

            rawLines += 1
            let currIn = intVal(totals["input_tokens"])
            let currCached = intVal(totals["cached_input_tokens"])
            let currCW = intVal(totals["cache_write_input_tokens"])
            let currOut = intVal(totals["output_tokens"])
            let currTotal = intVal(totals["total_tokens"])
            let last = info["last_token_usage"] as? [String: Any]

            // Anchor a forked rollout's very first reading to subtract inherited parent history
            if prevInput == nil && isFork {
                let inheritedIn = max(0, currIn - intVal(last?["input_tokens"]))
                let inheritedCached = max(0, currCached - intVal(last?["cached_input_tokens"]))
                let inheritedCW = max(0, currCW - intVal(last?["cache_write_input_tokens"]))
                let inheritedOut = max(0, currOut - intVal(last?["output_tokens"]))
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
                // Counter reset inside a long/compacted session: fall back to `last_token_usage`
                dIn = last != nil ? intVal(last?["input_tokens"]) : currIn
                dCached = last != nil ? intVal(last?["cached_input_tokens"]) : currCached
                dCW = last != nil ? intVal(last?["cache_write_input_tokens"]) : currCW
                dOut = last != nil ? intVal(last?["output_tokens"]) : currOut
            } else {
                dIn = max(0, currIn - (prevInput ?? 0))
                dCached = max(0, currCached - (prevCached ?? 0))
                dCW = max(0, currCW - (prevCacheWrite ?? 0))
                dOut = max(0, currOut - (prevOutput ?? 0))
            }

            prevInput = currIn
            prevCached = currCached
            prevCacheWrite = currCW
            prevOutput = currOut

            if replaying {
                forkReplays += 1
                return
            }

            // Codex embeds `cached_input_tokens` INSIDE `input_tokens`.
            let freshIn = max(0, dIn - dCached)
            let lastIn = intVal(last?["input_tokens"])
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

        return ParsedCodexRollout(
            rolloutName: rolloutName,
            isFork: isFork,
            earliestDate: earliest,
            events: events,
            runningTotalSignatures: sigs,
            rawTokenCountLines: rawLines,
            zeroDeltaDuplicates: zeroDeltaDups,
            forkReplaysDropped: forkReplays
        )
    }

    private static func canonicalCodexRolloutName(_ url: URL) -> String {
        var name = url.lastPathComponent
        if name.hasSuffix(".zst") { name = String(name.dropLast(4)) }
        if name.hasSuffix(".jsonl") { name = String(name.dropLast(6)) }
        return name
    }

    /// Streams `zstd -dc` via blocking `FileHandle.readDataToEndOfFile()` so even 50MB+ archived
    /// rollouts finish in milliseconds without pipe-backpressure deadlocks or arbitrary byte caps.
    private static func decompressZstd(file: URL, zstdPath: String) -> Data? {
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
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, !data.isEmpty else { return nil }
        return data
    }

    // MARK: - 3. Antigravity IDE & CLI (`~/.gemini/antigravity/conversations/*.db` vs `antigravity-cli/conversations/*.db`)

    public static func scanAntigravity(
        client: TokenSpendClient,
        home: URL,
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        let geminiRoot: URL
        if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            geminiRoot = URL(fileURLWithPath: custom)
        } else {
            geminiRoot = home.appendingPathComponent(".gemini", isDirectory: true)
        }

        let subdirs: [String] = (client == .antigravityIDE) ? ["antigravity", "antigravity-ide"] : ["antigravity-cli"]
        let convDirs = subdirs.map { geminiRoot.appendingPathComponent("\($0)/conversations", isDirectory: true) }
        let dbFiles = enumerateFiles(in: convDirs, extensions: ["db"])
        guard !dbFiles.isEmpty else { return ClientScanResult(client: client) }

        var events: [TokenSpendEvent] = []
        var rawCount = 0
        var dupCount = 0

        for db in dbFiles {
            autoreleasepool {
                let r = parseAntigravityConversationDB(db, client: client)
                events.append(contentsOf: r.events)
                rawCount += r.rawEvents
                dupCount += r.duplicatesDropped
            }
        }

        return ClientScanResult(
            client: client,
            events: events,
            filesScanned: dbFiles.count,
            rawEvents: rawCount,
            duplicatesDropped: dupCount,
            note: events.isEmpty ? nil : "保守口径（略 #1）"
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

    public static func parseAntigravityConversationDB(
        _ dbURL: URL,
        client: TokenSpendClient
    ) -> (events: [TokenSpendEvent], rawEvents: Int, duplicatesDropped: Int) {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return ([], 0, 0)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

        // 1. Anchor timestamp from `trajectory_metadata_blob`
        var anchorDate: Date?
        sqliteEach(db, "SELECT data FROM trajectory_metadata_blob LIMIT 1") { stmt in
            if let blob = sqliteBlob(stmt, 0),
               let msg = decodeProto(blob),
               let tsMsg = msg.nested(2) {
                anchorDate = decodeProtoTimestamp(tsMsg)
            }
        }

        // 2. Step timestamps from `steps WHERE step_type = 15`
        var stepTimeByResponse: [String: Date] = [:]
        var stepTimeByIndex: [Int: Date] = [:]
        sqliteEach(db, "SELECT metadata FROM steps WHERE step_type = 15") { stmt in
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

        // 3. Generations from `gen_metadata`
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
        sqliteEach(db, "SELECT idx, data FROM gen_metadata ORDER BY idx") { stmt in
            let idx = Int(sqlite3_column_int64(stmt, 0))
            guard let blob = sqliteBlob(stmt, 1),
                  let msg = decodeProto(blob),
                  let chat = msg.nested(1),
                  let usage = chat.nested(4) else { return }

            let fresh = Int(clamping: usage.varint(2) ?? 0)
            let cr = Int(clamping: usage.varint(5) ?? 0)
            let out = Int(clamping: usage.varint(9) ?? 0)
            let reason = Int(clamping: usage.varint(10) ?? 0)
            guard fresh + cr + out + reason > 0 else { return }

            gens.append(GenRow(
                idx: idx,
                model: chat.string(19),
                label: chat.string(21),
                explicitTime: chat.nested(9)?.nested(4).flatMap(decodeProtoTimestamp),
                fresh: fresh,
                cacheRead: cr,
                output: out,
                reasoning: reason,
                responseID: usage.string(11)
            ))
        }

        var modelsByLabel: [String: Set<String>] = [:]
        var concreteModels: Set<String> = []
        for g in gens {
            if let m = g.model, !antigravityRoutingLabels.contains(m) {
                concreteModels.insert(m)
                if let l = g.label { modelsByLabel[l, default: []].insert(m) }
            }
        }
        let soleModel = concreteModels.count == 1 ? concreteModels.first : nil

        var seenResp: Set<String> = []
        var events: [TokenSpendEvent] = []
        var dups = 0
        let session = dbURL.deletingPathExtension().lastPathComponent

        for g in gens {
            if let rid = g.responseID, !seenResp.insert(rid).inserted {
                dups += 1
                continue
            }
            guard let ts = g.explicitTime ?? g.responseID.flatMap({ stepTimeByResponse[$0] }) ?? stepTimeByIndex[g.idx] ?? anchorDate else {
                continue
            }

            let resolvedModel: String = {
                if let m = g.model, !antigravityRoutingLabels.contains(m) { return m }
                if let l = g.label, let set = modelsByLabel[l], set.count == 1, let only = set.first { return only }
                if let l = g.label, let mapped = antigravityLabelMap[l] { return mapped }
                if let soleModel { return soleModel }
                return g.model ?? "unknown"
            }()

            let tally = TokenBreakdown(
                input: g.fresh,
                cacheRead: g.cacheRead,
                output: g.output + g.reasoning
            )
            events.append(TokenSpendEvent(
                timestamp: ts,
                client: client,
                modelID: resolvedModel,
                tokens: tally,
                dedupKey: g.responseID.map { "agy:\(session):\($0)" } ?? "agy:\(session):\(g.idx)",
                isPartial: true
            ))
        }
        return (events, gens.count, dups)
    }

    // MARK: - 4. Gemini CLI (`~/.gemini/tmp`)

    public static func scanGeminiCLI(
        home: URL,
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        let geminiRoot: URL
        if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            geminiRoot = URL(fileURLWithPath: custom)
        } else {
            geminiRoot = home.appendingPathComponent(".gemini", isDirectory: true)
        }
        let tmpRoot = geminiRoot.appendingPathComponent("tmp", isDirectory: true)
        let files = enumerateFiles(in: [tmpRoot], extensions: ["json", "jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .geminiCLI) }

        var events: [TokenSpendEvent] = []
        var seen: Set<String> = []
        var rawCount = 0
        var dups = 0
        var scanned = 0

        for file in files {
            let ext = file.pathExtension.lowercased()
            let comps = file.pathComponents
            let isChat = comps.contains("chats") && comps.contains("tmp")
            let isLegacySession = file.lastPathComponent.hasPrefix("session-") && ext == "json"
            guard ext == "jsonl" || isChat || isLegacySession else { continue }
            scanned += 1

            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                let parsed = (ext == "jsonl")
                    ? parseGeminiHeadlessJSONL(data, stem: file.deletingPathExtension().lastPathComponent)
                    : parseGeminiSessionJSON(data, stem: file.deletingPathExtension().lastPathComponent)
                rawCount += parsed.count
                for ev in parsed {
                    if let key = ev.dedupKey, !seen.insert(key).inserted {
                        dups += 1
                        continue
                    }
                    events.append(ev)
                }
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
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        let dbURL = home.appendingPathComponent(".local/share/opencode/opencode.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else {
            return ClientScanResult(client: .openCode)
        }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return ClientScanResult(client: .openCode)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 200)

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
            guard bd.total > 0 else { return }
            raw += 1
            events.append(TokenSpendEvent(timestamp: at, client: .openCode, modelID: model, tokens: bd))
        }

        // OpenCode 2 first, then OpenCode 1 `message` (deduped by `id`)
        sqliteEach(db, "SELECT id, data, type FROM session_message WHERE type = 'assistant'") { processRow($0, true) }
        sqliteEach(db, "SELECT id, data, NULL FROM message") { processRow($0, false) }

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
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        let roots = [
            home.appendingPathComponent(".kimi-code/sessions", isDirectory: true),
            home.appendingPathComponent(".kimi/sessions", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, names: ["wire.jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .kimiCode) }

        struct ParsedKimiReq {
            let at: Date
            let model: String
            let tokens: TokenBreakdown
            let isLegacy: Bool
            var migrationSig: String {
                "\(Int(at.timeIntervalSince1970))|\(tokens.input)|\(tokens.cacheWrite)|\(tokens.cacheRead)|\(tokens.output)"
            }
        }

        var allReqs: [ParsedKimiReq] = []
        var rawCount = 0

        for file in files {
            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                forEachLine(in: data) { line in
                    guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }

                    // Kimi Code writes every turn 3x (`usage.record`, `step.end`, `meta.usage`).
                    // ONLY count `usage.record` to guarantee zero 3x inflation!
                    if (obj["type"] as? String) == "usage.record",
                       let usage = obj["usage"] as? [String: Any],
                       let ts = parseEpochOrISO(obj["time"]) {
                        let bd = TokenBreakdown(
                            input: intVal(usage["inputOther"]),
                            cacheWrite: intVal(usage["inputCacheCreation"]),
                            cacheRead: intVal(usage["inputCacheRead"]),
                            output: intVal(usage["output"])
                        )
                        guard bd.total > 0 else { return }
                        rawCount += 1
                        let model = nonEmptyString(obj["model"]) ?? "kimi (unnamed)"
                        allReqs.append(ParsedKimiReq(at: ts, model: model, tokens: bd, isLegacy: false))
                        return
                    }

                    // Legacy Kimi CLI (`message.payload.token_usage`, no model name -> honestly unpriced)
                    if let msg = obj["message"] as? [String: Any],
                       let payload = msg["payload"] as? [String: Any],
                       let usage = payload["token_usage"] as? [String: Any],
                       let ts = parseEpochOrISO(obj["timestamp"]) {
                        let bd = TokenBreakdown(
                            input: intVal(usage["input_other"]),
                            cacheWrite: intVal(usage["input_cache_creation"]),
                            cacheRead: intVal(usage["input_cache_read"]),
                            output: intVal(usage["output"])
                        )
                        guard bd.total > 0 else { return }
                        rawCount += 1
                        allReqs.append(ParsedKimiReq(at: ts, model: "kimi (unnamed)", tokens: bd, isLegacy: true))
                    }
                }
            }
        }

        let modernSigs = Set(allReqs.lazy.filter { !$0.isLegacy }.map(\.migrationSig))
        var events: [TokenSpendEvent] = []
        var dups = 0
        for req in allReqs {
            if req.isLegacy && modernSigs.contains(req.migrationSig) {
                dups += 1
                continue
            }
            events.append(TokenSpendEvent(
                timestamp: req.at, client: .kimiCode, modelID: req.model, tokens: req.tokens
            ))
        }

        return ClientScanResult(
            client: .kimiCode,
            events: events,
            filesScanned: files.count,
            rawEvents: rawCount,
            duplicatesDropped: dups
        )
    }

    // MARK: - 7. Hermes (`~/.hermes/state.db` + profiles)

    public static func scanHermes(
        home: URL,
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        let root: URL
        if let custom = environment["HERMES_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            root = URL(fileURLWithPath: custom)
        } else {
            root = home.appendingPathComponent(".hermes", isDirectory: true)
        }
        var dbs: [URL] = []
        let mainDB = root.appendingPathComponent("state.db")
        if FileManager.default.fileExists(atPath: mainDB.path) { dbs.append(mainDB) }
        let profilesDir = root.appendingPathComponent("profiles", isDirectory: true)
        if let dirs = try? FileManager.default.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: nil) {
            for d in dirs {
                let p = d.appendingPathComponent("state.db")
                if FileManager.default.fileExists(atPath: p.path) { dbs.append(p) }
            }
        }
        guard !dbs.isEmpty else { return ClientScanResult(client: .hermes) }

        var events: [TokenSpendEvent] = []
        var rawCount = 0

        for dbURL in dbs {
            var handle: OpaquePointer?
            guard sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = handle else {
                sqlite3_close(handle)
                continue
            }
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 200)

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
            sqliteEach(db, sSQL) { stmt in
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

            // Pass 1: per-model usage table (prevents double-counting against `sessions` row)
            var coveredSessions: Set<String> = []
            let muCols = sqliteColumns(db, "session_model_usage")
            if !muCols.isEmpty {
                let muSQL = buildSafeSelect(
                    table: "session_model_usage",
                    wanted: ["session_id", "model", "input_tokens", "output_tokens", "cache_read_tokens", "cache_write_tokens", "reasoning_tokens"],
                    present: muCols
                )
                struct GroupKey: Hashable { let sid: String; let model: String }
                var sums: [GroupKey: (inp: Int, out: Int, cr: Int, cw: Int, reas: Int)] = [:]
                sqliteEach(db, muSQL) { stmt in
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
                for (k, v) in sums {
                    guard let s = sessions[k.sid] else { continue }
                    coveredSessions.insert(k.sid)
                    // Hermes schema doesn't guarantee whether `input_tokens` excludes cache; keep ambiguous input unclassified rather than double-counting!
                    let hasCache = v.cr > 0 || v.cw > 0
                    let bd = hasCache
                        ? TokenBreakdown(output: v.out, unclassified: v.inp)
                        : TokenBreakdown(input: v.inp, output: v.out)
                    guard bd.total > 0 else { continue }
                    rawCount += 1
                    events.append(TokenSpendEvent(
                        timestamp: s.startedAt, client: .hermes, modelID: k.model, tokens: bd,
                        isPartial: hasCache || v.reas > 0
                    ))
                }
            }

            // Pass 2: uncovered sessions only
            for (sid, s) in sessions where !coveredSessions.contains(sid) {
                guard let model = s.model, !model.isEmpty else { continue }
                let hasCache = s.cacheRead > 0 || s.cacheWrite > 0
                let bd = hasCache
                    ? TokenBreakdown(output: s.output, unclassified: s.input)
                    : TokenBreakdown(input: s.input, output: s.output)
                guard bd.total > 0 else { continue }
                rawCount += 1
                events.append(TokenSpendEvent(
                    timestamp: s.startedAt, client: .hermes, modelID: model, tokens: bd,
                    isPartial: hasCache || s.reasoning > 0
                ))
            }
        }

        return ClientScanResult(
            client: .hermes,
            events: events,
            filesScanned: dbs.count,
            rawEvents: rawCount,
            note: events.contains(where: \.isPartial) ? "防缓存复算口径" : nil
        )
    }

    // MARK: - 8. Pi Agent (`~/.pi/agent/sessions`)

    public static func scanPiAgent(
        home: URL,
        environment: [String: String] = [:]
    ) -> ClientScanResult {
        let root = home.appendingPathComponent(".pi/agent/sessions", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .piAgent) }

        var events: [TokenSpendEvent] = []
        var seen: Set<String> = []
        var raw = 0
        var dups = 0

        for file in files.sorted(by: { $0.path < $1.path }) {
            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                forEachLine(in: data) { line in
                    guard let row = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                          (row["type"] as? String) == "message",
                          let msg = row["message"] as? [String: Any],
                          (msg["role"] as? String) == "assistant",
                          let usage = msg["usage"] as? [String: Any],
                          let model = nonEmptyString(msg["model"]),
                          let ts = parseDate(msg["timestamp"]) ?? parseDate(row["timestamp"]) else { return }

                    // Pi folds reasoning INSIDE output -> never add reasoning twice!
                    let bd = TokenBreakdown(
                        input: intVal(usage["input"]),
                        cacheWrite: intVal(usage["cacheWrite"]),
                        cacheRead: intVal(usage["cacheRead"]),
                        output: intVal(usage["output"])
                    )
                    guard bd.total > 0 else { return }
                    raw += 1
                    let dedup = nonEmptyString(msg["responseId"]) ?? nonEmptyString(row["id"])
                    if let d = dedup, !seen.insert("pi:\(d)").inserted {
                        dups += 1
                        return
                    }
                    events.append(TokenSpendEvent(timestamp: ts, client: .piAgent, modelID: model, tokens: bd))
                }
            }
        }
        return ClientScanResult(client: .piAgent, events: events, filesScanned: files.count, rawEvents: raw, duplicatesDropped: dups)
    }

    // MARK: - 9–14. Cline/Roo/Kilo, Qwen Code, Factory Droid, Amp, OpenClaw

    public static func scanClineFamily(home: URL) -> ClientScanResult {
        let gs = home.appendingPathComponent("Library/Application Support/Code/User/globalStorage", isDirectory: true)
        let roots = [
            gs.appendingPathComponent("saoudrizwan.claude-dev/tasks", isDirectory: true),
            gs.appendingPathComponent("rooveterinaryinc.roo-cline/tasks", isDirectory: true),
            gs.appendingPathComponent("kilocode.kilo-code/tasks", isDirectory: true),
        ]
        let files = enumerateFiles(in: roots, names: ["ui_messages.json"])
        guard !files.isEmpty else { return ClientScanResult(client: .clineFamily) }

        var events: [TokenSpendEvent] = []
        var raw = 0
        for file in files {
            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return }
                for item in list where (item["say"] as? String) == "api_req_started" {
                    guard let ts = parseEpochOrISO(item["ts"]),
                          let textStr = item["text"] as? String,
                          let info = (try? JSONSerialization.jsonObject(with: Data(textStr.utf8))) as? [String: Any] else { continue }
                    let bd = TokenBreakdown(
                        input: intVal(info["tokensIn"]),
                        cacheWrite: intVal(info["cacheWrites"]),
                        cacheRead: intVal(info["cacheReads"]),
                        output: intVal(info["tokensOut"])
                    )
                    guard bd.total > 0 else { continue }
                    raw += 1
                    let model = nonEmptyString(info["apiModelId"]) ?? nonEmptyString(info["model"]) ?? "cline (unnamed)"
                    events.append(TokenSpendEvent(timestamp: ts, client: .clineFamily, modelID: model, tokens: bd))
                }
            }
        }
        return ClientScanResult(client: .clineFamily, events: events, filesScanned: files.count, rawEvents: raw)
    }

    public static func scanQwenCode(home: URL) -> ClientScanResult {
        let root = home.appendingPathComponent(".qwen/projects", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .qwenCode) }
        return scanGenericAssistantUsageJSONL(files: files, client: .qwenCode)
    }

    public static func scanFactoryDroid(home: URL) -> ClientScanResult {
        let root = home.appendingPathComponent(".factory/sessions", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .factoryDroid) }
        return scanGenericAssistantUsageJSONL(files: files, client: .factoryDroid)
    }

    public static func scanOpenClaw(home: URL) -> ClientScanResult {
        let root = home.appendingPathComponent(".openclaw/agents", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["jsonl"])
        guard !files.isEmpty else { return ClientScanResult(client: .openClaw) }
        return scanGenericAssistantUsageJSONL(files: files, client: .openClaw)
    }

    public static func scanAmp(home: URL) -> ClientScanResult {
        let root = home.appendingPathComponent(".local/share/amp/threads", isDirectory: true)
        let files = enumerateFiles(in: [root], extensions: ["json"])
        guard !files.isEmpty else { return ClientScanResult(client: .amp) }
        var events: [TokenSpendEvent] = []
        var raw = 0
        for file in files {
            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                      let rootObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let ledger = (rootObj["usageLedger"] as? [String: Any])?["events"] as? [[String: Any]] else { return }
                for ev in ledger {
                    guard let ts = parseDate(ev["timestamp"]),
                          let model = nonEmptyString(ev["model"]) else { continue }
                    let tokens = (ev["tokens"] as? [String: Any]) ?? ev
                    let bd = TokenBreakdown(
                        input: firstInt(tokens, ["input", "inputTokens"]),
                        cacheWrite: firstInt(tokens, ["cacheWrite", "cacheCreationInputTokens"]),
                        cacheRead: firstInt(tokens, ["cacheRead", "cacheReadInputTokens"]),
                        output: firstInt(tokens, ["output", "outputTokens"])
                    )
                    guard bd.total > 0 else { continue }
                    raw += 1
                    events.append(TokenSpendEvent(timestamp: ts, client: .amp, modelID: model, tokens: bd))
                }
            }
        }
        return ClientScanResult(client: .amp, events: events, filesScanned: files.count, rawEvents: raw)
    }

    private static func scanGenericAssistantUsageJSONL(files: [URL], client: TokenSpendClient) -> ClientScanResult {
        var events: [TokenSpendEvent] = []
        var seen: Set<String> = []
        var raw = 0
        var dups = 0
        for file in files {
            autoreleasepool {
                guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
                forEachLine(in: data) { line in
                    guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
                    let msg = (obj["message"] as? [String: Any]) ?? obj
                    let usage = (msg["usage"] as? [String: Any]) ?? (obj["usage"] as? [String: Any])
                    guard let usage,
                          let model = nonEmptyString(msg["model"]) ?? nonEmptyString(obj["model"]),
                          let ts = parseDate(obj["timestamp"]) ?? parseDate(msg["timestamp"]) ?? parseDate(obj["created_at"]) else { return }
                    let bd = TokenBreakdown(
                        input: firstInt(usage, ["input_tokens", "input", "prompt_tokens"]),
                        cacheWrite: firstInt(usage, ["cache_creation_input_tokens", "cacheWrite", "cache_write_tokens"]),
                        cacheRead: firstInt(usage, ["cache_read_input_tokens", "cacheRead", "cached_tokens"]),
                        output: firstInt(usage, ["output_tokens", "output", "completion_tokens"])
                    )
                    guard bd.total > 0 else { return }
                    raw += 1
                    if let id = nonEmptyString(msg["id"]) ?? nonEmptyString(obj["id"]), !seen.insert("\(client.rawValue):\(id)").inserted {
                        dups += 1
                        return
                    }
                    events.append(TokenSpendEvent(timestamp: ts, client: client, modelID: model, tokens: bd))
                }
            }
        }
        return ClientScanResult(client: client, events: events, filesScanned: files.count, rawEvents: raw, duplicatesDropped: dups)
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

    private static func enumerateFiles(in roots: [URL], extensions: Set<String>? = nil, names: Set<String>? = nil) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        var seenPaths: Set<String> = []
        for root in roots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                if seenPaths.insert(root.standardizedFileURL.path).inserted { out.append(root) }
                continue
            }
            guard let en = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in en {
                if let names {
                    guard names.contains(url.lastPathComponent) else { continue }
                } else if let extensions {
                    guard extensions.contains(url.pathExtension.lowercased()) else { continue }
                }
                if seenPaths.insert(url.standardizedFileURL.path).inserted {
                    out.append(url)
                }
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

    private static func sqliteEach(_ db: OpaquePointer, _ sql: String, _ row: (OpaquePointer) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        while sqlite3_step(s) == SQLITE_ROW {
            row(s)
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
        } else if (b[idx] == 43 || b[idx] == 45) && idx + 5 < n {
            let sign = b[idx] == 43 ? 1 : -1
            let offH: Int?
            let offM: Int?
            if b[idx + 3] == 58 && idx + 5 < n {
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
