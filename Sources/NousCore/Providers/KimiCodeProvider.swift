import AppKit
import CryptoKit
import Darwin
import Foundation

// MARK: - Credential-Scoped & Reset-Aware Snapshot Cache + Short-TTL Working Cache

private final class KimiCodeSnapshotCache: @unchecked Sendable {
    static let shared = KimiCodeSnapshotCache()
    private let lock = NSLock()
    private var cached: (fingerprint: String, snap: QuotaSnapshot, cachedAt: Date)?
    private var workingCache: (value: Bool, at: Date)?
    private var profileCache: [String: (profile: KimiCodeProvider.UserProfile?, at: Date, ttl: TimeInterval)] = [:]

    func recent(forFingerprint fingerprint: String, maxAge: TimeInterval, isWorking: Bool, now: Date = Date()) -> QuotaSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cached,
              entry.fingerprint == fingerprint,
              now.timeIntervalSince(entry.cachedAt) < maxAge else {
            return nil
        }
        // Reject cached readings whose reset boundary has already passed
        if let resetsAt = entry.snap.resetsAt, resetsAt <= now {
            cached = nil
            return nil
        }
        let c = entry.snap
        return QuotaSnapshot(
            agentID: c.agentID,
            remainingPercent: c.remainingPercent,
            creditsRemaining: c.creditsRemaining,
            creditsTotal: c.creditsTotal,
            balanceDisplay: c.balanceDisplay,
            dockBalanceShort: c.dockBalanceShort,
            accountEmail: c.accountEmail,
            accountHandle: c.accountHandle,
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

    func store(_ snap: QuotaSnapshot, fingerprint: String, now: Date = Date()) {
        lock.lock()
        cached = (fingerprint, snap, now)
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        cached = nil
        workingCache = nil
        profileCache.removeAll()
        lock.unlock()
    }

    func cachedProfile(forKey key: String, now: Date = Date()) -> (hit: Bool, profile: KimiCodeProvider.UserProfile?) {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = profileCache[key] else { return (false, nil) }
        if now.timeIntervalSince(entry.at) >= entry.ttl {
            profileCache.removeValue(forKey: key)
            return (false, nil)
        }
        return (true, entry.profile)
    }

    func storeProfile(_ profile: KimiCodeProvider.UserProfile?, forKey key: String, ttl: TimeInterval, now: Date = Date()) {
        lock.lock()
        profileCache[key] = (profile, now, ttl)
        lock.unlock()
    }

    func invalidateSnapshotOnly() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    func cachedWorking(maxAge: TimeInterval = 3.5, now: Date = Date()) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        guard let w = workingCache, now.timeIntervalSince(w.at) <= maxAge else { return nil }
        return w.value
    }

    func storeWorking(_ value: Bool, now: Date = Date()) {
        lock.lock()
        workingCache = (value, now)
        lock.unlock()
    }
}

// MARK: - Redirect-Blocking Credentialed URLSession

private final class NoCrossHostRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never allow bearer tokens or OAuth refresh tokens to follow HTTP redirects
        completionHandler(nil)
    }
}

private enum KimiCredentialHTTP {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 7.5
        cfg.timeoutIntervalForResource = 9.0
        return URLSession(configuration: cfg, delegate: NoCrossHostRedirectDelegate(), delegateQueue: nil)
    }()
}

// MARK: - Single-Flight + Cross-Process `flock` OAuth Refresh Coordinator

enum KimiOAuthRefreshOutcome: Equatable, Sendable {
    case refreshed(KimiCodeProvider.OAuthToken)
    case unchanged(KimiCodeProvider.OAuthToken)
    case identityInvalidated
    case failed
}

actor KimiOAuthRefreshCoordinator {
    static let shared = KimiOAuthRefreshCoordinator()
    private var inFlight: [String: Task<KimiOAuthRefreshOutcome, Never>] = [:]

    func refresh(
        fileURL: URL,
        expectedRefreshToken: String,
        deviceID: String?,
        force: Bool
    ) async -> KimiOAuthRefreshOutcome {
        let key = "\(fileURL.standardizedFileURL.path)|\(expectedRefreshToken)"
        if let existing = inFlight[key] {
            return await existing.value
        }
        let task = Task<KimiOAuthRefreshOutcome, Never> {
            await Self.performLockedRefresh(
                fileURL: fileURL,
                expectedRefreshToken: expectedRefreshToken,
                deviceID: deviceID,
                force: force
            )
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        return result
    }

    private static func performLockedRefresh(
        fileURL: URL,
        expectedRefreshToken: String,
        deviceID: String?,
        force: Bool
    ) async -> KimiOAuthRefreshOutcome {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lockPath = dir.appendingPathComponent(".kimi-code.oauth.lock").path

        let lockFD = Darwin.open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0 else {
            return .failed
        }

        // Bounded non-blocking lock acquisition (<= 2.0s; never hangs forever on wedged external process)
        var acquired = false
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            var lockSpec = Darwin.flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
            if Darwin.fcntl(lockFD, F_SETLK, &lockSpec) == 0 {
                acquired = true
                break
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        defer {
            if acquired {
                var unlockSpec = Darwin.flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_UNLCK), l_whence: Int16(SEEK_SET))
                _ = Darwin.fcntl(lockFD, F_SETLK, &unlockSpec)
            }
            _ = Darwin.close(lockFD)
        }
        guard acquired else {
            return .failed
        }

        // Re-read inside lock: if user logged out (deleted file) or switched accounts, abort immediately!
        guard let diskData = try? Data(contentsOf: fileURL),
              let latestOnDisk = KimiCodeProvider.parseOAuthToken(from: diskData) else {
            return .identityInvalidated
        }
        if latestOnDisk.refreshToken != expectedRefreshToken {
            return .identityInvalidated
        }
        if !force && !latestOnDisk.shouldRefresh() {
            return .unchanged(latestOnDisk)
        }

        guard let refreshed = await KimiCodeProvider.requestTokenRefresh(
            current: latestOnDisk,
            deviceID: deviceID
        ) else {
            // Re-check whether logout/account-switch happened while refresh HTTP call was in flight
            guard KimiCodeProvider.isOAuthIdentityCurrent(fileURL: fileURL, expectedRefreshToken: expectedRefreshToken) else {
                return .identityInvalidated
            }
            return .failed
        }

        // Re-verify credential file still exists and hasn't switched/logged-out while HTTP refresh was in flight
        guard KimiCodeProvider.isOAuthIdentityCurrent(fileURL: fileURL, expectedRefreshToken: expectedRefreshToken) else {
            return .identityInvalidated
        }

        guard KimiCodeProvider.writeTokenAtomically0600(refreshed, to: fileURL) else {
            return .failed
        }
        return .refreshed(refreshed)
    }
}

/// First-class Kimi Code Coding Agent Provider:
/// 1. Local Kimi Code OAuth (`$KIMI_CODE_HOME` or `~/.kimi-code` / `~/.kimi` -> `credentials/kimi-code.json`) with locked refresh.
/// 2. Local Kimi Code API key (`KIMI_CODE_API_KEY` env or `sk-kimi-` / `https://api.kimi.{com,ai}/coding` config entries; strictly isolated from Moonshot Open Platform & third-party providers).
/// 3. Authenticated WebView fallback (`https://www.kimi.com/code/console` -> same-origin `BillingService/GetUsages` `FEATURE_CODING` + scoped multi-window DOM fallback).
public struct KimiCodeProvider: LocalQuotaSource {
    public let agentID: AgentID = .kimicode

    static let oauthClientID = "17e5f671-d194-4dfb-9706-5516cb48c098"
    static let pinnedOAuthTokenURL = URL(string: "https://auth.kimi.com/api/oauth/token")!
    static let defaultUsagesURL = URL(string: "https://api.kimi.com/coding/v1/usages")!
    static let overseaUsagesURL = URL(string: "https://api.kimi.ai/coding/v1/usages")!
    static let defaultMeURL = URL(string: "https://api.kimi.com/coding/v1/me")!
    static let overseaMeURL = URL(string: "https://api.kimi.ai/coding/v1/me")!

