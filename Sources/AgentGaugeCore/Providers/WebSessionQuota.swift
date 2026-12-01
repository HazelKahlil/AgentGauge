import Foundation

/// Sources which can supply a quota independently of the app's website session.
protocol LocalQuotaSource: UsageProvider {
    func fetchLocalQuota() async -> QuotaSnapshot?
}

extension LocalQuotaSource {
    public func fetchSnapshot() async -> QuotaSnapshot {
        if let local = await fetchLocalQuota() { return local }
        return await WebSessionQuota.fetch(agentID)
    }
}

/// Reads only the product page in AgentGauge's own WebKit store. Never consults
/// native credentials, decorates a result with a local identity, or returns a cached quota.
enum WebSessionQuota {
    static func fetch(_ id: AgentID, readPage: QuotaPageReader = WebUsageFetcher.readQuotaPage) async -> QuotaSnapshot {
        switch id {
        case .cursor: return await CursorProvider().fetchWebQuota(isWorking: CursorProvider.checkIsWorking(), readPage: readPage)
        case .claude: return await ClaudeProvider().fetchWebQuota(isWorking: ClaudeProvider.checkIsWorking(), readPage: readPage)
        case .gemini: return await GeminiProvider().fetchConsumerQuota(isWorking: await CopilotProvider.isAppRunning(id), readPage: readPage)
        case .workbuddy: return await WorkBuddyProvider().fetchWebQuota(isWorking: WorkBuddyProvider.checkIsWorking(), readPage: readPage)
        case .kimicode: return await KimiCodeProvider().fetchWebQuota(isWorking: await KimiCodeProvider.checkIsWorking(), readPage: readPage)
        default: return await GenericWebUsageProvider(agentID: id).fetchSnapshot(readPage: readPage, useCache: false)
        }
    }
}
