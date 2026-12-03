import Foundation

/// Devin provider (`.devin`):
/// 1) Pasted `<BearerToken> <org>` OR Chromium `localStorage` (`https://app.devin.ai`) -> live `GET https://app.devin.ai/api/<org>/billing/quota/usage`
/// 2) Local desktop app `state.vscdb` (`Devin` / `Windsurf`) cached plan row (only when no live credential exists — never crossing scopes after an endpoint failure)
/// 3) Falls back to WebSessionQuota if neither is available.
public struct DevinProvider: LocalQuotaSource {
    public let agentID: AgentID = .devin

    public init() {}

    public struct Credential: Sendable, Equatable {
        public let token: String
        public let orgPath: String // normalized `org/<slug>` or `organizations/<id>`
        public let accountID: String?

        public init?(pasted raw: String?) {
            var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return nil }
            if let colon = text.firstIndex(of: ":"),
               text[..<colon].lowercased() == "authorization" {
                text = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if text.lowercased().hasPrefix("bearer ") {
                text = String(text.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2,
                  let org = Self.normalizeOrg(parts[1]) else { return nil }
            self.token = parts[0]
            self.orgPath = org
            self.accountID = nil
        }

        public init?(storage: [String: String]) {
            var foundToken: String?
            var foundUser: String?
            if let auth1Raw = storage["auth1_session"],
               let obj = Self.parseJSONObject(auth1Raw),
               let tok = obj["token"] as? String, tok.count > 20 {
                foundToken = tok
                foundUser = obj["userId"] as? String
            } else if let flat = storage["devin_auth1_token"].map(Self.unquote), flat.count > 20 {
                foundToken = flat
            } else {
                for val in storage.values {
                    if let obj = Self.parseJSONObject(val),
                       let tok = (obj["token"] as? String) ?? (obj["access_token"] as? String),
                       tok.count > 20 {
                        foundToken = tok
                        foundUser = obj["userId"] as? String
                        break
                    }
                }
            }
            var foundOrg: String?
            for key in ["devin_primary_org_id", "selected_org_id", "current_org", "org_id"] {
                if let raw = storage[key].map(Self.unquote), let norm = Self.normalizeOrg(raw) {
                    foundOrg = norm
                    break
                }
            }
            guard let tok = foundToken, let org = foundOrg else { return nil }
            self.token = tok
            self.orgPath = org
            self.accountID = foundUser
        }

        public static func normalizeOrg(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let url = URL(string: trimmed), url.host != nil {
                let comps = url.pathComponents.filter { $0 != "/" }
                if comps.count >= 2, (comps[0] == "org" || comps[0] == "organizations") {
                    return "\(comps[0])/\(comps[1])"
                }
            }
            let clean = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if clean.hasPrefix("org/") || clean.hasPrefix("organizations/") {
                return clean
            }
            if clean.hasPrefix("org-") || clean.hasPrefix("org_") {
                return "organizations/\(clean)"
            }
            return "org/\(clean)"
        }

        private static func parseJSONObject(_ s: String) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
        }

        private static func unquote(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("\"") && t.hasSuffix("\"") && t.count >= 2 {
                t = String(t.dropFirst().dropLast())
            }
            return t
        }
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(.devin)
        let pasted = ProviderCredentialStore.shared.apiKey(for: .devin)

        var cred = Credential(pasted: pasted)
        if cred == nil {
            cred = await Task.detached(priority: .utility) {
                let entries = ChromiumLocalStorageReader.readEntries(forOrigin: "https://app.devin.ai")
                return Credential(storage: entries)
            }.value
        }

        if let cred {
            return await Self.fetchLiveEndpoint(credential: cred, isWorking: isWorking)
        }

        // No live browser/pasted credential -> check local desktop `state.vscdb` cached plan row
        if let cachedSnap = await Task.detached(priority: .utility, operation: {
            Self.readAppCacheSnapshot(isWorking: isWorking)
        }).value {
            return cachedSnap
        }

        return nil
    }