    struct UserProfile: Equatable, Sendable {
        let email: String?
        let nickname: String?
        let planTier: String?

        var accountLabel: String? {
            email ?? nickname
        }
    }

    static func meURL(forUsagesURL usagesURL: URL) -> URL? {
        if usagesURL == defaultUsagesURL { return defaultMeURL }
        if usagesURL == overseaUsagesURL { return overseaMeURL }
        return nil
    }

    public init() {}

    public static func invalidateCache() {
        KimiCodeSnapshotCache.shared.invalidate()
    }

    // MARK: - Local Credential Models (Testable)

    struct OAuthToken: Equatable, Sendable {
        let accessToken: String
        let refreshToken: String
        let expiresAt: TimeInterval
        let expiresIn: TimeInterval
        let scope: String
        let tokenType: String

        func shouldRefresh(now: Date = Date()) -> Bool {
            let threshold = max(300.0, expiresIn > 0 ? expiresIn * 0.5 : 0)
            return now.timeIntervalSince1970 >= (expiresAt - threshold)
        }

        func isHardExpired(now: Date = Date()) -> Bool {
            now.timeIntervalSince1970 >= expiresAt
        }
    }

    struct ResolvedAPIKey: Equatable, Sendable {
        let key: String
        let usagesURL: URL
    }

    enum ActiveCredential: Equatable, Sendable {
        case oauth(token: OAuthToken, fileURL: URL, homeDir: URL, deviceID: String?, fingerprint: String)
        case apiKey(resolved: ResolvedAPIKey, deviceID: String?, fingerprint: String)

        var fingerprint: String {
            switch self {
            case .oauth(_, _, _, _, let fp), .apiKey(_, _, let fp):
                return fp
            }
        }
    }

    static func isOAuthIdentityCurrent(fileURL: URL, expectedRefreshToken: String) -> Bool {
        guard let data = try? Data(contentsOf: fileURL),
              let onDisk = parseOAuthToken(from: data) else {
            return false
        }
        return onDisk.refreshToken == expectedRefreshToken
    }

    private static func isActiveFingerprintStillCurrent(_ expectedFingerprint: String) async -> Bool {
        let latest = await Task.detached(priority: .utility) {
            Self.discoverActiveCredential()
        }.value
        return latest?.fingerprint == expectedFingerprint
    }

    // MARK: - LocalQuotaSource

    func fetchLocalQuota() async -> QuotaSnapshot? {
        // Resolve active local credential first (off MainActor) so account switches & logouts take effect immediately!
        let active = await Task.detached(priority: .utility) {
            Self.discoverActiveCredential()
        }.value

        guard let active else {
            KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
            return nil
        }

        let fingerprint = active.fingerprint

        let isWorking = await Self.checkIsWorking()
        guard await Self.isActiveFingerprintStillCurrent(fingerprint) else {
            KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
            return nil
        }

        let ttl: TimeInterval = isWorking ? 45.0 : 180.0
        if let cached = KimiCodeSnapshotCache.shared.recent(forFingerprint: fingerprint, maxAge: ttl, isWorking: isWorking) {
            return cached
        }

        switch active {
        case .oauth(var token, let fileURL, let homeDir, let deviceID, _):
            var didRefresh = false
            if token.shouldRefresh() {
                let outcome = await KimiOAuthRefreshCoordinator.shared.refresh(
                    fileURL: fileURL,
                    expectedRefreshToken: token.refreshToken,
                    deviceID: deviceID,
                    force: false
                )
                switch outcome {
                case .refreshed(let refreshed):
                    token = refreshed
                    didRefresh = true
                case .unchanged(let current):
                    token = current
                case .identityInvalidated:
                    KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                    return nil
                case .failed:
                    break
                }
            }

            let initialFallbackKey = await Task.detached(priority: .utility) {
                Self.resolveLocalKimiCodeAPIKey(environment: [:], homeDirectories: [homeDir])
            }.value
            let activeFP = Self.oauthCompositeFingerprint(
                fileURL: fileURL,
                refreshToken: token.refreshToken,
                sameHomeFallback: initialFallbackKey
            )

            if !token.isHardExpired() {
                let firstResult = await Self.requestUsagesAPI(
                    url: Self.defaultUsagesURL,
                    bearerToken: token.accessToken,
                    deviceID: deviceID,
                    isWorking: isWorking,
                    sourceDescription: "Kimi Code OAuth"
                )
                switch firstResult {
                case .snapshot(let snap):
                    guard await Self.isActiveFingerprintStillCurrent(activeFP) else {
                        KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                        return nil
                    }
                    KimiCodeSnapshotCache.shared.store(snap, fingerprint: activeFP)
                    return snap
                case .unauthorized where !didRefresh:
                    let outcome = await KimiOAuthRefreshCoordinator.shared.refresh(
                        fileURL: fileURL,
                        expectedRefreshToken: token.refreshToken,
                        deviceID: deviceID,
                        force: true
                    )
                    switch outcome {
                    case .refreshed(let refreshed), .unchanged(let refreshed):
                        let refreshedFallback = await Task.detached(priority: .utility) {
                            Self.resolveLocalKimiCodeAPIKey(environment: [:], homeDirectories: [homeDir])
                        }.value
                        let refreshedFP = Self.oauthCompositeFingerprint(
                            fileURL: fileURL,
                            refreshToken: refreshed.refreshToken,
                            sameHomeFallback: refreshedFallback
                        )
                        if case .snapshot(let retried) = await Self.requestUsagesAPI(
                            url: Self.defaultUsagesURL,
                            bearerToken: refreshed.accessToken,
                            deviceID: deviceID,
                            isWorking: isWorking,
                            sourceDescription: "Kimi Code OAuth"
                        ) {
                            guard await Self.isActiveFingerprintStillCurrent(refreshedFP) else {
                                KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                                return nil
                            }
                            KimiCodeSnapshotCache.shared.store(retried, fingerprint: refreshedFP)
                            return retried
                        }
                    case .identityInvalidated:
                        KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                        return nil
                    case .failed:
                        break
                    }
                case .unauthorized, .unavailable:
                    guard await Self.isActiveFingerprintStillCurrent(activeFP) else {
                        KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                        return nil
                    }
                }
            }

            // Same-home config fallback only (never crosses into another home directory or unrelated global env var)
            if let resolved = initialFallbackKey {
                if case .snapshot(let snap) = await Self.requestUsagesAPI(
                    url: resolved.usagesURL,
                    bearerToken: resolved.key,
                    deviceID: deviceID,
                    isWorking: isWorking,
                    sourceDescription: "Kimi Code API"
                ) {
                    guard await Self.isActiveFingerprintStillCurrent(activeFP) else {
                        KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                        return nil
                    }
                    KimiCodeSnapshotCache.shared.store(snap, fingerprint: activeFP)
                    return snap
                }
            }
            KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
            return nil

        case .apiKey(let resolved, let deviceID, let keyFP):
            if case .snapshot(let snap) = await Self.requestUsagesAPI(
                url: resolved.usagesURL,
                bearerToken: resolved.key,
                deviceID: deviceID,
                isWorking: isWorking,
                sourceDescription: "Kimi Code API"
            ) {
                guard await Self.isActiveFingerprintStillCurrent(keyFP) else {
                    KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
                    return nil
                }
                KimiCodeSnapshotCache.shared.store(snap, fingerprint: keyFP)
                return snap
            }
            KimiCodeSnapshotCache.shared.invalidateSnapshotOnly()
            return nil
        }
    }

    // MARK: - Authenticated WebView Fallback (`https://www.kimi.com/code/console`)

