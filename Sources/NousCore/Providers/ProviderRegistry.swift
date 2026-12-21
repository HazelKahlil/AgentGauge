import Foundation

public enum ProviderRegistry {
    public static func allProviders() -> [any UsageProvider] {
        AgentID.allCases.map { provider(for: $0) }
    }

    public static func provider(for id: AgentID) -> any UsageProvider {
        switch id {
        // Core native desktop & CLI providers
        case .codex: return CodexProvider()
        case .antigravity: return AntigravityProvider()
        case .claude: return ClaudeProvider()
        case .cursor: return CursorProvider()
        case .grokbot: return GrokBotProvider()
        case .windsurf: return WindsurfProvider()
        case .workbuddy: return WorkBuddyProvider()
        case .kimicode: return KimiCodeProvider()
        case .vscode: return CopilotProvider()
        case .gemini: return GeminiProvider()
        case .grok: return GrokDesktopProvider()
        case .deepseek: return DeepSeekProvider()
        case .kimi: return KimiProvider()

        // Dedicated protocol / CLI / local XML / Chromium-storage / dual-site providers
        case .kiro: return KiroProvider()
        case .doubao: return VolcengineProvider()
        case .chatglm, .zai: return ZhipuAndZaiProvider(agentID: id)
        case .minimax: return MiniMaxProvider()
        case .devin: return DevinProvider()
        case .qoder: return QoderProvider()
        case .stepfun: return StepFunProvider()
        case .xiaomimimo: return XiaomiMiMoProvider()
        case .geminicli: return GeminiCLIProvider()
        case .grokcli: return GrokCLIProvider()
        case .intellij, .pycharm, .webstorm, .jetbrainsai: return JetBrainsAIProvider(agentID: id)
        case .opencodego: return OpenCodeGoProvider()
        case .commandcode: return CommandCodeProvider()
        case .ollamacloud: return OllamaCloudProvider()
        case .alibabatokenplan: return AlibabaTokenPlanProvider()
        case .dimagent: return DimAgentProvider()

        // Self-hosted gateways & V2EX
        case .sub2api: return Sub2APIProvider()
        case .newapi: return NewAPIProvider()
        case .litellm: return LiteLLMProvider()
        case .bifrost: return BifrostProvider()
        case .llmproxy: return LLMProxyProvider()
        case .v2ex: return V2EXProvider()

        // API Key & Hybrid subscription providers (20)
        case .qwen, .clinepass, .factory, .kilocode, .synthetic, .elevenlabs, .warp, .chutes,
             .ibmbob, .nousportal, .gitkraken, .xkiro, .amp, .codebuff, .v0, .devpass,
             .huggingface, .zenmux, .poe, .aixy:
            return APIKeySubscriptionProvider(agentID: id)

        // API Balance & router providers (13)
        case .hyper, .atlascloud, .venice, .openaiapi, .neuralwatt, .clawrouter, .deepinfra,
             .xaiapi, .vercelaigateway, .trustedrouter, .siliconflow, .siliconflowcn, .tripo:
            return APIBalanceProvider(agentID: id)

        // Direct browser-cookie HTTP API providers (17)
        case .qwencloud, .augment, .t3chat, .longcat, .zoommate, .notionai, .raycastai,
             .abacus, .zed, .sakana, .lechat, .perplexity, .manus, .replicate, .typesafe,
             .helmcode, .opendesign:
            return BrowserSessionAPIProvider(agentID: id)

        // Web Token Plan provider (Trae)
        case .trae:
            return VendorTokenPlanProvider(agentID: .trae)
        }
    }

    /// Invalidates in-memory provider caches when the user explicitly clicks Manual Refresh.
    public static func invalidateCaches(for agentID: AgentID? = nil) {
        if let id = agentID {
            switch id {
            case .antigravity:
                AntigravityProvider.invalidateCache()
            case .gemini:
                GeminiProvider.invalidateCache()
            case .codex:
                CodexProvider.invalidateCache()
            case .claude:
                ClaudeProvider.invalidateCache()
            case .cursor, .grokbot:
                CursorProvider.invalidateCache()
            case .workbuddy:
                WorkBuddyProvider.invalidateCache()
            case .kimicode:
                KimiCodeProvider.invalidateCache()
            default:
                EcosystemCacheControl.invalidate(for: id)
                GenericWebUsageProvider.invalidateCache(for: id)
            }
        } else {
            AntigravityProvider.invalidateCache()
            GeminiProvider.invalidateCache()
            CodexProvider.invalidateCache()
            ClaudeProvider.invalidateCache()
            CursorProvider.invalidateCache()
            WorkBuddyProvider.invalidateCache()
            KimiCodeProvider.invalidateCache()
            EcosystemCacheControl.invalidate(for: nil)
            GenericWebUsageProvider.invalidateCache(for: nil)
        }
    }
}