    private static func fetchLiveEndpoint(credential: Credential, isWorking: Bool) async -> QuotaSnapshot {
        guard let url = URL(string: "https://app.devin.ai/api/\(credential.orgPath)/billing/quota/usage") else {
            return ProviderHTTPClient.unavailable(.devin, message: "Devin 组织路径无效", source: "Devin API", isWorking: isWorking)
        }
        let req = ProviderHTTPClient.makeRequest(url: url, bearer: credential.token)
        switch await ProviderHTTPClient.send(req, requestSecrets: [credential.token]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.devin, message: "无法连接 Devin API：\(err.localizedDescription)", source: "Devin API", isWorking: isWorking)
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.devin, isAPIKey: true, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode),
                  let root = resp.jsonObject,
                  let snap = Self.parsePlanJSON(root, source: "Devin Live API", isWorking: isWorking) else {
                return ProviderHTTPClient.unavailable(.devin, message: "Devin API 返回无法解析（HTTP \(resp.statusCode)）", source: "Devin API", isWorking: isWorking)
            }
            return snap
        }
    }

    private static func readAppCacheSnapshot(isWorking: Bool) -> QuotaSnapshot? {
        let fm = FileManager.default
        let appSupport = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let candidates = ["Devin", "Windsurf"].map {
            appSupport.appendingPathComponent($0, isDirectory: true)
                .appendingPathComponent("User/globalStorage/state.vscdb")
        }.filter { fm.fileExists(atPath: $0.path) }

        for dbURL in candidates {
            let sql = "SELECT key, value FROM ItemTable WHERE key LIKE 'windsurf.reactSettings.cachedPlanInfoData%' OR key LIKE 'windsurf.settings.cachedPlanInfo%' LIMIT 5;"
            guard let rows = CursorProvider.querySQLiteKeyValues(dbPath: dbURL.path, sql: sql, immutable: false)
                ?? CursorProvider.querySQLiteKeyValues(dbPath: dbURL.path, sql: sql, immutable: true) else { continue }
            for (_, val) in rows {
                guard let obj = (try? JSONSerialization.jsonObject(with: Data(val.utf8))) as? [String: Any],
                      let snap = parsePlanJSON(obj, source: "Devin 本地缓存", isWorking: isWorking) else { continue }
                return snap
            }
        }
        return nil
    }

    public static func parsePlanJSON(_ root: [String: Any], source: String, isWorking: Bool = false) -> QuotaSnapshot? {
        let planName = ProviderHTTPClient.firstString(root, keys: ["planName", "plan_name", "tier"]) ?? "Devin"
        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []

        let hideDaily = ProviderHTTPClient.boolValue(root["hideDailyQuota"]) ?? false
        let hideWeekly = ProviderHTTPClient.boolValue(root["hideWeeklyQuota"]) ?? false

        if !hideDaily, let dailyRem = ProviderHTTPClient.firstDouble(root, keys: ["dailyRemainingPercent", "daily_remaining_percent"]) {
            let reset = QuotaSnapshot.parseValidResetDate(from: root["dailyResetAtUnix"] ?? root["daily_reset_at"] ?? root["dailyResetAt"])
            windows.append(QuotaWindow(
                label: "每日额度",
                remainingPercent: dailyRem,
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                windowSeconds: 86_400,
                reportsLength: true,
                isExhausted: dailyRem <= 0.05
            ))
        }

        if !hideWeekly, let weeklyRem = ProviderHTTPClient.firstDouble(root, keys: ["weeklyRemainingPercent", "weekly_remaining_percent"]) {
            let reset = QuotaSnapshot.parseValidResetDate(from: root["weeklyResetAtUnix"] ?? root["weekly_reset_at"] ?? root["weeklyResetAt"])
            windows.append(QuotaWindow(
                label: "每周额度",
                remainingPercent: weeklyRem,
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                windowSeconds: 7 * 86_400,
                reportsLength: true,
                isExhausted: weeklyRem <= 0.05
            ))
        }

        if windows.isEmpty,
           let remMsg = ProviderHTTPClient.firstDouble(root, keys: ["remainingMessages", "remaining_messages"]),
           let totMsg = ProviderHTTPClient.firstDouble(root, keys: ["totalMessages", "total_messages"]),
           remMsg >= 0, totMsg > 0 {
            let pct = ProviderHTTPClient.remainingPercent(remaining: remMsg, limit: totMsg)
            windows.append(QuotaWindow(
                label: "消息额度",
                remainingPercent: pct,
                isPrimary: true,
                isExhausted: remMsg <= 0
            ))
            subtitleParts.append("剩 \(Int(remMsg.rounded()))/\(Int(totMsg.rounded())) 条")
        }

        if let overageMicros = ProviderHTTPClient.firstDouble(root, keys: ["overageBalanceMicros", "overage_balance_micros"]),
           overageMicros > 0 {
            let usd = overageMicros / 1_000_000.0
            subtitleParts.append(String(format: "超额余额 $%.2f", usd))
        }

        guard !windows.isEmpty else { return nil }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .devin,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: source
        )
    }
}

/// Windsurf `windsurf.com` Connect-over-Protobuf client reading Chromium `localStorage` (`devin_*` keys)
/// as a fallback inside `WindsurfProvider` when the local Windsurf desktop Language Server is not running.
public enum WindsurfBrowserStorageClient {
    private static let endpoint = URL(string: "https://windsurf.com/_backend/exa.seat_management_pb.SeatManagementService/GetPlanStatus")!
    private static let requiredKeys: Set<String> = [
        "devin_session_token", "devin_auth1_token", "devin_account_id", "devin_primary_org_id"
    ]