    static let webQuotaScript = """
    (async function() {
      const href = location.href || '';
      const isLoginRedirect = /\\/(login|signin|sign-in|sso|oauth|auth|passport)(?:\\/|$|\\?)/i.test(href);
      if (isLoginRedirect) return JSON.stringify({ loggedIn: false, isLoginRedirect: true, href });

      const host = (location.hostname || '').toLowerCase();
      const validHost = host === 'www.kimi.com' || host === 'kimi.com' || host === 'www.kimi.ai' || host === 'kimi.ai';
      const pathname = location.pathname || '';
      const validCodeRoute = pathname === '/code' || pathname.startsWith('/code/');
      if (location.protocol !== 'https:' || !validHost || !validCodeRoute) {
        return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
      }

      const signInVisible = Array.from(document.querySelectorAll('a,button')).some(el =>
        /^(?:log in|sign in|登录|登入|立即登录)$/i.test((el.textContent || '').trim()) && el.getClientRects().length > 0
      );
      if (signInVisible) {
        return JSON.stringify({ loggedIn: false, isLoginRedirect: true, href });
      }

      let bearer = null;
      try {
        const cookieMatch = (document.cookie || '').match(/(?:^|;\\s*)kimi-auth=([^;]+)/);
        if (cookieMatch && cookieMatch[1]) bearer = decodeURIComponent(cookieMatch[1]);
      } catch (e) {}

      // Extract email/nickname & tier strictly from account/profile/header nodes (never from upgrade CTA banners in body!)
      let email = null;
      let nickname = null;
      let planTier = null;
      if (document.body) {
        const acctNodes = document.querySelectorAll('header, nav, [data-testid*="account"], [data-testid*="user"], [class*="account"], [class*="profile"], [class*="user"]');
        const ctaNoiseRe = /(?:upgrade|subscribe|unlock|pricing|buy|升级|订阅|购买|开通|立享)/i;
        for (const node of acctNodes) {
          const t = (node.innerText || node.textContent || '').trim();
          if (!t) continue;
          const em = t.match(/\\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}\\b/);
          if (em && !email) { email = em[0]; }
          if (!planTier && !ctaNoiseRe.test(t)) {
            const pmHeader = t.match(/\\b(Allegretto|Moderato|Vivace|Andante|Adagio|Presto|Largo|Advanced)\\b/i);
            if (pmHeader) { planTier = 'Kimi Code ' + pmHeader[1].trim(); }
          }
        }
        if (!email) {
          const nickNodes = document.querySelectorAll('[data-testid*="nickname"], [data-testid*="user-name"], [data-testid*="username"], [class*="nickname"], [class*="user-name"], [class*="username"]');
          for (const n of nickNodes) {
            const rawNick = (n.innerText || n.textContent || '').trim();
            if (rawNick && rawNick.length <= 48 && !/\\n/.test(rawNick) && !/@/.test(rawNick) &&
                !/^(?:kimi|kimi\\s*code|console|settings|log\\s*in|sign\\s*in|登录|控制台|设置)$/i.test(rawNick) &&
                !ctaNoiseRe.test(rawNick)) {
              nickname = rawNick;
              break;
            }
          }
        }
      }

      // 1. Primary Web path: official same-origin BillingService/GetUsages endpoint (must contain FEATURE_CODING!)
      try {
        const headers = {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Connect-Protocol-Version': '1'
        };
        if (bearer) headers['Authorization'] = 'Bearer ' + bearer;
        const resp = await fetch('/apiv2/kimi.gateway.billing.v1.BillingService/GetUsages', {
          method: 'POST',
          credentials: 'include',
          headers,
          body: JSON.stringify({ scope: ['FEATURE_CODING'] })
        });
        if (resp.status === 401 || resp.status === 403) {
          return JSON.stringify({ loggedIn: false, isLoginRedirect: true, href });
        }
        if (resp.ok) {
          const payload = await resp.json();
          const hasFeatureCoding = payload && Array.isArray(payload.usages) &&
            payload.usages.some(u => u && String(u.scope || '').toUpperCase() === 'FEATURE_CODING' && (u.detail || (Array.isArray(u.limits) && u.limits.length > 0)));
          if (hasFeatureCoding) {
            return JSON.stringify({
              loggedIn: true,
              apiPayload: payload,
              email,
              nickname,
              planTier,
              href
            });
          }
        }
      } catch (e) {}

      // 2. Scoped Console DOM fallback: strictly require exact `/code/console` route and parse ALL windows (including single-line!) with Bottleneck Law!
      const exactConsoleRoute = /^\\/code\\/console\\/?$/.test(pathname);
      if (!exactConsoleRoute || !document.body) {
        return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
      }

      const clone = document.body.cloneNode(true);
      const noisy = clone.querySelectorAll('script, style, noscript, pre, code, textarea, [data-message-author-role], .prose, .markdown-body');
      for (const el of noisy) el.remove();
      const scopeRoot = clone.querySelector('main, [data-testid*="usage"], [data-testid*="quota"], [class*="console"], [class*="usage"], [class*="quota"]') || clone;
      const domText = (scopeRoot.innerText || scopeRoot.textContent || '').trim();

      const pm = domText.match(/\\b(Allegretto|Moderato|Vivace|Andante|Adagio|Advanced)\\b/i);
      if (pm) planTier = 'Kimi Code ' + pm[1].trim();

      const windows = [];
      const seenLabels = new Set();
      function pushWin(label, rem) {
        if (!Number.isFinite(rem) || rem < 0 || rem > 100) return;
        const key = label + ':' + Math.round(rem * 10);
        if (seenLabels.has(key)) return;
        seenLabels.add(key);
        windows.push({ label, remaining: Math.max(0, Math.min(100, rem)) });
      }

      // Strip countdown phrases (e.g. "resets in 5 hours", "7 天后重置") before segmenting window headers
      const scanText = domText.replace(/(?:resets?\\s+(?:in|after)\\s+\\d+\\s*(?:h|hr|hours?|d|days?|min|minutes?)|\\d+\\s*(?:小时|分钟|天)\\s*(?:后|内)?重置)/gi, ' ');
      const winHeaderRe = /(?:5\\s*(?:h|hr|hour|小时)|300\\s*(?:min|分钟)|weekly|7\\s*(?:d|day|天)|本周|周限额|每周)/gi;
      const headers = [...scanText.matchAll(winHeaderRe)];
      if (headers.length > 0) {
        for (let i = 0; i < headers.length; i++) {
          const start = headers[i].index;
          const end = (i + 1 < headers.length) ? headers[i + 1].index : Math.min(scanText.length, start + 64);
          const rawSeg = scanText.slice(start, end);
          // Unwrap parenthesized bare percentages like `(100%)` so `used (100%)` stays bound to `used`
          const seg = rawSeg.replace(/\\(\\s*(\\d+(?:\\.\\d+)?\\s*%)\\s*\\)/g, ' $1 ');
          const headerToken = (headers[i][0] || '').trim();
          const isShort = /^(?:5\\s*(?:h|hr|hour|小时)|300\\s*(?:min|分钟))$/i.test(headerToken);
          const winLabel = isShort ? '5 小时限额' : '本周限额';
          const pctMatches = [...seg.matchAll(/(\\d+(?:\\.\\d+)?)\\s*%/g)];
          if (pctMatches.length === 0 || /\\bN\\/A\\b|--/i.test(seg.slice(0, pctMatches[0].index))) {
            return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
          }

          const segCandidates = [];
          if (pctMatches.length === 1) {
            const num = parseFloat(pctMatches[0][1]);
            if (!Number.isFinite(num) || num < 0 || num > 100) {
              return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
            }
            const hasRem = /(?:remaining|left|剩余|可用)/i.test(seg);
            const hasUsed = /(?:used|utilized|已使用|已用|消耗)/i.test(seg);
            if ((hasRem && hasUsed) || (!hasRem && !hasUsed)) {
              return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
            }
            segCandidates.push(hasUsed ? (100 - num) : num);
          } else {
            for (let k = 0; k < pctMatches.length; k++) {
              const pmItem = pctMatches[k];
              const num = parseFloat(pmItem[1]);
              if (!Number.isFinite(num) || num < 0 || num > 100) {
                return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
              }
              const prevEnd = (k === 0) ? 0 : (pctMatches[k - 1].index + pctMatches[k - 1][0].length);
              const nextStart = (k + 1 < pctMatches.length) ? pctMatches[k + 1].index : seg.length;
              const rawBefore = seg.slice(prevEnd, pmItem.index);
              const rawAfter = seg.slice(pmItem.index + pmItem[0].length, nextStart);
              const beforeParts = rawBefore.split(/[,，;；()（）·\\/|\\n]/);
              const localBefore = beforeParts[beforeParts.length - 1] || '';
              const localAfter = (rawAfter.split(/[,，;；()（）·\\/|\\n]/)[0]) || '';
              const localClause = localBefore + ' ' + localAfter;

              const hasRem = /(?:remaining|left|剩余|可用)/i.test(localClause);
              const hasUsed = /(?:used|utilized|已使用|已用|消耗)/i.test(localClause);
              if ((hasRem && hasUsed) || (!hasRem && !hasUsed)) {
                return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
              }
              segCandidates.push(hasUsed ? (100 - num) : num);
            }
          }

          if (segCandidates.length === 0) {
            return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
          }
          for (let c = 1; c < segCandidates.length; c++) {
            if (Math.abs(segCandidates[c] - segCandidates[0]) > 1.5) {
              return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
            }
          }
          pushWin(winLabel, Math.min(...segCandidates));
        }
      }

      if (windows.length === 0) {
        // Fallback only if ALL percentage readings on the console agree unambiguously via explicit quota keywords
        const allRem = [...domText.matchAll(/(?:remaining|left|剩余额度|可用额度)[^\\d%]{0,14}(\\d+(?:\\.\\d+)?)\\s*%/gi)].map(m => parseFloat(m[1]));
        const allUsed = [...domText.matchAll(/(?:quota\\s*used|已用额度|已使用额度)[^\\d%]{0,14}(\\d+(?:\\.\\d+)?)\\s*%/gi)].map(m => 100 - parseFloat(m[1]));
        for (const v of allRem) pushWin('Kimi Code 额度', v);
        for (const v of allUsed) pushWin('Kimi Code 额度', v);
      }

      if (windows.length === 0) {
        return JSON.stringify({ loggedIn: false, isLoginRedirect: false, href });
      }

      let minRem = windows[0].remaining;
      for (const w of windows) {
        if (w.remaining < minRem) minRem = w.remaining;
      }

      let resetText = null;
      const resetMatch = domText.match(/(?:resets?\\s+(?:in\\s+|on\\s+)?|重置时间|将于[^\\n.。]{1,20}重置)[^\\n.。]{0,24}/i);
      if (resetMatch) resetText = resetMatch[0].trim();

      return JSON.stringify({
        loggedIn: true,
        isLoginRedirect: false,
        remaining: minRem,
        windows,
        resetText,
        email,
        nickname,
        planTier,
        href
      });
    })();
    """

