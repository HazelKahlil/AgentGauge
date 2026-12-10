import AppKit
import Foundation

enum GeminiSnapshotSource: Sendable, Equatable {
    case consumerWeb
    case developerCLI
}

final class GeminiSnapshotCache: @unchecked Sendable {
    static let shared = GeminiSnapshotCache()
    private let lock = NSLock()
    private var cached: QuotaSnapshot?
    private var cachedSource: GeminiSnapshotSource?
    private var cachedAt: Date = .distantPast

    func invalidate() {
        lock.lock()
        cached = nil
        cachedSource = nil
        cachedAt = .distantPast
        lock.unlock()
    }

    func get(maxAge: TimeInterval, isWorking: Bool, allowDeveloperCLI: Bool, requiredSource: GeminiSnapshotSource? = nil) -> QuotaSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let c = cached, Date().timeIntervalSince(cachedAt) <= maxAge else {
            return nil
        }
        // Strict product isolation on cache hit: once Gemini.app is installed, NEVER serve a previously cached Gemini CLI snapshot!
        if cachedSource == .developerCLI && !allowDeveloperCLI {
            cached = nil
            cachedSource = nil
            cachedAt = .distantPast
            return nil
        }
        if let requiredSource, cachedSource != requiredSource { return nil }
        return QuotaSnapshot(
            agentID: .gemini,
            remainingPercent: c.remainingPercent,
            accountEmail: c.accountEmail,
            planTier: c.planTier,
            primaryLabel: c.primaryLabel,
            resetsAt: c.resetsAt,
            resetText: c.resetText,
            windows: c.windows,
            subtitle: c.subtitle,
            isWorking: isWorking,
            sourceDescription: c.sourceDescription,
            updatedAt: c.updatedAt
        )
    }

    func set(_ snap: QuotaSnapshot, source: GeminiSnapshotSource) {
        lock.lock()
        cached = snap
        cachedSource = source
        cachedAt = Date()
        lock.unlock()
    }
}

/// Reads standalone Google Gemini (`Gemini.app` / `gemini.google.com/usage`) quota with strict product isolation:
/// - NEVER borrows from `Antigravity` (`Antigravity.app` has a completely separate developer quota pool & reset schedule!).
/// - Reads consumer quotas from the native usage panel or the official Gemini website.
/// - Only falls back to `Gemini CLI` (`cloudcode-pa.googleapis.com`) when `Gemini.app` is not installed on this Mac.
public struct GeminiProvider: LocalQuotaSource {
    public let agentID: AgentID = .gemini
    let fetchNativeAppQuota: @Sendable () async -> GeminiNativeQuotaRead?

    public init() { self.init(fetchNativeAppQuota: GeminiNativeQuotaReader.fetch) }

    init(fetchNativeAppQuota: @escaping @Sendable () async -> GeminiNativeQuotaRead?) {
        self.fetchNativeAppQuota = fetchNativeAppQuota
    }

    public static func invalidateCache() {
        GeminiSnapshotCache.shared.invalidate()
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        guard !AgentID.gemini.isInstalledOnMac else { return nil }
        let isRunning = await CopilotProvider.isAppRunning(.gemini)
        if let recent = GeminiSnapshotCache.shared.get(maxAge: 300, isWorking: isRunning, allowDeveloperCLI: true,
                                                      requiredSource: .developerCLI) { return recent }
        if let cli = await fetchFromGeminiCLIOAuth(isWorking: isRunning) {
            GeminiSnapshotCache.shared.set(cli, source: .developerCLI)
            return cli
        }
        return nil
    }

    public func fetchSnapshot() async -> QuotaSnapshot {
        let preferredWeb = UserDefaults.standard.stringArray(forKey: "AgentGauge.preferredWeb") ?? []
        if !preferredWeb.contains(agentID.rawValue), let panel = await fetchNativeAppQuota()?.snapshot { return panel }
        let verified = UserDefaults.standard.stringArray(forKey: "AgentGauge.webAuthVerified") ?? []
        if !verified.contains(agentID.rawValue), let local = await fetchLocalQuota() { return local }
        return await WebSessionQuota.fetch(agentID)
    }