    public static func fetchIfAvailable(isWorking: Bool) async -> QuotaSnapshot? {
        let entries = await Task.detached(priority: .utility) {
            ChromiumLocalStorageReader.readEntries(forOrigin: "https://windsurf.com", matchingKeys: requiredKeys)
        }.value

        func clean(_ key: String) -> String? {
            guard var s = entries[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            if s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 {
                s = String(s.dropFirst().dropLast())
            }
            return s.isEmpty ? nil : s
        }

        guard let token = clean("devin_session_token"),
              let auth1 = clean("devin_auth1_token"),
              let accountID = clean("devin_account_id"),
              let orgID = clean("devin_primary_org_id") else {
            return nil
        }

        var body = Data()
        appendProtoKey(1, wire: 2, to: &body)
        appendVarint(UInt64(token.utf8.count), to: &body)
        body.append(Data(token.utf8))
        appendProtoKey(2, wire: 0, to: &body)
        appendVarint(1, to: &body)

        let req = ProviderHTTPClient.makeRequest(
            url: endpoint,
            method: "POST",
            extraHeaders: [
                "Content-Type": "application/proto",
                "Connect-Protocol-Version": "1",
                "Origin": "https://windsurf.com",
                "Referer": "https://windsurf.com/profile",
                "x-auth-token": token,
                "x-devin-session-token": token,
                "x-devin-auth1-token": auth1,
                "x-devin-account-id": accountID,
                "x-devin-primary-org-id": orgID
            ],
            rawBody: body
        )

        guard case .success(let resp) = await ProviderHTTPClient.send(req, requestSecrets: [token, auth1]),
              (200..<300).contains(resp.statusCode) else {
            return nil
        }
        return parsePlanStatusProtobuf(resp.data, isWorking: isWorking)
    }

    public static func parsePlanStatusProtobuf(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot? {
        guard let planStatusBytes = findBytesField(1, in: data) else { return nil }

        var planName: String?
        var dailyRem: UInt64?
        var weeklyRem: UInt64?
        var dailyReset: UInt64?
        var weeklyReset: UInt64?

        for field in decodeProtoFields(planStatusBytes) {
            switch (field.number, field.value) {
            case (1, .bytes(let infoBytes)):
                if let nameBytes = findBytesField(2, in: infoBytes) {
                    planName = String(data: nameBytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case (14, .varint(let v)): dailyRem = v
            case (15, .varint(let v)): weeklyRem = v
            case (17, .varint(let v)): dailyReset = v
            case (18, .varint(let v)): weeklyReset = v
            default: break
            }
        }

        var windows: [QuotaWindow] = []
        if let d = dailyRem, d <= 100 {
            let r = dailyReset.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
            windows.append(QuotaWindow(label: "每日额度", remainingPercent: Double(d), resetsAt: r, isPrimary: true, windowSeconds: 86_400, reportsLength: true, isExhausted: d == 0))
        }
        if let w = weeklyRem, w <= 100 {
            let r = weeklyReset.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
            windows.append(QuotaWindow(label: "每周额度", remainingPercent: Double(w), resetsAt: r, isPrimary: windows.isEmpty, windowSeconds: 7 * 86_400, reportsLength: true, isExhausted: w == 0))
        }
        guard !windows.isEmpty else { return nil }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .windsurf,
            remainingPercent: primary.remainingPercent,
            planTier: planName.flatMap { $0.isEmpty ? nil : "Windsurf \($0)" } ?? "Windsurf",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: "Windsurf 浏览器会话 API"
        )
    }

    private enum ProtoVal { case varint(UInt64), bytes(Data), skipped }

    private static func decodeProtoFields(_ data: Data) -> [(number: Int, value: ProtoVal)] {
        let bytes = Array(data)
        var idx = 0
        var out: [(Int, ProtoVal)] = []
        func readVarint() -> UInt64? {
            var res: UInt64 = 0, shift: UInt64 = 0
            while idx < bytes.count && shift < 64 {
                let b = bytes[idx]; idx += 1
                res |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 { return res }
                shift += 7
            }
            return nil
        }
        while idx < bytes.count {
            guard let key = readVarint(), key >> 3 > 0 else { break }
            let num = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let v = readVarint() else { return out }
                out.append((num, .varint(v)))
            case 1:
                guard idx + 8 <= bytes.count else { return out }
                idx += 8; out.append((num, .skipped))
            case 2:
                guard let len = readVarint(), idx + Int(len) <= bytes.count else { return out }
                let sub = Data(bytes[idx..<(idx + Int(len))])
                idx += Int(len)
                out.append((num, .bytes(sub)))
            case 5:
                guard idx + 4 <= bytes.count else { return out }
                idx += 4; out.append((num, .skipped))
            default:
                return out
            }
        }
        return out
    }

    private static func findBytesField(_ number: Int, in data: Data) -> Data? {
        for f in decodeProtoFields(data) where f.number == number {
            if case .bytes(let b) = f.value { return b }
        }
        return nil
    }

    private static func appendProtoKey(_ number: Int, wire: UInt64, to data: inout Data) {
        appendVarint((UInt64(number) << 3) | wire, to: &data)
    }

    private static func appendVarint(_ value: UInt64, to data: inout Data) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        data.append(UInt8(v))
    }
}