    func fetchWebQuota(isWorking: Bool, readPage: QuotaPageReader) async -> QuotaSnapshot {
        guard let url = agentID.webLoginURL else {
            return QuotaSnapshot(
                agentID: .kimicode,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Kimi Code"
            )
        }

        let outcome = await readPage(url, Self.webQuotaScript, agentID.cookieDomainSuffixes)
        switch outcome {
        case .missingCookies:
            return QuotaSnapshot(
                agentID: .kimicode,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Kimi Code 未连接",
                requiresWebLogin: true,
                errorMessage: "点击「登录同步」或运行 `kimi login`"
            )
        case .transientFailure:
            return QuotaSnapshot(
                agentID: .kimicode,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Kimi Code Web",
                requiresWebLogin: false,
                errorMessage: "网页响应较慢，请重试"
            )
        case .payload(let resultData):
            guard let result = try? JSONSerialization.jsonObject(with: resultData) as? [String: Any] else {
                return QuotaSnapshot(
                    agentID: .kimicode,
                    remainingPercent: nil,
                    isWorking: isWorking,
                    sourceDescription: "Kimi Code 未连接",
                    requiresWebLogin: false,
                    errorMessage: "无法解析 Kimi Code 网页返回"
                )
            }

            let validEmail = Self.validatedEmail(result["email"] as? String)
            let validNickname = Self.validatedDisplayHandle(result["nickname"] as? String)
            let planTier = Self.formatMembershipLevel(result["planTier"] as? String)
                ?? (result["planTier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            if let apiObj = result["apiPayload"],
               JSONSerialization.isValidJSONObject(apiObj),
               let apiData = try? JSONSerialization.data(withJSONObject: apiObj),
               let parsed = Self.parseUsagePayload(
                   apiData,
                   isWorking: isWorking,
                   sourceDescription: "Kimi Code Web",
                   requireFeatureCodingScope: true,
                   fallbackEmail: validEmail,
                   fallbackHandle: validNickname,
                   fallbackPlanTier: planTier?.isEmpty == false ? planTier : nil
               ) {
                return parsed
            }

            if let loggedIn = result["loggedIn"] as? Bool, loggedIn,
               let remaining = Self.parseNumeric(result["remaining"]),
               remaining >= 0, remaining <= 100 {
                let rawResetText = (result["resetText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsedResetDate = QuotaSnapshot.parseValidResetDate(from: rawResetText)
                let cleanResetText: String? = {
                    guard parsedResetDate == nil, let t = rawResetText, !t.isEmpty else { return nil }
                    if t.contains("1970") || t.contains("0001") { return nil }
                    return t
                }()

                var builtWindows: [QuotaWindow] = []
                if let rawWins = result["windows"] as? [[String: Any]] {
                    for w in rawWins {
                        if let label = (w["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !label.isEmpty,
                           let r = Self.parseNumeric(w["remaining"]), r >= 0, r <= 100 {
                            builtWindows.append(QuotaWindow(label: label, remainingPercent: r, isPrimary: false))
                        }
                    }
                }
                if builtWindows.isEmpty {
                    builtWindows = [
                        QuotaWindow(
                            label: "Kimi Code 额度",
                            remainingPercent: remaining,
                            resetsAt: parsedResetDate,
                            resetText: cleanResetText,
                            isPrimary: true
                        )
                    ]
                } else {
                    var minIdx = 0
                    for idx in 1..<builtWindows.count where builtWindows[idx].remainingPercent < builtWindows[minIdx].remainingPercent {
                        minIdx = idx
                    }
                    builtWindows = builtWindows.enumerated().map { idx, w in
                        QuotaWindow(
                            label: w.label,
                            remainingPercent: w.remainingPercent,
                            resetsAt: idx == minIdx ? parsedResetDate : nil,
                            resetText: idx == minIdx ? cleanResetText : nil,
                            isPrimary: idx == minIdx
                        )
                    }
                }

                let bottleneck = builtWindows.first(where: \.isPrimary) ?? builtWindows[0]
                return QuotaSnapshot(
                    agentID: .kimicode,
                    remainingPercent: bottleneck.remainingPercent,
                    accountEmail: validEmail,
                    accountHandle: validEmail == nil ? validNickname : nil,
                    planTier: planTier?.isEmpty == false ? planTier : "Kimi Code",
                    primaryLabel: bottleneck.label,
                    resetsAt: parsedResetDate,
                    resetText: cleanResetText,
                    windows: builtWindows,
                    isWorking: isWorking,
                    sourceDescription: "Kimi Code Web"
                )
            }

            let redirected = (result["isLoginRedirect"] as? Bool) ?? false
            return QuotaSnapshot(
                agentID: .kimicode,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Kimi Code 未连接",
                requiresWebLogin: redirected,
                errorMessage: redirected ? "请点击「登录同步」在默认浏览器登录 Kimi Code" : "控制台页面未显示可识别的额度"
            )
        }
    }

    // MARK: - HTTP Requests & Pinned OAuth Refresh

    private enum APIFetchResult {
        case snapshot(QuotaSnapshot)
        case unauthorized
        case unavailable
    }

    private static func requestUsagesAPI(
        url: URL,
        bearerToken: String,
        deviceID: String?,
        isWorking: Bool,
        sourceDescription: String
    ) async -> APIFetchResult {
        guard url == defaultUsagesURL || url == overseaUsagesURL else {
            return .unavailable
        }
        var req = URLRequest(url: url, timeoutInterval: 6.5)
        req.httpMethod = "GET"
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (header, value) in identityHeaders(deviceID: deviceID) {
            req.setValue(value, forHTTPHeaderField: header)
        }

        // Fetch cached-or-live `/coding/v1/me` concurrently so OAuth & API paths resolve `email ?? nickname` + `user_level_name` (Allegretto, etc.) with 0ms added serial latency!
        async let usagesCall = try? KimiCredentialHTTP.session.data(for: req)
        async let profileCall = fetchUserProfileIfAvailable(usagesURL: url, bearerToken: bearerToken, deviceID: deviceID)

        let (usagesPair, userProfile) = await (usagesCall, profileCall)
        guard let (data, resp) = usagesPair,
              let http = resp as? HTTPURLResponse else {
            return .unavailable
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            return .unauthorized
        }
        guard http.statusCode == 200,
              let snap = parseUsagePayload(
                  data,
                  isWorking: isWorking,
                  sourceDescription: sourceDescription,
                  fallbackEmail: userProfile?.email,
                  fallbackHandle: userProfile?.nickname,
                  fallbackPlanTier: userProfile?.planTier
              ) else {
            return .unavailable
        }
        return .snapshot(snap)
    }

    private static func fetchUserProfileIfAvailable(
        usagesURL: URL,
        bearerToken: String,
        deviceID: String?
    ) async -> UserProfile? {
        guard let meURL = meURL(forUsagesURL: usagesURL) else { return nil }
        let cacheKey = credentialFingerprint(kind: "me", scope: meURL.absoluteString, secret: bearerToken)
        let cached = KimiCodeSnapshotCache.shared.cachedProfile(forKey: cacheKey)
        if cached.hit {
            return cached.profile
        }

        var req = URLRequest(url: meURL, timeoutInterval: 4.5)
        req.httpMethod = "GET"
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (header, value) in identityHeaders(deviceID: deviceID) {
            req.setValue(value, forHTTPHeaderField: header)
        }

        guard let (data, resp) = try? await KimiCredentialHTTP.session.data(for: req),
              let http = resp as? HTTPURLResponse else {
            // Network glitch: don't poison cache for long
            return nil
        }

        if http.statusCode == 200, let parsed = parseMePayload(data) {
            KimiCodeSnapshotCache.shared.storeProfile(parsed, forKey: cacheKey, ttl: 1800.0)
            return parsed
        }
        if http.statusCode == 404 || http.statusCode == 401 || http.statusCode == 403 {
            // Endpoint unsupported for this key type -> short negative cache so we don't re-probe every tick
            KimiCodeSnapshotCache.shared.storeProfile(nil, forKey: cacheKey, ttl: 300.0)
        }
        return nil
    }

    /// Parses `/coding/v1/me` response supporting both overseas email accounts and domestic CN phone-login accounts (`nickname` + `user_level_name`).
    static func parseMePayload(_ data: Data) -> UserProfile? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let dataDict = root["data"] as? [String: Any]
        let userDict = (root["user"] as? [String: Any])
            ?? (dataDict?["user"] as? [String: Any])
            ?? (root["profile"] as? [String: Any])
            ?? (dataDict?["profile"] as? [String: Any])
            ?? dataDict
        let membershipDict = (userDict?["membership"] as? [String: Any])
            ?? (dataDict?["membership"] as? [String: Any])
            ?? (root["membership"] as? [String: Any])
            ?? (userDict?["subscription"] as? [String: Any])
            ?? (dataDict?["subscription"] as? [String: Any])
            ?? (root["subscription"] as? [String: Any])

        func firstNonEmpty(_ candidates: [Any?]) -> String? {
            for item in candidates {
                if let s = (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                    return s
                }
            }
            return nil
        }

        let rawEmail = firstNonEmpty([
            userDict?["email"], dataDict?["email"], root["email"],
            userDict?["user_email"], dataDict?["user_email"], root["user_email"]
        ])
        let rawNickname = firstNonEmpty([
            userDict?["nickname"], dataDict?["nickname"], root["nickname"],
            userDict?["nick_name"], dataDict?["nick_name"], root["nick_name"],
            userDict?["display_name"], dataDict?["display_name"], root["display_name"],
            userDict?["name"], dataDict?["name"], root["name"],
            userDict?["username"], dataDict?["username"], root["username"],
            userDict?["masked_phone"], dataDict?["masked_phone"], root["masked_phone"],
            userDict?["phone"], dataDict?["phone"], root["phone"],
            userDict?["mobile"], dataDict?["mobile"], root["mobile"]
        ])

        // Never promote a free-form `nickname` into `email` (prevents nickname collisions in account continuity & multiplier keys)
        let parsedEmail = validatedEmail(rawEmail)
        let parsedNickname = parsedEmail == nil ? validatedDisplayHandle(rawNickname) : nil

        let rawLevel = firstNonEmpty([
            userDict?["user_level_name"], dataDict?["user_level_name"], root["user_level_name"],
            userDict?["userLevelName"], dataDict?["userLevelName"], root["userLevelName"],
            userDict?["level_name"], dataDict?["level_name"], root["level_name"],
            userDict?["levelName"], dataDict?["levelName"], root["levelName"],
            membershipDict?["user_level_name"], membershipDict?["level_name"],
            membershipDict?["title"], membershipDict?["name"],
            membershipDict?["level"],
            userDict?["level"], dataDict?["level"], root["level"],
            userDict?["plan_name"], dataDict?["plan_name"], root["plan_name"],
            userDict?["plan"], dataDict?["plan"], root["plan"],
            userDict?["tier"], dataDict?["tier"], root["tier"]
        ])
        let planTier = formatMembershipLevel(rawLevel)

        if parsedEmail == nil && parsedNickname == nil && planTier == nil {
            return nil
        }
        return UserProfile(email: parsedEmail, nickname: parsedNickname, planTier: planTier)
    }

    fileprivate static func requestTokenRefresh(
        current: OAuthToken,
        deviceID: String?
    ) async -> OAuthToken? {
        var req = URLRequest(url: pinnedOAuthTokenURL, timeoutInterval: 8.0)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (header, value) in identityHeaders(deviceID: deviceID) {
            req.setValue(value, forHTTPHeaderField: header)
        }

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: oauthClientID),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: current.refreshToken)
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        guard let (data, resp) = try? await KimiCredentialHTTP.session.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = (json["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !accessToken.isEmpty else {
            return nil
        }

        let refreshToken = (json["refresh_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let expiresIn = parseNumeric(json["expires_in"]).flatMap { $0 > 0 ? $0 : nil } ?? current.expiresIn
        let expiresAt = parseNumeric(json["expires_at"]).flatMap { $0 > 0 ? $0 : nil } ?? (Date().timeIntervalSince1970 + max(60, expiresIn))
        let scope = (json["scope"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenType = (json["token_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        return OAuthToken(
            accessToken: accessToken,
            refreshToken: (refreshToken?.isEmpty == false ? refreshToken! : current.refreshToken),
            expiresAt: expiresAt,
            expiresIn: expiresIn,
            scope: (scope?.isEmpty == false ? scope! : current.scope),
            tokenType: (tokenType?.isEmpty == false ? tokenType! : current.tokenType)
        )
    }

    static func identityHeaders(deviceID: String?, bundleVersion: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) -> [String: String] {
        let cleanVer = bundleVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        var headers: [String: String] = [
            "User-Agent": (cleanVer?.isEmpty == false) ? "KimiCLI/\(asciiHeader(cleanVer!))" : "KimiCLI",
            "X-Msh-Platform": "kimi_cli",
            "X-Msh-Device-Name": asciiHeader(Host.current().localizedName ?? ProcessInfo.processInfo.hostName),
            "X-Msh-Device-Model": asciiHeader("macOS \(osString) \(arch)"),
            "X-Msh-Os-Version": asciiHeader(osString)
        ]
        if let cleanVer, !cleanVer.isEmpty {
            headers["X-Msh-Version"] = asciiHeader(cleanVer)
        }
        if let deviceID = deviceID?.trimmingCharacters(in: .whitespacesAndNewlines), !deviceID.isEmpty {
            headers["X-Msh-Device-Id"] = asciiHeader(deviceID)
        }
        return headers
    }

    private static func asciiHeader(_ raw: String, fallback: String = "unknown") -> String {
        let cleaned = raw.unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7E }
        let str = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespacesAndNewlines)
        return str.isEmpty ? fallback : str
    }

    // MARK: - Pure Testable Usage Payload Parser

    /// Strictly separates:
    /// - Contract A (`BillingService/GetUsages`): `usages` array present -> ONLY accepts `scope == "FEATURE_CODING"`, NEVER falls back to `FEATURE_CHAT` or `usages.first`!
    /// - Contract B (`/coding/v1/usages`): direct `usage` + `limits`.
    /// Enforces Series-Gate Bottleneck Law (`effectiveRemaining = min(windows)`), rejects invalid counts/epochs, and never invents 100%.
    static func parseUsagePayload(
        _ data: Data,
        isWorking: Bool,
        sourceDescription: String,
        requireFeatureCodingScope: Bool = false,
        now: Date = Date(),
        fallbackEmail: String? = nil,
        fallbackHandle: String? = nil,
        fallbackPlanTier: String? = nil
    ) -> QuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let weeklyDetail: [String: Any]?
        let limitEntries: [[String: Any]]

        if requireFeatureCodingScope {
            guard let usages = root["usages"] as? [[String: Any]],
                  let codingEntry = usages.first(where: { ($0["scope"] as? String)?.uppercased() == "FEATURE_CODING" }) else {
                return nil
            }
            if let rawDetail = codingEntry["detail"], !(rawDetail is NSNull) {
                guard let dict = rawDetail as? [String: Any] else { return nil }
                weeklyDetail = dict
            } else {
                weeklyDetail = nil
            }
            if let rawLimits = codingEntry["limits"], !(rawLimits is NSNull) {
                guard let arr = rawLimits as? [[String: Any]] else { return nil }
                limitEntries = arr
            } else {
                limitEntries = []
            }
        } else {
            if let rawUsage = root["usage"], !(rawUsage is NSNull) {
                guard let dict = rawUsage as? [String: Any] else { return nil }
                weeklyDetail = dict
            } else {
                weeklyDetail = nil
            }
            if let rawLimits = root["limits"], !(rawLimits is NSNull) {
                guard let arr = rawLimits as? [[String: Any]] else { return nil }
                limitEntries = arr
            } else {
                limitEntries = []
            }
        }

        struct ParsedWindow {
            let window: QuotaWindow
            let shortLabel: String
        }

        var parsedWindows: [ParsedWindow] = []

        // 1. Parse rolling short-term limits (fail-closed if any provided limit entry is malformed!)
        for (idx, entry) in limitEntries.enumerated() {
            let detail: [String: Any]
            if let rawDetail = entry["detail"], !(rawDetail is NSNull) {
                guard let dict = rawDetail as? [String: Any] else { return nil }
                detail = dict
            } else {
                detail = entry
            }
            let windowMeta = entry["window"] as? [String: Any]
            let duration = parseSafeDuration(windowMeta?["duration"])
            let timeUnit = (windowMeta?["timeUnit"] as? String) ?? (windowMeta?["time_unit"] as? String)
            let fallbackTitle = idx == 0 ? "5 小时限额" : "周期限额 \(idx + 1)"
            let formatted = formatWindowLabel(duration: duration, timeUnit: timeUnit, fallback: fallbackTitle)

            guard let win = buildQuotaWindow(from: detail, label: formatted.title) else {
                return nil
            }
            parsedWindows.append(ParsedWindow(window: win, shortLabel: formatted.short))
        }

        // 2. Parse weekly / primary usage allocation (fail-closed if weekly detail is present but malformed!)
        if let weeklyDetail {
            guard let weeklyWin = buildQuotaWindow(from: weeklyDetail, label: "本周限额") else {
                return nil
            }
            parsedWindows.append(ParsedWindow(window: weeklyWin, shortLabel: "本周"))
        }

        guard !parsedWindows.isEmpty else {
            return nil
        }

        // Exact Series-Gate Bottleneck Law: strictly pick the lowest remainingPercent (tie keeps earlier short rolling window)
        var bottleneckIndex = 0
        for idx in 1..<parsedWindows.count {
            if parsedWindows[idx].window.remainingPercent < parsedWindows[bottleneckIndex].window.remainingPercent {
                bottleneckIndex = idx
            }
        }

        let finalWindows: [QuotaWindow] = parsedWindows.enumerated().map { idx, item in
            QuotaWindow(
                label: item.window.label,
                remainingPercent: item.window.remainingPercent,
                resetsAt: item.window.resetsAt,
                resetText: item.window.resetText,
                isPrimary: idx == bottleneckIndex
            )
        }

        let bottleneck = finalWindows[bottleneckIndex]

        let userDict = root["user"] as? [String: Any]
        let membershipDict = (userDict?["membership"] as? [String: Any]) ?? (root["membership"] as? [String: Any])
        let explicitLevelName = (userDict?["user_level_name"] as? String)
            ?? (root["user_level_name"] as? String)
            ?? (membershipDict?["user_level_name"] as? String)
            ?? (membershipDict?["level_name"] as? String)
        let genericLevel = (membershipDict?["level"] as? String)
            ?? (root["level"] as? String)
            ?? (root["plan"] as? String)

        // Prefer explicit `user_level_name` (e.g. Allegretto/Moderato/Vivace) or `/coding/v1/me` profile tier over coarse `LEVEL_ADVANCED` enums!
        let planTier: String = formatMembershipLevel(explicitLevelName)
            ?? fallbackPlanTier
            ?? formatMembershipLevel(genericLevel)
            ?? "Kimi Code"
        let accountEmail = validatedEmail(userDict?["email"] as? String)
            ?? validatedEmail(root["email"] as? String)
            ?? validatedEmail(fallbackEmail)
        let accountHandle: String? = accountEmail == nil
            ? (validatedDisplayHandle(userDict?["nickname"] as? String)
                ?? validatedDisplayHandle(root["nickname"] as? String)
                ?? validatedDisplayHandle(fallbackHandle))
            : nil

        let subtitleParts = parsedWindows.prefix(2).map { item in
            "\(item.shortLabel)剩 \(QuotaSnapshot.displayPercentInt(item.window.remainingPercent))%"
        }
        let subtitle = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")

        return QuotaSnapshot(
            agentID: .kimicode,
            remainingPercent: bottleneck.remainingPercent,
            accountEmail: accountEmail,
            accountHandle: accountHandle,
            planTier: planTier,
            primaryLabel: bottleneck.label,
            resetsAt: bottleneck.resetsAt,
            resetText: bottleneck.resetText,
            windows: finalWindows,
            subtitle: subtitle,
            isWorking: isWorking,
            sourceDescription: sourceDescription,
            updatedAt: now
        )
    }

    private static func buildQuotaWindow(
        from detail: [String: Any],
        label: String
    ) -> QuotaWindow? {
        guard let limit = parseNumeric(detail["limit"]), limit > 0 else {
            return nil
        }

        let hasUsedKey = detail["used"] != nil && !(detail["used"] is NSNull)
        let hasRemKey = detail["remaining"] != nil && !(detail["remaining"] is NSNull)
        let usedVal = parseNumeric(detail["used"])
        let remainingVal = parseNumeric(detail["remaining"])

        // Reject malformed types when key is present
        if hasUsedKey && usedVal == nil { return nil }
        if hasRemKey && remainingVal == nil { return nil }

        // Reject negative consumption or impossible >limit remaining counts (prevents fake 100%!)
        if let u = usedVal, u < 0 { return nil }
        if let r = remainingVal, r > limit { return nil }

        let resolvedRemaining: Double
        let resolvedUsed: Double
        if let r = remainingVal {
            if r < 0 {
                // Only negative remaining caused by genuine over-limit consumption (`used >= limit`) maps to 0%
                guard let u = usedVal, u >= limit else { return nil }
                resolvedRemaining = 0
                resolvedUsed = u
            } else {
                if let u = usedVal {
                    // Nonzero consumption can never leave 100% remaining, and used+remaining must conserve limit!
                    if u > 0.0001 && r >= limit - 0.0001 {
                        return nil
                    }
                    if u >= limit && r > 0.0001 {
                        return nil
                    }
                    if u <= limit && abs((u + r) - limit) > max(0.05, limit * 0.005) {
                        return nil
                    }
                }
                resolvedRemaining = r
                resolvedUsed = usedVal ?? max(0, limit - r)
            }
        } else if let u = usedVal {
            resolvedUsed = u
            resolvedRemaining = max(0, limit - u)
        } else {
            return nil
        }

        let pct = max(0, min(100, (resolvedRemaining / limit) * 100.0))

        let rawReset: Any? = detail["resetTime"] ?? detail["reset_time"] ?? detail["resetAt"] ?? detail["reset_at"]
        let resetsAt = QuotaSnapshot.parseValidResetDate(from: rawReset)
        let resetText: String? = (resetsAt == nil && resolvedUsed <= 0.0001 && pct >= 99.9) ? "未消耗" : nil

        return QuotaWindow(
            label: label,
            remainingPercent: pct,
            resetsAt: resetsAt,
            resetText: resetText,
            isPrimary: false
        )
    }

    private static func parseSafeDuration(_ raw: Any?) -> Int? {
        guard let val = parseNumeric(raw) else { return nil }
        let rounded = val.rounded()
        guard rounded >= 1, rounded <= 525_600, let exact = Int(exactly: rounded) else { return nil }
        return exact
    }

    static func parseNumeric(_ raw: Any?) -> Double? {
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
            let val = num.doubleValue
            return val.isFinite ? val : nil
        }
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let val = Double(trimmed), val.isFinite else { return nil }
            return val
        }
        return nil
    }

    static func validatedEmail(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.contains(where: \.isWhitespace),
              let atIdx = trimmed.firstIndex(of: "@"),
              atIdx != trimmed.startIndex else {
            return nil
        }
        let domain = trimmed[trimmed.index(after: atIdx)...]
        guard domain.contains("."), !domain.hasPrefix("."), !domain.hasSuffix(".") else {
            return nil
        }
        return trimmed
    }

    /// Validates a non-verified display handle (e.g. domestic Kimi `nickname` or masked phone), keeping `accountEmail` strictly limited to verified email fields.
    static func validatedDisplayHandle(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.count <= 48,
              !trimmed.contains(where: \.isNewline) else {
            return nil
        }
        let lower = trimmed.lowercased()
        if ["null", "undefined", "none", "unknown", "-", "—"].contains(lower) {
            return nil
        }
        return trimmed
    }

    static func formatMembershipLevel(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        var cleaned = raw
        if cleaned.uppercased().hasPrefix("LEVEL_") {
            cleaned = String(cleaned.dropFirst("LEVEL_".count))
        }
        cleaned = cleaned
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        let titled = cleaned
            .split(separator: " ")
            .map { part -> String in
                let low = part.lowercased()
                if low == "vip" { return "VIP" }
                return low.capitalized
            }
            .joined(separator: " ")

        if titled.lowercased().hasPrefix("kimi code") {
            return titled
        }
        return "Kimi Code \(titled)"
    }

    static func formatWindowLabel(duration: Int?, timeUnit: String?, fallback: String) -> (title: String, short: String) {
        guard let duration, duration > 0 else {
            return (fallback, fallback.contains("5") ? "5h" : fallback)
        }
        let unit = (timeUnit ?? "").uppercased()
        if unit.contains("MINUTE") {
            if duration % 60 == 0 {
                let hours = duration / 60
                return ("\(hours) 小时限额", "\(hours)h")
            }
            return ("\(duration) 分钟限额", "\(duration)m")
        }
        if unit.contains("HOUR") {
            return ("\(duration) 小时限额", "\(duration)h")
        }
        if unit.contains("DAY") {
            if duration == 7 { return ("本周限额", "本周") }
            return ("\(duration) 天限额", "\(duration)d")
        }
        return (fallback, fallback)
    }

    // MARK: - Local Credential Discovery (Root-Consistent & Strictly Product-Isolated)

    /// When `KIMI_CODE_HOME` is explicitly set, ONLY that directory is consulted (never falls through to `~/.kimi-code` or `~/.kimi`).
    static func candidateHomeDirectories(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [URL] {
        if let custom = environment["KIMI_CODE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return [URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL]
        }
        let defaults = [
            URL(fileURLWithPath: "\(homePath)/.kimi-code", isDirectory: true).standardizedFileURL,
            URL(fileURLWithPath: "\(homePath)/.kimi", isDirectory: true).standardizedFileURL
        ]
        var seen = Set<String>()
        return defaults.filter { seen.insert($0.path).inserted }
    }

    static func discoverActiveCredential(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> ActiveCredential? {
        let dirs = candidateHomeDirectories(environment: environment, homePath: homePath)

        // 1. Check OAuth credentials first, pairing `device_id` and any same-home fallback API key into the composite fingerprint
        for dir in dirs {
            let credURL = dir.appendingPathComponent("credentials/kimi-code.json")
            if let data = try? Data(contentsOf: credURL),
               let token = parseOAuthToken(from: data) {
                let deviceID = readDeviceID(in: dir)
                let sameHomeFallback = resolveLocalKimiCodeAPIKey(environment: [:], homeDirectories: [dir])
                let fp = oauthCompositeFingerprint(
                    fileURL: credURL,
                    refreshToken: token.refreshToken,
                    sameHomeFallback: sameHomeFallback
                )
                return .oauth(token: token, fileURL: credURL, homeDir: dir, deviceID: deviceID, fingerprint: fp)
            }
        }

        // 2. Check explicit `KIMI_CODE_API_KEY` env var (if set to an invalid non-Kimi key, fail closed rather than borrowing another file)
        if let rawEnvKey = environment["KIMI_CODE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawEnvKey.isEmpty {
            guard let envResolved = resolveLocalKimiCodeAPIKey(environment: environment, homeDirectories: []) else {
                return nil
            }
            let deviceID = dirs.first.flatMap(readDeviceID(in:))
            let fp = credentialFingerprint(kind: "apikey", scope: envResolved.usagesURL.absoluteString, secret: envResolved.key)
            return .apiKey(resolved: envResolved, deviceID: deviceID, fingerprint: fp)
        }

        // 3. Check per-home config.toml / config.json, pairing `device_id` from that same home root
        for dir in dirs {
            if let resolved = resolveLocalKimiCodeAPIKey(environment: [:], homeDirectories: [dir]) {
                let deviceID = readDeviceID(in: dir)
                let fp = credentialFingerprint(kind: "apikey", scope: resolved.usagesURL.absoluteString, secret: resolved.key)
                return .apiKey(resolved: resolved, deviceID: deviceID, fingerprint: fp)
            }
        }
        return nil
    }

    static func oauthCompositeFingerprint(
        fileURL: URL,
        refreshToken: String,
        sameHomeFallback: ResolvedAPIKey?
    ) -> String {
        let fallbackPart = sameHomeFallback.map {
            credentialFingerprint(kind: "apikey", scope: $0.usagesURL.absoluteString, secret: $0.key)
        } ?? "none"
        return credentialFingerprint(
            kind: "oauth",
            scope: fileURL.standardizedFileURL.path,
            secret: "\(refreshToken)|\(fallbackPart)"
        )
    }

    static func credentialFingerprint(kind: String, scope: String, secret: String) -> String {
        let digest = SHA256.hash(data: Data("\(kind)|\(scope)|\(secret)".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func readDeviceID(in dir: URL) -> String? {
        let file = dir.appendingPathComponent("device_id")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func parseOAuthToken(from data: Data) -> OAuthToken? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = (root["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let refresh = (root["refresh_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !access.isEmpty, !refresh.isEmpty,
              let expiresAt = parseNumeric(root["expires_at"]),
              let expiresIn = parseNumeric(root["expires_in"]) else {
            return nil
        }
        let scope = (root["scope"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenType = (root["token_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return OAuthToken(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: expiresAt,
            expiresIn: expiresIn,
            scope: scope?.isEmpty == false ? scope! : "kimi-code",
            tokenType: tokenType?.isEmpty == false ? tokenType! : "Bearer"
        )
    }

    /// Creates temp file with `0600` permissions from birth (`open(..., O_CREAT | O_EXCL | O_WRONLY, 0o600)`), `fsync`s, and atomically renames.
    @discardableResult
    static func writeTokenAtomically0600(_ token: OAuthToken, to fileURL: URL) -> Bool {
        let payload: [String: Any] = [
            "access_token": token.accessToken,
            "refresh_token": token.refreshToken,
            "expires_at": token.expiresAt,
            "expires_in": token.expiresIn,
            "scope": token.scope,
            "token_type": token.tokenType
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            return false
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let tmpPath = dir.appendingPathComponent(".kimi-code.\(UUID().uuidString).tmp").path
        let fd = Darwin.open(tmpPath, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { return false }

        let writtenOk: Bool = data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, base.advanced(by: offset), remaining)
                if n <= 0 { return false }
                offset += n
                remaining -= n
            }
            return Darwin.fsync(fd) == 0
        }
        _ = Darwin.close(fd)

        guard writtenOk else {
            _ = Darwin.unlink(tmpPath)
            return false
        }
        if Darwin.rename(tmpPath, fileURL.path) != 0 {
            _ = Darwin.unlink(tmpPath)
            return false
        }
        _ = Darwin.chmod(fileURL.path, 0o600)
        return true
    }

    static func resolveLocalKimiCodeAPIKey(
        environment: [String: String],
        homeDirectories: [URL]
    ) -> ResolvedAPIKey? {
        if let envKey = environment["KIMI_CODE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envKey.isEmpty {
            let base = environment["KIMI_CODE_BASE_URL"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            if isAuthenticKimiCodeEntry(sectionName: "env", baseURL: base, apiKey: envKey) {
                return ResolvedAPIKey(key: envKey, usagesURL: usagesURL(forBaseURL: base) ?? defaultUsagesURL)
            }
            return nil
        }

        for dir in homeDirectories {
            let tomlURL = dir.appendingPathComponent("config.toml")
            if let text = try? String(contentsOf: tomlURL, encoding: .utf8),
               let resolved = extractKimiCodeAPIKey(fromTOML: text) {
                return resolved
            }
            let jsonURL = dir.appendingPathComponent("config.json")
            if let data = try? Data(contentsOf: jsonURL),
               let resolved = extractKimiCodeAPIKey(fromJSON: data) {
                return resolved
            }
        }
        return nil
    }

    /// Extracts ONLY genuine Kimi Code API keys (`sk-kimi-...` or providers explicitly targeting `https://api.kimi.{com,ai}/coding...`).
    /// Strictly rejects Moonshot Open Platform (`api.moonshot.cn`), plain HTTP, non-`/coding` paths, and third-party proxies.
    static func extractKimiCodeAPIKey(fromTOML text: String) -> ResolvedAPIKey? {
        var currentSection = ""
        var sections: [String: [String: String]] = [:]

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripTOMLComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("["), line.hasSuffix("]") {
                currentSection = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }

            guard let eqIdx = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2)
                || (value.hasPrefix("'") && value.hasSuffix("'") && value.count >= 2) {
                value = String(value.dropFirst().dropLast())
            }
            sections[currentSection, default: [:]][key] = value
        }

        for (sectionName, kv) in sections.sorted(by: { $0.key < $1.key }) {
            let apiKey = (kv["api_key"] ?? kv["apikey"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !apiKey.isEmpty else { continue }
            let baseURL = (kv["base_url"] ?? kv["baseurl"])?.trimmingCharacters(in: .whitespacesAndNewlines)

            if isAuthenticKimiCodeEntry(sectionName: sectionName, baseURL: baseURL, apiKey: apiKey) {
                let target = usagesURL(forBaseURL: baseURL) ?? defaultUsagesURL
                return ResolvedAPIKey(key: apiKey, usagesURL: target)
            }
        }
        return nil
    }

    static func extractKimiCodeAPIKey(fromJSON data: Data) -> ResolvedAPIKey? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let direct = (root["kimi_code_api_key"] as? String ?? root["kimiCodeApiKey"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !direct.isEmpty {
            let base = (root["base_url"] as? String) ?? (root["baseUrl"] as? String)
            if isAuthenticKimiCodeEntry(sectionName: "kimi_code_api_key", baseURL: base, apiKey: direct) {
                return ResolvedAPIKey(key: direct, usagesURL: usagesURL(forBaseURL: base) ?? defaultUsagesURL)
            }
            return nil
        }

        if let topKey = (root["api_key"] as? String ?? root["apiKey"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !topKey.isEmpty {
            let base = (root["base_url"] as? String) ?? (root["baseUrl"] as? String)
            if isAuthenticKimiCodeEntry(sectionName: "", baseURL: base, apiKey: topKey) {
                return ResolvedAPIKey(key: topKey, usagesURL: usagesURL(forBaseURL: base) ?? defaultUsagesURL)
            }
        }

        if let providers = root["providers"] as? [String: Any] {
            for (name, rawVal) in providers.sorted(by: { $0.key < $1.key }) {
                guard let dict = rawVal as? [String: Any] else { continue }
                let apiKey = (dict["api_key"] as? String ?? dict["apiKey"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !apiKey.isEmpty else { continue }
                let baseURL = (dict["base_url"] as? String ?? dict["baseUrl"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if isAuthenticKimiCodeEntry(sectionName: "providers.\(name)", baseURL: baseURL, apiKey: apiKey) {
                    return ResolvedAPIKey(key: apiKey, usagesURL: usagesURL(forBaseURL: baseURL) ?? defaultUsagesURL)
                }
            }
        }

        return nil
    }

    private static func isAuthenticKimiCodeEntry(
        sectionName _: String,
        baseURL: String?,
        apiKey: String
    ) -> Bool {
        let trimmedBase = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // If `base_url` is specified, it MUST be an official HTTPS `/coding` endpoint
        if !trimmedBase.isEmpty {
            return usagesURL(forBaseURL: trimmedBase) != nil
        }

        // Without an explicit official `/coding` `base_url`, strictly require the `sk-kimi-` Coding key prefix!
        return apiKey.hasPrefix("sk-kimi-")
    }

    /// Requires HTTPS + exact `api.kimi.com` or `api.kimi.ai` host + `/coding` path prefix!
    static func usagesURL(forBaseURL raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return nil
        }
        let path = url.path
        guard path == "/coding" || path.hasPrefix("/coding/") else {
            return nil
        }
        if host == "api.kimi.ai" {
            return overseaUsagesURL
        }
        if host == "api.kimi.com" {
            return defaultUsagesURL
        }
        return nil
    }

    private static func stripTOMLComment(_ line: String) -> String {
        var inDouble = false
        var inSingle = false
        var escaped = false
        var out = ""
        for ch in line {
            if escaped {
                out.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                out.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "#" && !inDouble && !inSingle {
                break
            }
            out.append(ch)
        }
        return out
    }

    // MARK: - Short-TTL Cached Working State Detection (Prevents Redundant MainActor IPC)

    static func checkIsWorking() async -> Bool {
        if let cached = KimiCodeSnapshotCache.shared.cachedWorking() {
            return cached
        }
        let appRunning = await CopilotProvider.isAppRunning(.kimicode)
        if appRunning {
            KimiCodeSnapshotCache.shared.storeWorking(true)
            return true
        }
        let dirs = candidateHomeDirectories()
        let activeOnDisk = await Task.detached(priority: .utility) {
            let now = Date()
            for dir in dirs {
                for sub in ["sessions", "logs"] {
                    let path = dir.appendingPathComponent(sub).path
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                       let mtime = attrs[.modificationDate] as? Date,
                       now.timeIntervalSince(mtime) < 12.0 {
                        return true
                    }
                }
            }
            return false
        }.value
        KimiCodeSnapshotCache.shared.storeWorking(activeOnDisk)
        return activeOnDisk
    }
}