    func fetchConsumerQuota(isWorking: Bool, readPage: QuotaPageReader = WebUsageFetcher.readQuotaPage) async -> QuotaSnapshot {
        func unavailable(_ message: String, needsLogin: Bool = false) -> QuotaSnapshot {
            QuotaSnapshot(agentID: .gemini, remainingPercent: nil, isWorking: isWorking,
                          sourceDescription: "Gemini 用量限额", requiresWebLogin: needsLogin, errorMessage: message)
        }
        guard let url = agentID.webLoginURL else { return unavailable("缺少 Gemini 用量页地址") }

        let script = """
        (async function() {
          const href = location.href || '';
          if (/accounts\\.google\\.com\\/(?:v3\\/)?signin|ServiceLogin/i.test(href)) {
            const isPassiveHandshake = /[?&]passive=(?:true|1209600)\\b/i.test(href) || /CheckCookie|RotateCookies/i.test(href);
            const hasInteractivePrompt = !!document.querySelector('input[type="email"], input[type="password"], [data-identifier]');
            if (isPassiveHandshake && !hasInteractivePrompt && document.readyState !== 'complete') {
              return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
            }
            if (!isPassiveHandshake || hasInteractivePrompt) {
              return JSON.stringify({ loggedIn: false, isLoginRedirect: true, href });
            }
            return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
          }

          if (location.origin !== 'https://gemini.google.com') {
            return JSON.stringify({ loggedIn: false, isLoginRedirect: false });
          }
          const readText = () => (document.body ? document.body.innerText : '');
          let text = readText();

          // Only click sidebar Settings -> Usage limits if Gemini redirected away from `/usage` (e.g. `/app`);
          // when already on `/usage` or `/u/0/usage`, let Angular finish hydrating without prematurely toggling menus.
          const isUsagePath = /\\/usage(?:\\/|$)/i.test(location.pathname || '');
          if (!isUsagePath && !/(?:当前用量|当前使用量|当前使用情况|目前用量|每周限额|每周上限|每週限額|Current\\s*usage|Weekly\\s*limit)/i.test(text)) {
            const clickByText = (re) => {
              const els = document.querySelectorAll('button, a, [role="menuitem"], [role="tab"], mat-list-item');
              for (const el of els) {
                const t = (el.innerText || el.getAttribute('aria-label') || '').trim();
                if (re.test(t)) { el.click(); return true; }
              }
              return false;
            };
            if (!clickByText(/(?:用量限额|用量上限|使用限额|Usage\\s*limits)/i)) {
              if (clickByText(/(?:设置和帮助|设置|設定|Settings)/i)) {
                await new Promise(r => setTimeout(r, 450));
                clickByText(/(?:用量限额|用量上限|使用限额|Usage\\s*limits)/i);
              }
            }
            await new Promise(r => setTimeout(r, 650));
            text = readText();
          }

          const windows = [];

          // 1. Match "当前用量 / 当前使用量 / Current usage ... 已使用 X% / X% used ... 重置时间：..."
          const curBlock = text.match(/(?:当前用量|当前使用量|当前使用情况|目前用量|目前使用量|Current\\s*usage)[\\s\\S]{0,180}?(?:(?:已使用|已用)\\s*(\\d+(?:\\.\\d+)?)\\s*%|(\\d+(?:\\.\\d+)?)\\s*%\\s*(?:used|已使用|已用))(?:[\\s\\S]{0,100}?(?:重置时间|將於|将于|Resets?\\s*(?:at|in|on)?)[：:\\s]*([^\\n]+))?/i);
          if (curBlock) {
            const used = parseFloat(curBlock[1] ?? curBlock[2]);
            if (!isNaN(used)) {
              windows.push({
                key: 'current',
                label: '当前用量窗口',
                remaining: Math.max(0, Math.min(100, 100 - used)),
                resetText: curBlock[3] ? curBlock[3].trim() : null
              });
            }
          }

          // 2. Match "每周限额 / 每周上限 / Weekly limit ... 已使用 Y% / Y% used ... 重置时间：..."
          const wkBlock = text.match(/(?:每周限额|每周上限|每週限額|每週上限|周限额|Weekly\\s*limit)[\\s\\S]{0,180}?(?:(?:已使用|已用)\\s*(\\d+(?:\\.\\d+)?)\\s*%|(\\d+(?:\\.\\d+)?)\\s*%\\s*(?:used|已使用|已用))(?:[\\s\\S]{0,100}?(?:重置时间|將於|将于|Resets?\\s*(?:at|in|on)?)[：:\\s]*([^\\n]+))?/i);
          if (wkBlock) {
            const used = parseFloat(wkBlock[1] ?? wkBlock[2]);
            if (!isNaN(used)) {
              // Note: in Gemini UI, reset line can appear right BEFORE "已使用 0%" inside the Weekly row!
              let rText = wkBlock[3] ? wkBlock[3].trim() : null;
              if (!rText) {
                const preReset = wkBlock[0].match(/(?:重置时间|將於|将于|Resets?\\s*(?:at|in|on)?)[：:\\s]*([^\\n]+?)(?:\\s*(?:已使用|已用|\\d+%))/i);
                if (preReset) rText = preReset[1].trim();
              }
              windows.push({
                key: 'weekly',
                label: '每周限额',
                remaining: Math.max(0, Math.min(100, 100 - used)),
                resetText: rText
              });
            }
          }

          let email = null;
          const em = text.match(/[\\w.+-]+@[\\w-]+\\.[\\w.-]+/);
          if (em) {
            email = em[0];
          } else {
            const ariaNodes = document.querySelectorAll('[aria-label*="@"]');
            for (const node of ariaNodes) {
              const label = node.getAttribute('aria-label') || '';
              const m = label.match(/[\\w.+-]+@[\\w-]+\\.[\\w.-]+/);
              if (m) { email = m[0]; break; }
            }
          }

          let planTier = null;
          if (/\\bGoogle\\s*AI\\s*Ultra\\b|\\bUltra\\b/i.test(text)) {
            if (/\\b20x\\b/i.test(text)) planTier = 'Google AI Ultra (20x)';
            else if (/\\b5x\\b/i.test(text)) planTier = 'Google AI Ultra (5x)';
            else planTier = 'Google AI Ultra';
          } else if (/\\bGoogle\\s*AI\\s*Pro\\b|\\bAdvanced\\b|\\bPro\\b/i.test(text)) {
            planTier = 'Google AI Pro';
          }

          const hasSignInGate = windows.length === 0 && !!document.querySelector('a[href*="accounts.google.com/ServiceLogin"], a[href*="accounts.google.com/v3/signin"]');

          return JSON.stringify({
            loggedIn: windows.length > 0,
            isLoginRedirect: hasSignInGate,
            windows,
            email,
            planTier,
            href
          });
        })()
        """

        let outcome = await readPage(url, script, agentID.cookieDomainSuffixes)
        let data: Data
        switch outcome {
        case .missingCookies: return unavailable("请点击「登录同步」在默认浏览器登录", needsLogin: true)
        case .transientFailure: return unavailable("Gemini 用量页未响应，请重试")
        case .payload(let payload): data = payload
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if json?["isLoginRedirect"] as? Bool == true {
            return unavailable("Gemini 登录已过期，请点击「登录同步」", needsLogin: true)
        }
        guard let json,
              (json["loggedIn"] as? Bool) == true,
              let rawWins = json["windows"] as? [[String: Any]],
              !rawWins.isEmpty else {
            return unavailable("Gemini 页面尚未显示可读取的用量限额")
        }

        struct ParsedGemWin {
            let key: String
            let label: String
            let remaining: Double
            let resetText: String?
        }

        let parsed: [ParsedGemWin] = rawWins.compactMap { item in
            guard let label = item["label"] as? String,
                  let rem = (item["remaining"] as? NSNumber)?.doubleValue else { return nil }
            let key = (item["key"] as? String) ?? label
            let rText = (item["resetText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            return ParsedGemWin(key: key, label: label, remaining: rem, resetText: rText)
        }
        guard !parsed.isEmpty else { return unavailable("无法识别 Gemini 用量窗口") }

        let limiting = parsed.min(by: { $0.remaining < $1.remaining }) ?? parsed[0]
        let ordered = [limiting] + parsed.filter { $0.key != limiting.key }
        let windows = ordered.enumerated().map { idx, w in
            QuotaWindow(
                label: w.label,
                remainingPercent: w.remaining,
                resetText: w.resetText,
                isPrimary: idx == 0
            )
        }

        let resolvedEmail = (json["email"] as? String)?.nilIfEmpty
        let resolvedPlan = (json["planTier"] as? String)?.nilIfEmpty

        let snapshot = QuotaSnapshot(
            agentID: .gemini,
            remainingPercent: limiting.remaining,
            accountEmail: resolvedEmail,
            planTier: resolvedPlan,
            primaryLabel: limiting.label,
            resetText: limiting.resetText,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: "Gemini 用量限额"
        )
        return snapshot
    }

    private func fetchFromGeminiCLIOAuth(isWorking: Bool) async -> QuotaSnapshot? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let credsPath = "\(home)/.gemini/oauth_creds.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: credsPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["access_token"] as? String, !token.isEmpty else {
            return nil
        }

        if let expiryMs = (json["expiry_date"] as? NSNumber)?.doubleValue {
            if Date().timeIntervalSince1970 * 1000.0 >= expiryMs - 30_000 {
                return nil
            }
        }

        var email: String? = nil
        if let idTok = json["id_token"] as? String,
           let claims = idTok.decodeJWTPayload() {
            email = (claims["email"] as? String)?.nilIfEmpty
        }

        guard let url = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota") else {
            return nil
        }
        var req = URLRequest(url: url, timeoutInterval: 5.0)
        req.httpMethod = "POST"
        req.httpBody = Data("{}".utf8)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            let (respData, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: respData) as? [String: Any],
                  let buckets = root["buckets"] as? [[String: Any]], !buckets.isEmpty else {
                return nil
            }

            struct ParsedCLIBucket {
                let label: String
                let remaining: Double
                let resetsAt: Date?
            }

            var parsed: [ParsedCLIBucket] = []
            var seenLabels = Set<String>()
            for (idx, b) in buckets.enumerated() {
                guard let frac = (b["remainingFraction"] as? NSNumber)?.doubleValue else { continue }
                let rawModel = (b["modelId"] as? String) ?? "Gemini \(idx + 1)"
                let cleanLabel = Self.cleanGeminiModelLabel(rawModel)
                guard !seenLabels.contains(cleanLabel) else { continue }
                seenLabels.insert(cleanLabel)
                let resetDate = QuotaSnapshot.parseValidResetDate(from: b["resetTime"])
                parsed.append(ParsedCLIBucket(
                    label: cleanLabel,
                    remaining: max(0, min(100, frac * 100.0)),
                    resetsAt: resetDate
                ))
                if parsed.count >= 6 { break }
            }
            guard !parsed.isEmpty else { return nil }

            let limiting = parsed.min(by: { $0.remaining < $1.remaining }) ?? parsed[0]
            let ordered = [limiting] + parsed.filter { $0.label != limiting.label }
            let windows: [QuotaWindow] = ordered.enumerated().map { idx, item in
                QuotaWindow(
                    label: item.label,
                    remainingPercent: item.remaining,
                    resetsAt: item.resetsAt,
                    isPrimary: idx == 0
                )
            }

            return QuotaSnapshot(
                agentID: .gemini,
                remainingPercent: limiting.remaining,
                accountEmail: email,
                primaryLabel: limiting.label,
                resetsAt: limiting.resetsAt,
                windows: windows,
                isWorking: isWorking,
                sourceDescription: "Gemini CLI 本地凭证"
            )
        } catch {
            return nil
        }
    }

    private static func cleanGeminiModelLabel(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("flash-lite") { return "Gemini Flash Lite" }
        if lower.contains("flash")      { return "Gemini Flash" }
        if lower.contains("pro")        { return "Gemini Pro" }
        return raw
    }
}
