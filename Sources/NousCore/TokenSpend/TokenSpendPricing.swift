import Foundation

// MARK: - Official Published API Model Pricing & Exact Alias Resolution

/// Per-million-token official API list rates (USD / 1M tokens).
///
/// Pricing discipline:
/// - **Exact aliases only, never fuzzy matching** — an unmatched model stays `unpriced` rather than
///   silently borrowing another model's rate.
/// - Supports Anthropic 1-hour ephemeral cache writes (`2.0x` fresh input rate vs `1.25x` 5-minute rate).
/// - Supports long-context tiered pricing (`>200K` for Anthropic/Gemini, `>272K` for OpenAI GPT-5.4).
public struct ModelAPIPricing: Codable, Sendable, Equatable {
    public struct LongContextTier: Codable, Sendable, Equatable {
        public let thresholdTokens: Int // 200_000 or 272_000
        public let inputPerMillion: Double
        public let outputPerMillion: Double
        public let cacheReadPerMillion: Double
        public let cacheWrite5mPerMillion: Double

        public init(
            thresholdTokens: Int,
            inputPerMillion: Double,
            outputPerMillion: Double,
            cacheReadPerMillion: Double,
            cacheWrite5mPerMillion: Double
        ) {
            self.thresholdTokens = thresholdTokens
            self.inputPerMillion = inputPerMillion
            self.outputPerMillion = outputPerMillion
            self.cacheReadPerMillion = cacheReadPerMillion
            self.cacheWrite5mPerMillion = cacheWrite5mPerMillion
        }
    }

    public let displayName: String
    public let inputPerMillion: Double
    public let outputPerMillion: Double
    public let cacheReadPerMillion: Double
    public let cacheWrite5mPerMillion: Double
    /// Multiplier applied to `inputPerMillion` for Anthropic 1-hour ephemeral cache writes (published 2.0x).
    public let cacheWrite1hMultiplier: Double
    public let longContextTier: LongContextTier?

    public init(
        displayName: String,
        inputPerMillion: Double,
        outputPerMillion: Double,
        cacheReadPerMillion: Double? = nil,
        cacheWrite5mPerMillion: Double? = nil,
        cacheWrite1hMultiplier: Double = 2.0,
        longContextTier: LongContextTier? = nil
    ) {
        self.displayName = displayName
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
        self.cacheReadPerMillion = cacheReadPerMillion ?? inputPerMillion
        self.cacheWrite5mPerMillion = cacheWrite5mPerMillion ?? inputPerMillion
        self.cacheWrite1hMultiplier = cacheWrite1hMultiplier
        self.longContextTier = longContextTier
    }

    /// Computes exact API-equivalent USD breakdown (and prompt cache savings) from a `TokenBreakdown`.
    public func costBreakdown(for tokens: TokenBreakdown) -> TokenCostBreakdown {
        var baseInput = tokens.input
        var baseCW = tokens.cacheWrite
        var baseCW1h = min(tokens.cacheWrite1h, tokens.cacheWrite)
        var baseCR = tokens.cacheRead
        var baseOut = tokens.output

        var result = TokenCostBreakdown()

        // Apply long-context tier to the subset of requests that crossed the model's threshold.
        if let tier = longContextTier {
            let subset: TokenBreakdown.LongContextSubset? =
                (tier.thresholdTokens >= 272_000) ? tokens.longContext272k : tokens.longContext200k
            if let sub = subset, !sub.isEmpty {
                let sIn = min(sub.input, baseInput)
                let sCW = min(sub.cacheWrite, baseCW)
                let sCW1h = min(sub.cacheWrite1h, min(sCW, baseCW1h))
                let sCR = min(sub.cacheRead, baseCR)
                let sOut = min(sub.output, baseOut)

                baseInput -= sIn
                baseCW -= sCW
                baseCW1h -= sCW1h
                baseCR -= sCR
                baseOut -= sOut

                let cw5m = max(0, sCW - sCW1h)
                let inCost = Double(sIn) * tier.inputPerMillion / 1_000_000
                let cwCost = (Double(cw5m) * tier.cacheWrite5mPerMillion
                    + Double(sCW1h) * tier.inputPerMillion * cacheWrite1hMultiplier) / 1_000_000
                let crCost = Double(sCR) * tier.cacheReadPerMillion / 1_000_000
                let outCost = Double(sOut) * tier.outputPerMillion / 1_000_000
                let savings = max(0, Double(sCR) * (tier.inputPerMillion - tier.cacheReadPerMillion) / 1_000_000)
                result = result + TokenCostBreakdown(
                    input: inCost, cacheWrite: cwCost, cacheRead: crCost, output: outCost, cacheSavings: savings
                )
            }
        }

        let cw5m = max(0, baseCW - baseCW1h)
        let inCost = Double(baseInput) * inputPerMillion / 1_000_000
        let cwCost = (Double(cw5m) * cacheWrite5mPerMillion
            + Double(baseCW1h) * inputPerMillion * cacheWrite1hMultiplier) / 1_000_000
        let crCost = Double(baseCR) * cacheReadPerMillion / 1_000_000
        let outCost = Double(baseOut) * outputPerMillion / 1_000_000
        let savings = max(0, Double(baseCR) * (inputPerMillion - cacheReadPerMillion) / 1_000_000)

        return result + TokenCostBreakdown(
            input: inCost, cacheWrite: cwCost, cacheRead: crCost, output: outCost, cacheSavings: savings
        )
    }
}

public enum TokenSpendPricing {
    /// Curated official API list prices (USD / 1M tokens) covering flagship 2025–2026 coding & reasoning models.
    public static let catalog: [String: ModelAPIPricing] = {
        let anthropicOpus45 = ModelAPIPricing(
            displayName: "Claude Opus 4.5",
            inputPerMillion: 5.0, outputPerMillion: 25.0,
            cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 10.0, outputPerMillion: 37.5, cacheReadPerMillion: 1.0, cacheWrite5mPerMillion: 12.5)
        )
        let anthropicOpus46 = ModelAPIPricing(
            displayName: "Claude Opus 4.6",
            inputPerMillion: 5.0, outputPerMillion: 25.0,
            cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 10.0, outputPerMillion: 37.5, cacheReadPerMillion: 1.0, cacheWrite5mPerMillion: 12.5)
        )
        let anthropicOpus4 = ModelAPIPricing(
            displayName: "Claude Opus 4",
            inputPerMillion: 15.0, outputPerMillion: 75.0,
            cacheReadPerMillion: 1.50, cacheWrite5mPerMillion: 18.75
        )
        let anthropicSonnet46 = ModelAPIPricing(
            displayName: "Claude Sonnet 4.6",
            inputPerMillion: 3.0, outputPerMillion: 15.0,
            cacheReadPerMillion: 0.30, cacheWrite5mPerMillion: 3.75,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 6.0, outputPerMillion: 22.5, cacheReadPerMillion: 0.60, cacheWrite5mPerMillion: 7.5)
        )
        let anthropicSonnet45 = ModelAPIPricing(
            displayName: "Claude Sonnet 4.5",
            inputPerMillion: 3.0, outputPerMillion: 15.0,
            cacheReadPerMillion: 0.30, cacheWrite5mPerMillion: 3.75,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 6.0, outputPerMillion: 22.5, cacheReadPerMillion: 0.60, cacheWrite5mPerMillion: 7.5)
        )
        let anthropicSonnet4 = ModelAPIPricing(
            displayName: "Claude Sonnet 4",
            inputPerMillion: 3.0, outputPerMillion: 15.0,
            cacheReadPerMillion: 0.30, cacheWrite5mPerMillion: 3.75,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 6.0, outputPerMillion: 22.5, cacheReadPerMillion: 0.60, cacheWrite5mPerMillion: 7.5)
        )
        let anthropicHaiku45 = ModelAPIPricing(
            displayName: "Claude Haiku 4.5",
            inputPerMillion: 1.0, outputPerMillion: 5.0,
            cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 1.25
        )
        let anthropicHaiku35 = ModelAPIPricing(
            displayName: "Claude 3.5 Haiku",
            inputPerMillion: 0.80, outputPerMillion: 4.0,
            cacheReadPerMillion: 0.08, cacheWrite5mPerMillion: 1.0
        )

        // OpenAI GPT-5 / Codex / o-series
        let gpt54 = ModelAPIPricing(
            displayName: "GPT-5.4",
            inputPerMillion: 2.50, outputPerMillion: 15.0,
            cacheReadPerMillion: 0.25, cacheWrite5mPerMillion: 2.50,
            longContextTier: .init(thresholdTokens: 272_000, inputPerMillion: 5.0, outputPerMillion: 22.5, cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 5.0)
        )
        let gpt54Pro = ModelAPIPricing(
            displayName: "GPT-5.4 Pro",
            inputPerMillion: 30.0, outputPerMillion: 180.0,
            cacheReadPerMillion: 3.0, cacheWrite5mPerMillion: 30.0
        )
        let gpt54Mini = ModelAPIPricing(
            displayName: "GPT-5.4 Mini",
            inputPerMillion: 0.75, outputPerMillion: 4.50,
            cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
        )
        let gpt54Nano = ModelAPIPricing(
            displayName: "GPT-5.4 Nano",
            inputPerMillion: 0.20, outputPerMillion: 1.25,
            cacheReadPerMillion: 0.02, cacheWrite5mPerMillion: 0.20
        )
        let gpt53Codex = ModelAPIPricing(
            displayName: "GPT-5.3 Codex",
            inputPerMillion: 1.75, outputPerMillion: 14.0,
            cacheReadPerMillion: 0.175, cacheWrite5mPerMillion: 1.75
        )
        let gpt52 = ModelAPIPricing(
            displayName: "GPT-5.2",
            inputPerMillion: 1.75, outputPerMillion: 14.0,
            cacheReadPerMillion: 0.175, cacheWrite5mPerMillion: 1.75
        )
        let gpt51 = ModelAPIPricing(
            displayName: "GPT-5.1",
            inputPerMillion: 1.25, outputPerMillion: 10.0,
            cacheReadPerMillion: 0.125, cacheWrite5mPerMillion: 1.25
        )
        let gpt5 = ModelAPIPricing(
            displayName: "GPT-5",
            inputPerMillion: 1.25, outputPerMillion: 10.0,
            cacheReadPerMillion: 0.125, cacheWrite5mPerMillion: 1.25
        )
        let gpt5Mini = ModelAPIPricing(
            displayName: "GPT-5 Mini",
            inputPerMillion: 0.25, outputPerMillion: 2.0,
            cacheReadPerMillion: 0.025, cacheWrite5mPerMillion: 0.25
        )
        let gpt5Nano = ModelAPIPricing(
            displayName: "GPT-5 Nano",
            inputPerMillion: 0.05, outputPerMillion: 0.40,
            cacheReadPerMillion: 0.005, cacheWrite5mPerMillion: 0.05
        )
        let gpt41 = ModelAPIPricing(
            displayName: "GPT-4.1",
            inputPerMillion: 2.0, outputPerMillion: 8.0,
            cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 2.0
        )
        let gpt41Mini = ModelAPIPricing(
            displayName: "GPT-4.1 Mini",
            inputPerMillion: 0.40, outputPerMillion: 1.60,
            cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 0.40
        )
        let gpt4o = ModelAPIPricing(
            displayName: "GPT-4o",
            inputPerMillion: 2.50, outputPerMillion: 10.0,
            cacheReadPerMillion: 1.25, cacheWrite5mPerMillion: 2.50
        )
        let o3 = ModelAPIPricing(
            displayName: "o3",
            inputPerMillion: 2.0, outputPerMillion: 8.0,
            cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 2.0
        )
        let o4Mini = ModelAPIPricing(
            displayName: "o4-mini",
            inputPerMillion: 1.10, outputPerMillion: 4.40,
            cacheReadPerMillion: 0.275, cacheWrite5mPerMillion: 1.10
        )

        // Google Gemini
        let gemini31Pro = ModelAPIPricing(
            displayName: "Gemini 3.1 Pro",
            inputPerMillion: 2.0, outputPerMillion: 12.0,
            cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 2.0,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 4.0, outputPerMillion: 18.0, cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 4.0)
        )
        let gemini3Pro = ModelAPIPricing(
            displayName: "Gemini 3 Pro",
            inputPerMillion: 2.0, outputPerMillion: 12.0,
            cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 2.0,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 4.0, outputPerMillion: 18.0, cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 4.0)
        )
        let gemini3Flash = ModelAPIPricing(
            displayName: "Gemini 3 Flash",
            inputPerMillion: 0.50, outputPerMillion: 3.0,
            cacheReadPerMillion: 0.05, cacheWrite5mPerMillion: 0.50
        )
        let gemini35Flash = ModelAPIPricing(
            displayName: "Gemini 3.5 Flash",
            inputPerMillion: 0.50, outputPerMillion: 3.0,
            cacheReadPerMillion: 0.05, cacheWrite5mPerMillion: 0.50
        )
        let gemini25Pro = ModelAPIPricing(
            displayName: "Gemini 2.5 Pro",
            inputPerMillion: 1.25, outputPerMillion: 10.0,
            cacheReadPerMillion: 0.125, cacheWrite5mPerMillion: 1.25,
            longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 2.50, outputPerMillion: 15.0, cacheReadPerMillion: 0.25, cacheWrite5mPerMillion: 2.50)
        )
        let gemini25Flash = ModelAPIPricing(
            displayName: "Gemini 2.5 Flash",
            inputPerMillion: 0.30, outputPerMillion: 2.50,
            cacheReadPerMillion: 0.03, cacheWrite5mPerMillion: 0.30
        )
        let gemini25FlashLite = ModelAPIPricing(
            displayName: "Gemini 2.5 Flash Lite",
            inputPerMillion: 0.10, outputPerMillion: 0.40,
            cacheReadPerMillion: 0.01, cacheWrite5mPerMillion: 0.10
        )
        let gemini20Flash = ModelAPIPricing(
            displayName: "Gemini 2.0 Flash",
            inputPerMillion: 0.10, outputPerMillion: 0.40,
            cacheReadPerMillion: 0.025, cacheWrite5mPerMillion: 0.10
        )

        // DeepSeek / Kimi / GLM / Qwen / MiniMax / xAI / Mistral / Cognition
        let deepseekChat = ModelAPIPricing(
            displayName: "DeepSeek V3",
            inputPerMillion: 0.28, outputPerMillion: 0.42,
            cacheReadPerMillion: 0.028, cacheWrite5mPerMillion: 0.28
        )
        let deepseekReasoner = ModelAPIPricing(
            displayName: "DeepSeek R1",
            inputPerMillion: 0.55, outputPerMillion: 2.19,
            cacheReadPerMillion: 0.14, cacheWrite5mPerMillion: 0.55
        )
        let kimiK25 = ModelAPIPricing(
            displayName: "Kimi K2.5",
            inputPerMillion: 0.60, outputPerMillion: 3.0,
            cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 0.60
        )
        let kimiK2 = ModelAPIPricing(
            displayName: "Kimi K2",
            inputPerMillion: 0.60, outputPerMillion: 2.50,
            cacheReadPerMillion: 0.15, cacheWrite5mPerMillion: 0.60
        )
        let glm5 = ModelAPIPricing(
            displayName: "GLM-5",
            inputPerMillion: 1.0, outputPerMillion: 3.20,
            cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 1.0
        )
        let glm47 = ModelAPIPricing(
            displayName: "GLM-4.7",
            inputPerMillion: 0.60, outputPerMillion: 2.20,
            cacheReadPerMillion: 0.11, cacheWrite5mPerMillion: 0.60
        )
        let glm46 = ModelAPIPricing(
            displayName: "GLM-4.6",
            inputPerMillion: 0.60, outputPerMillion: 2.20,
            cacheReadPerMillion: 0.11, cacheWrite5mPerMillion: 0.60
        )
        let glm45 = ModelAPIPricing(
            displayName: "GLM-4.5",
            inputPerMillion: 0.60, outputPerMillion: 2.20,
            cacheReadPerMillion: 0.11, cacheWrite5mPerMillion: 0.60
        )
        let qwen3Coder = ModelAPIPricing(
            displayName: "Qwen3 Coder",
            inputPerMillion: 0.60, outputPerMillion: 2.40,
            cacheReadPerMillion: 0.12, cacheWrite5mPerMillion: 0.60
        )
        let qwen3Max = ModelAPIPricing(
            displayName: "Qwen3 Max",
            inputPerMillion: 1.20, outputPerMillion: 6.0,
            cacheReadPerMillion: 0.24, cacheWrite5mPerMillion: 1.20
        )
        let minimaxM25 = ModelAPIPricing(
            displayName: "MiniMax M2.5",
            inputPerMillion: 0.30, outputPerMillion: 1.20,
            cacheReadPerMillion: 0.03, cacheWrite5mPerMillion: 0.375
        )
        let minimaxM2 = ModelAPIPricing(
            displayName: "MiniMax M2",
            inputPerMillion: 0.30, outputPerMillion: 1.20,
            cacheReadPerMillion: 0.03, cacheWrite5mPerMillion: 0.375
        )
        let grok4 = ModelAPIPricing(
            displayName: "Grok 4",
            inputPerMillion: 3.0, outputPerMillion: 15.0,
            cacheReadPerMillion: 0.75, cacheWrite5mPerMillion: 3.0
        )
        let grokCodeFast = ModelAPIPricing(
            displayName: "Grok Code Fast",
            inputPerMillion: 0.20, outputPerMillion: 1.50,
            cacheReadPerMillion: 0.02, cacheWrite5mPerMillion: 0.20
        )
        let mistralLarge = ModelAPIPricing(
            displayName: "Mistral Large",
            inputPerMillion: 2.0, outputPerMillion: 6.0,
            cacheReadPerMillion: 2.0, cacheWrite5mPerMillion: 2.0
        )
        let devstral = ModelAPIPricing(
            displayName: "Devstral",
            inputPerMillion: 0.40, outputPerMillion: 2.0,
            cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 0.40
        )
        let swe2 = ModelAPIPricing(
            displayName: "SWE-2",
            inputPerMillion: 3.0, outputPerMillion: 15.0,
            cacheReadPerMillion: 0.30, cacheWrite5mPerMillion: 0.0
        )
        let swe21 = ModelAPIPricing(
            displayName: "SWE-2.1",
            inputPerMillion: 2.0, outputPerMillion: 10.0,
            cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 0.0
        )

        return [
            // Anthropic
            "claude-opus-5-5": ModelAPIPricing(
                displayName: "Claude Opus 5.5",
                inputPerMillion: 4.0, outputPerMillion: 20.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 5.0,
                longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 8.0, outputPerMillion: 30.0, cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 10.0)
            ),
            "claude-opus-5.5": ModelAPIPricing(
                displayName: "Claude Opus 5.5",
                inputPerMillion: 4.0, outputPerMillion: 20.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 5.0,
                longContextTier: .init(thresholdTokens: 200_000, inputPerMillion: 8.0, outputPerMillion: 30.0, cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 10.0)
            ),
            "claude-opus-5": ModelAPIPricing(
                displayName: "Claude Opus 5",
                inputPerMillion: 5.0, outputPerMillion: 25.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25
            ),
            "claude-opus-4-8": ModelAPIPricing(
                displayName: "Claude Opus 4.8",
                inputPerMillion: 5.0, outputPerMillion: 25.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25
            ),
            "claude-opus-4.8": ModelAPIPricing(
                displayName: "Claude Opus 4.8",
                inputPerMillion: 5.0, outputPerMillion: 25.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25
            ),
            "claude-sonnet-5-5": ModelAPIPricing(
                displayName: "Claude Sonnet 5.5",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 2.50
            ),
            "claude-sonnet-5.5": ModelAPIPricing(
                displayName: "Claude Sonnet 5.5",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 2.50
            ),
            "claude-sonnet-5": ModelAPIPricing(
                displayName: "Claude Sonnet 5",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 2.50
            ),
            "claude-opus-4-6": anthropicOpus46,
            "claude-opus-4.6": anthropicOpus46,
            "claude-opus-4-5": anthropicOpus45,
            "claude-opus-4.5": anthropicOpus45,
            "claude-opus-4-1": anthropicOpus4,
            "claude-opus-4.1": anthropicOpus4,
            "claude-opus-4": anthropicOpus4,
            "claude-opus-4-0": anthropicOpus4,
            "claude-sonnet-4-6": anthropicSonnet46,
            "claude-sonnet-4.6": anthropicSonnet46,
            "claude-sonnet-4-5": anthropicSonnet45,
            "claude-sonnet-4.5": anthropicSonnet45,
            "claude-sonnet-4": anthropicSonnet4,
            "claude-sonnet-4-0": anthropicSonnet4,
            "claude-3-7-sonnet": anthropicSonnet4,
            "claude-3-5-sonnet": anthropicSonnet4,
            "claude-haiku-4-5": anthropicHaiku45,
            "claude-haiku-4.5": anthropicHaiku45,
            "claude-3-5-haiku": anthropicHaiku35,

            // OpenAI / Codex
            "gpt-6.3-astra": ModelAPIPricing(
                displayName: "GPT-6.3 Astra",
                inputPerMillion: 8.0, outputPerMillion: 40.0,
                cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 10.0
            ),
            "gpt-6.2-astra": ModelAPIPricing(
                displayName: "GPT-6.2 Astra",
                inputPerMillion: 8.0, outputPerMillion: 40.0,
                cacheReadPerMillion: 0.40, cacheWrite5mPerMillion: 10.0
            ),
            "gpt-6.2-sol": ModelAPIPricing(
                displayName: "GPT-6.2 Sol",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 2.50
            ),
            "gpt-6.1-sol": ModelAPIPricing(
                displayName: "GPT-6.1 Sol",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.10, cacheWrite5mPerMillion: 2.50
            ),
            "gpt-6.1-terra": ModelAPIPricing(
                displayName: "GPT-6.1 Terra",
                inputPerMillion: 1.0, outputPerMillion: 5.0,
                cacheReadPerMillion: 0.05, cacheWrite5mPerMillion: 1.25
            ),
            "gpt-6-astra": ModelAPIPricing(
                displayName: "GPT-6 Astra",
                inputPerMillion: 10.0, outputPerMillion: 50.0,
                cacheReadPerMillion: 1.0, cacheWrite5mPerMillion: 12.50
            ),
            "gpt-6-sol": ModelAPIPricing(
                displayName: "GPT-6 Sol",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 2.50
            ),
            "gpt-6-luna": ModelAPIPricing(
                displayName: "GPT-6 Luna",
                inputPerMillion: 0.10, outputPerMillion: 0.50,
                cacheReadPerMillion: 0.01, cacheWrite5mPerMillion: 0.125
            ),
            "gpt-5.6": ModelAPIPricing(
                displayName: "GPT-5.6",
                inputPerMillion: 5.0, outputPerMillion: 30.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25
            ),
            "gpt-5.6-sol": ModelAPIPricing(
                displayName: "GPT-5.6 Sol",
                inputPerMillion: 5.0, outputPerMillion: 30.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 6.25
            ),
            "gpt-5.6-terra": ModelAPIPricing(
                displayName: "GPT-5.6 Terra",
                inputPerMillion: 2.0, outputPerMillion: 12.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 2.50
            ),
            "gpt-5.6-luna": ModelAPIPricing(
                displayName: "GPT-5.6 Luna",
                inputPerMillion: 0.20, outputPerMillion: 1.20,
                cacheReadPerMillion: 0.02, cacheWrite5mPerMillion: 0.25
            ),
            "gpt-5.5": ModelAPIPricing(
                displayName: "GPT-5.5",
                inputPerMillion: 5.0, outputPerMillion: 30.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 5.0
            ),
            "gpt-5.5-mini": gpt54Mini,
            "gpt-5.5-pro": ModelAPIPricing(
                displayName: "GPT-5.5 Pro",
                inputPerMillion: 30.0, outputPerMillion: 180.0,
                cacheReadPerMillion: 30.0, cacheWrite5mPerMillion: 30.0
            ),
            "gpt-5.4": gpt54,
            "gpt-5.4-codex": gpt54,
            "gpt-5.4-pro": gpt54Pro,
            "gpt-5.4-mini": gpt54Mini,
            "gpt-5.4-nano": gpt54Nano,
            "gpt-5.3-codex": gpt53Codex,
            "gpt-5.3-codex-spark": gpt54Mini,
            "gpt-5.3": gpt53Codex,
            "codex-auto-review": ModelAPIPricing(
                displayName: "Codex Auto Review",
                inputPerMillion: 1.75, outputPerMillion: 14.0,
                cacheReadPerMillion: 0.175, cacheWrite5mPerMillion: 1.75
            ),
            "gpt-reserve": ModelAPIPricing(
                displayName: "GPT Reserve",
                inputPerMillion: 1.0, outputPerMillion: 5.0,
                cacheReadPerMillion: 0.05, cacheWrite5mPerMillion: 1.25
            ),
            "gpt-oss-120b": ModelAPIPricing(
                displayName: "GPT-OSS 120B",
                inputPerMillion: 0.15, outputPerMillion: 0.60,
                cacheReadPerMillion: 0.03, cacheWrite5mPerMillion: 0.15
            ),
            "gpt-5.2-codex": gpt52,
            "gpt-5.2": gpt52,
            "gpt-5.1-codex": gpt51,
            "gpt-5.1-codex-max": gpt51,
            "gpt-5.1-codex-mini": gpt5Mini,
            "gpt-5.1": gpt51,
            "gpt-5-codex": gpt5,
            "gpt-5": gpt5,
            "gpt-5-mini": gpt5Mini,
            "gpt-5-nano": gpt5Nano,
            "gpt-4.1": gpt41,
            "gpt-4.1-mini": gpt41Mini,
            "gpt-4o": gpt4o,
            "o3": o3,
            "o4-mini": o4Mini,
            "codex-mini-latest": o4Mini,

            // Google Gemini & Antigravity internal aliases
            // Offline copy of the gemini-helium entry in the models.dev catalog.
            "gemini-helium": ModelAPIPricing(
                displayName: "Gemini Helium",
                inputPerMillion: 1.50, outputPerMillion: 7.50,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 1.50
            ),
            "gemini-4-carbon": ModelAPIPricing(
                displayName: "Gemini 4 Carbon",
                inputPerMillion: 4.0, outputPerMillion: 20.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 4.0
            ),
            "gemini-4-argon": ModelAPIPricing(
                displayName: "Gemini 4 Argon",
                inputPerMillion: 4.0, outputPerMillion: 20.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 4.0
            ),
            "gemini-pro-orchestrator-argon": ModelAPIPricing(
                displayName: "Gemini 4 Argon",
                inputPerMillion: 4.0, outputPerMillion: 20.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 4.0
            ),
            "gemini-pro-orchestrator-carbon": ModelAPIPricing(
                displayName: "Gemini 4 Carbon",
                inputPerMillion: 4.0, outputPerMillion: 20.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 4.0
            ),
            "gemini-4-neon": ModelAPIPricing(
                displayName: "Gemini 4 Neon",
                inputPerMillion: 3.0, outputPerMillion: 15.0,
                cacheReadPerMillion: 0.15, cacheWrite5mPerMillion: 3.0
            ),
            "gemini-pro-orchestrator-neon": ModelAPIPricing(
                displayName: "Gemini 4 Neon",
                inputPerMillion: 3.0, outputPerMillion: 15.0,
                cacheReadPerMillion: 0.15, cacheWrite5mPerMillion: 3.0
            ),
            "gemini-4-hydrogen": ModelAPIPricing(
                displayName: "Gemini 4 Hydrogen",
                inputPerMillion: 1.50, outputPerMillion: 7.50,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 1.50
            ),
            "gemini-pro-orchestrator": ModelAPIPricing(
                displayName: "Gemini 4 Hydrogen",
                inputPerMillion: 1.50, outputPerMillion: 7.50,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 1.50
            ),
            "gemini-3.8-flash": ModelAPIPricing(
                displayName: "Gemini 3.8 Flash",
                inputPerMillion: 0.75, outputPerMillion: 3.75,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
            ),
            "gemini-3.8-flash-n": ModelAPIPricing(
                displayName: "Gemini 3.8 Flash",
                inputPerMillion: 0.75, outputPerMillion: 3.75,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
            ),
            "gemini-3.8-flash-b": ModelAPIPricing(
                displayName: "Gemini 3.8 Flash",
                inputPerMillion: 0.75, outputPerMillion: 3.75,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
            ),
            "gemini-flash-worker-agy": ModelAPIPricing(
                displayName: "Gemini 3.8 Flash",
                inputPerMillion: 0.75, outputPerMillion: 3.75,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
            ),
            "gemini-3.7-flash": ModelAPIPricing(
                displayName: "Gemini 3.7 Flash",
                inputPerMillion: 0.75, outputPerMillion: 3.75,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
            ),
            "gemini-3.6-flash": ModelAPIPricing(
                displayName: "Gemini 3.6 Flash",
                inputPerMillion: 0.75, outputPerMillion: 3.75,
                cacheReadPerMillion: 0.075, cacheWrite5mPerMillion: 0.75
            ),
            "gemini-3.5-pro": gemini31Pro,
            "gemini-3.5-flash": gemini35Flash,
            "gemini-3.5-flash-n": gemini35Flash,
            "gemini-3.5-flash-b": gemini35Flash,
            "gemini-3.5-flash-control": gemini35Flash,
            "gemini-3.5-flash-xpe": gemini35Flash,
            "gemini-3.1-pro": gemini31Pro,
            "gemini-3.1-pro-preview": gemini31Pro,
            "gemini-3-pro": gemini3Pro,
            "gemini-3-pro-preview": gemini3Pro,
            "gemini-3-flash": gemini3Flash,
            "gemini-3-flash-b": gemini3Flash,
            "gemini-3-flash-n": gemini3Flash,
            "gemini-3-flash-preview": gemini3Flash,
            "gemini-2.5-pro": gemini25Pro,
            "gemini-2.5-pro-preview": gemini25Pro,
            "gemini-2.5-pro-exp": gemini25Pro,
            "gemini-2.5-flash": gemini25Flash,
            "gemini-2.5-flash-preview": gemini25Flash,
            "gemini-2.5-flash-lite": gemini25FlashLite,
            "gemini-2.0-flash": gemini20Flash,
            "gemini-2.0-flash-exp": gemini20Flash,

            // DeepSeek
            "deepseek-v4-pro": ModelAPIPricing(
                displayName: "DeepSeek V4 Pro",
                inputPerMillion: 0.66, outputPerMillion: 1.98,
                cacheReadPerMillion: 0.022, cacheWrite5mPerMillion: 0.66
            ),
            "deepseek-v4-1-flash": ModelAPIPricing(
                displayName: "DeepSeek V4.1 Flash",
                inputPerMillion: 0.30, outputPerMillion: 1.20,
                cacheReadPerMillion: 0.007, cacheWrite5mPerMillion: 0.30
            ),
            "deepseek-v4.1-flash": ModelAPIPricing(
                displayName: "DeepSeek V4.1 Flash",
                inputPerMillion: 0.30, outputPerMillion: 1.20,
                cacheReadPerMillion: 0.007, cacheWrite5mPerMillion: 0.30
            ),
            "deepseek-v4-flash": ModelAPIPricing(
                displayName: "DeepSeek V4 Flash",
                inputPerMillion: 0.15, outputPerMillion: 0.60,
                cacheReadPerMillion: 0.003, cacheWrite5mPerMillion: 0.15
            ),
            "deepseek-v4-flash-vision-exp": ModelAPIPricing(
                displayName: "DeepSeek V4 Flash Vision",
                inputPerMillion: 0.15, outputPerMillion: 0.60,
                cacheReadPerMillion: 0.003, cacheWrite5mPerMillion: 0.15
            ),
            "deepseek-flash": ModelAPIPricing(
                displayName: "DeepSeek Flash",
                inputPerMillion: 0.15, outputPerMillion: 0.60,
                cacheReadPerMillion: 0.003, cacheWrite5mPerMillion: 0.15
            ),
            "deepseek-chat": deepseekChat,
            "deepseek-v3": deepseekChat,
            "deepseek-v3.2": deepseekChat,
            "deepseek-v3.1": deepseekChat,
            "deepseek-reasoner": deepseekReasoner,
            "deepseek-r1": deepseekReasoner,

            // Moonshot Kimi
            "kimi-k3.1-pro": ModelAPIPricing(
                displayName: "Kimi K3.1 Pro",
                inputPerMillion: 2.0, outputPerMillion: 10.0,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 2.0
            ),
            "kimi-k3": ModelAPIPricing(
                displayName: "Kimi K3",
                inputPerMillion: 3.0, outputPerMillion: 15.0,
                cacheReadPerMillion: 0.30, cacheWrite5mPerMillion: 3.0
            ),
            "kimi-k2.7-code": ModelAPIPricing(
                displayName: "Kimi K2.7 Code",
                inputPerMillion: 0.95, outputPerMillion: 4.0,
                cacheReadPerMillion: 0.19, cacheWrite5mPerMillion: 0.95
            ),
            "kimi-k2.6": ModelAPIPricing(
                displayName: "Kimi K2.6",
                inputPerMillion: 0.95, outputPerMillion: 4.0,
                cacheReadPerMillion: 0.16, cacheWrite5mPerMillion: 0.95
            ),
            "kimi-k2.5": kimiK25,
            "kimi-k2": kimiK2,
            "kimi-k2-thinking": kimiK2,
            "kimi-k2-turbo-preview": kimiK2,

            // Zhipu GLM
            "glm-5.4": ModelAPIPricing(
                displayName: "GLM-5.4",
                inputPerMillion: 1.19516, outputPerMillion: 4.18306,
                cacheReadPerMillion: 0.29879, cacheWrite5mPerMillion: 1.19516
            ),
            "glm-5.3": ModelAPIPricing(
                displayName: "GLM-5.3",
                inputPerMillion: 1.19516, outputPerMillion: 4.18306,
                cacheReadPerMillion: 0.29879, cacheWrite5mPerMillion: 1.19516
            ),
            "glm-5.3-flash": ModelAPIPricing(
                displayName: "GLM-5.3 Flash",
                inputPerMillion: 0.11952, outputPerMillion: 0.41831,
                cacheReadPerMillion: 0.03436, cacheWrite5mPerMillion: 0.11952
            ),
            "glm-5.2": ModelAPIPricing(
                displayName: "GLM-5.2",
                inputPerMillion: 1.19516, outputPerMillion: 4.18306,
                cacheReadPerMillion: 0.29879, cacheWrite5mPerMillion: 1.19516
            ),
            "glm-5.1": ModelAPIPricing(
                displayName: "GLM-5.1",
                inputPerMillion: 0.89637, outputPerMillion: 3.58548,
                cacheReadPerMillion: 0.19421, cacheWrite5mPerMillion: 0.89637
            ),
            "glm-5": glm5,
            "glm-5.0": glm5,
            "glm-4.7": glm47,
            "glm-4.6": glm46,
            "glm-4.5": glm45,
            "glm-4.5-air": glm45,

            // Qwen
            "qwen3-coder-plus": qwen3Coder,
            "qwen3-coder": qwen3Coder,
            "qwen3-coder-480b-a35b-instruct": qwen3Coder,
            "qwen3-max": qwen3Max,
            "qwen-max": qwen3Max,

            // MiniMax
            "minimax-m4": ModelAPIPricing(
                displayName: "MiniMax M4",
                inputPerMillion: 0.80, outputPerMillion: 3.10,
                cacheReadPerMillion: 0.05, cacheWrite5mPerMillion: 0.80
            ),
            "minimax-m3": ModelAPIPricing(
                displayName: "MiniMax M3",
                inputPerMillion: 0.30, outputPerMillion: 1.20,
                cacheReadPerMillion: 0.06, cacheWrite5mPerMillion: 0.30
            ),
            "minimax-m3.1-flash": ModelAPIPricing(
                displayName: "MiniMax M3.1 Flash",
                inputPerMillion: 0.15, outputPerMillion: 0.60,
                cacheReadPerMillion: 0.015, cacheWrite5mPerMillion: 0.15
            ),
            "minimax-m2.5": minimaxM25,
            "minimax-m2.1": minimaxM25,
            "minimax-m2": minimaxM2,
            "minimax-m2.5-highspeed": minimaxM25,

            // Xiaomi MiMo & Tencent Hunyuan
            "mimo-v2.6-pro": ModelAPIPricing(
                displayName: "MiMo V2.6 Pro",
                inputPerMillion: 0.435, outputPerMillion: 0.87,
                cacheReadPerMillion: 0.0036, cacheWrite5mPerMillion: 0.435
            ),
            "mimo-v2.5-pro": ModelAPIPricing(
                displayName: "MiMo V2.5 Pro",
                inputPerMillion: 0.435, outputPerMillion: 0.87,
                cacheReadPerMillion: 0.0036, cacheWrite5mPerMillion: 0.435
            ),
            "mimo-v2.6-flash": ModelAPIPricing(
                displayName: "MiMo V2.6 Flash",
                inputPerMillion: 0.14, outputPerMillion: 0.28,
                cacheReadPerMillion: 0.0028, cacheWrite5mPerMillion: 0.14
            ),
            "mimo-v2.5-flash": ModelAPIPricing(
                displayName: "MiMo V2.5 Flash",
                inputPerMillion: 0.14, outputPerMillion: 0.28,
                cacheReadPerMillion: 0.0028, cacheWrite5mPerMillion: 0.14
            ),
            "hy4": ModelAPIPricing(
                displayName: "Hunyuan 4",
                inputPerMillion: 0.55, outputPerMillion: 2.20,
                cacheReadPerMillion: 0.055, cacheWrite5mPerMillion: 0.55
            ),
            "hy4-flash": ModelAPIPricing(
                displayName: "Hunyuan 4 Flash",
                inputPerMillion: 0.11, outputPerMillion: 0.44,
                cacheReadPerMillion: 0.011, cacheWrite5mPerMillion: 0.11
            ),
            "hy3": ModelAPIPricing(
                displayName: "Hunyuan 3",
                inputPerMillion: 0.55, outputPerMillion: 2.20,
                cacheReadPerMillion: 0.055, cacheWrite5mPerMillion: 0.55
            ),

            // xAI Grok
            "grok-4.7": ModelAPIPricing(
                displayName: "Grok 4.7",
                inputPerMillion: 2.0, outputPerMillion: 6.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 2.0
            ),
            "grok-4.6": ModelAPIPricing(
                displayName: "Grok 4.6",
                inputPerMillion: 2.0, outputPerMillion: 6.0,
                cacheReadPerMillion: 0.50, cacheWrite5mPerMillion: 2.0
            ),
            "grok-4.5": ModelAPIPricing(
                displayName: "Grok 4.5",
                inputPerMillion: 2.0, outputPerMillion: 6.0,
                cacheReadPerMillion: 0.30, cacheWrite5mPerMillion: 2.0
            ),
            "grok-4.20": ModelAPIPricing(
                displayName: "Grok 4.20",
                inputPerMillion: 1.25, outputPerMillion: 2.50,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 1.25
            ),
            "grok-4.20-reasoning": ModelAPIPricing(
                displayName: "Grok 4.20 (Reasoning)",
                inputPerMillion: 1.25, outputPerMillion: 2.50,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 1.25
            ),
            "grok-4.20-non-reasoning": ModelAPIPricing(
                displayName: "Grok 4.20",
                inputPerMillion: 1.25, outputPerMillion: 2.50,
                cacheReadPerMillion: 0.20, cacheWrite5mPerMillion: 1.25
            ),
            "grok-4": grok4,
            "grok-4-0709": grok4,
            "grok-code-fast-1": grokCodeFast,

            // Mistral
            "mistral-large-latest": mistralLarge,
            "mistral-large": mistralLarge,
            "devstral-medium": devstral,
            "devstral-small": devstral,

            // Cognition SWE
            "swe-2": swe2,
            "swe-2.1": swe21,
        ]
    }()

    /// Resolves a raw model identifier using strict deterministic normalization rules (no fuzzy guessing).
    public static func resolve(_ rawModel: String, extraCatalog: [String: ModelAPIPricing] = [:]) -> (canonicalKey: String, pricing: ModelAPIPricing)? {
        let cleaned = normalizeModelID(rawModel)
        guard !cleaned.isEmpty else { return nil }

        for candidate in candidateKeys(for: cleaned) {
            let liveHit = extraCatalog[candidate]
            let curatedHit = catalog[candidate]

            if let live = liveHit {
                // Never let a `$0 / $0` placeholder from live feed overwrite a non-zero curated official rate;
                // and preserve curated `longContextTier` when live feed omits tier metadata.
                if let curated = curatedHit {
                    if live.inputPerMillion <= 0 && live.outputPerMillion <= 0 && (curated.inputPerMillion > 0 || curated.outputPerMillion > 0) {
                        return (candidate, curated)
                    }
                    if live.longContextTier == nil, let curatedTier = curated.longContextTier {
                        let merged = ModelAPIPricing(
                            displayName: live.displayName,
                            inputPerMillion: live.inputPerMillion,
                            outputPerMillion: live.outputPerMillion,
                            cacheReadPerMillion: live.cacheReadPerMillion,
                            cacheWrite5mPerMillion: live.cacheWrite5mPerMillion,
                            cacheWrite1hMultiplier: live.cacheWrite1hMultiplier,
                            longContextTier: curatedTier
                        )
                        return (candidate, merged)
                    }
                }
                return (candidate, live)
            }
            if let curated = curatedHit { return (candidate, curated) }
        }
        return nil
    }

    public static func normalizeModelID(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty { return "" }
        // Strip trailing reasoning-effort / tier slash qualifiers BEFORE dropping leading provider prefixes
        // so `gpt-5.4/xhigh` or `openai/gpt-5.4/high` becomes `gpt-5.4` instead of `xhigh`!
        if let range = s.range(
            of: #"/(?:extra-low|xhigh|high|medium|low|minimal|max|fast|thinking|reasoning|default|auto|free)$"#,
            options: .regularExpression
        ) {
            s = String(s[..<range.lowerBound])
        }
        // Drop provider prefix (`anthropic/claude-sonnet-4-6`, `openai/gpt-5.4`, `openrouter/google/...`)
        while let slash = s.firstIndex(of: "/") {
            s = String(s[s.index(after: slash)...])
        }
        // Drop Bedrock regional prefixes (`us.anthropic.`, `eu.anthropic.`, `apac.anthropic.`, `au.anthropic.`, `global.anthropic.`, `anthropic.`)
        if let range = s.range(of: #"^(?:[a-z0-9-]+\.)?anthropic\."#, options: .regularExpression) {
            s = String(s[range.upperBound...])
        }
        // Drop Vertex AI `@YYYYMMDD` version suffix (e.g. `claude-opus-4-6@20260205`)
        if let at = s.firstIndex(of: "@") {
            s = String(s[..<at])
        }
        // Drop `:free`, `:thinking`, `[1m]` suffixes
        if let bracket = s.firstIndex(of: "[") {
            s = String(s[..<bracket])
        }
        if let colon = s.firstIndex(of: ":") {
            s = String(s[..<colon])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func candidateKeys(for normalized: String) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        func push(_ k: String) {
            let trimmed = k.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            out.append(trimmed)
        }

        push(normalized)

        // Strip known effort/thinking/build/tiered/free suffixes
        let suffixes = [
            "-extra-low", "-xhigh", "-high", "-medium", "-low", "-minimal",
            "-thinking", "-reasoning", "-tiered", "-fast", "-build", "-free", "-1m", "-latest", "-v1"
        ]
        var stripped = normalized
        var changed = true
        while changed {
            changed = false
            for suf in suffixes where stripped.hasSuffix(suf) && stripped.count > suf.count + 2 {
                stripped = String(stripped.dropLast(suf.count))
                push(stripped)
                changed = true
            }
        }

        // Exact Antigravity log IDs only. Prefer an explicit SKU from the live
        // catalog, then estimate using the corresponding catalog family.
        switch stripped {
        case "gemini-4-carbon-ultra-a": push("gemini-4-carbon")
        case "gemini-4-helium": push("gemini-helium")
        default: break
        }

        // Strip trailing date stamps:
        // MUST check full `-YYYY-MM-DD` BEFORE `-MM-DD` so OpenAI snapshots like `gpt-5.4-2026-03-05`
        // become `gpt-5.4` instead of corrupting into `gpt-5.4-2026`!
        for base in out {
            if let range = base.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) {
                push(String(base[..<range.lowerBound]))
            }
            if let range = base.range(of: #"-\d{8}$"#, options: .regularExpression) {
                push(String(base[..<range.lowerBound]))
            }
            if let range = base.range(of: #"-preview-\d{2}-\d{2}$"#, options: .regularExpression) {
                push(String(base[..<range.lowerBound]) + "-preview")
                push(String(base[..<range.lowerBound]))
            }
            if base.range(of: #"-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) == nil,
               let range = base.range(of: #"-\d{2}-\d{2}$"#, options: .regularExpression) {
                push(String(base[..<range.lowerBound]))
            }
        }

        // Convert digit-dash-digit (`gpt-5-4` -> `gpt-5.4`) AND digit-dot-digit (`deepseek-v4.1-flash` -> `deepseek-v4-1-flash`)
        for base in out {
            let dotted = base.replacingOccurrences(
                of: #"(?<=\d)-(?=\d)"#,
                with: ".",
                options: .regularExpression
            )
            push(dotted)
            let dashed = base.replacingOccurrences(
                of: #"(?<=\d)\.(?=\d)"#,
                with: "-",
                options: .regularExpression
            )
            push(dashed)
            // Also try stripping `-preview`
            if dotted.hasSuffix("-preview") {
                push(String(dotted.dropLast("-preview".count)))
            }
        }

        return out
    }

    /// Clean human-readable label for a model ID (uses pricing displayName when known).
    public static func displayName(for rawModel: String, extraCatalog: [String: ModelAPIPricing] = [:]) -> String {
        if let hit = resolve(rawModel, extraCatalog: extraCatalog) {
            return hit.pricing.displayName
        }
        let norm = normalizeModelID(rawModel)
        return norm.isEmpty ? "Unknown Model" : norm
    }
}

/// Live `models.dev/api.json` official price list cache (24h TTL on disk, first-party priority, offline-safe).
public actor TokenSpendPricingCatalog {
    public static let shared = TokenSpendPricingCatalog()

    private struct DiskCache: Codable {
        let fetchedAt: Date
        let prices: [String: ModelAPIPricing]
    }

    /// Authoritative first-party provider order (resellers excluded so official list prices always win).
    public static let firstPartyProviders: [String] = [
        "anthropic", "openai", "xai", "moonshotai", "zhipuai", "minimax",
        "deepseek", "google", "xiaomi", "alibaba", "mistral", "meta"
    ]

    private static let sourceURL = URL(string: "https://models.dev/api.json")!
    private static let ttlSeconds: TimeInterval = 24 * 3600

    private var memoryCache: DiskCache?
    private var lastFailureAt: Date?
    private var inFlightFetch: Task<[String: ModelAPIPricing]?, Never>?

    public static func cacheFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AgentGauge/model-prices-v2.json")
    }

    /// Reads the last saved `models.dev` catalog from disk (call off `@MainActor`).
    public static func loadCachedPricesSync() -> [String: ModelAPIPricing] {
        readDiskCache()?.prices ?? [:]
    }

    public func loadPrices(forceRefresh: Bool = false) async -> [String: ModelAPIPricing] {
        let now = Date()
        if !forceRefresh, let mem = memoryCache, now.timeIntervalSince(mem.fetchedAt) < Self.ttlSeconds {
            return mem.prices
        }
        if !forceRefresh && memoryCache == nil {
            if let disk = Self.readDiskCache() {
                memoryCache = disk
                // Migrate the previous world-readable cache once, without
                // changing its freshness or following a link at the destination.
                if let attrs = try? FileManager.default.attributesOfItem(atPath: Self.cacheFileURL().path),
                   attrs[.type] as? FileAttributeType == .typeRegular,
                   let mode = attrs[.posixPermissions] as? Int, mode != 0o600 {
                    Self.writeDiskCache(disk)
                }
                if now.timeIntervalSince(disk.fetchedAt) < Self.ttlSeconds {
                    return disk.prices
                }
            }
        }
        if !forceRefresh, let lastFail = lastFailureAt, now.timeIntervalSince(lastFail) < 300 {
            return memoryCache?.prices ?? [:]
        }

        // Reuse one non-cancellable in-flight network task so cancelling a caller's UI task
        // never aborts the shared fetch or poisons the 5-minute failure cooldown.
        let task: Task<[String: ModelAPIPricing]?, Never>
        if let existing = inFlightFetch {
            task = existing
        } else {
            let created = Task.detached(priority: .utility) {
                await Self.fetchFromModelsDev()
            }
            inFlightFetch = created
            task = created
        }

        let fetched = await task.value
        if inFlightFetch == task {
            inFlightFetch = nil
        }

        if let fetched {
            let snap = DiskCache(fetchedAt: Date(), prices: fetched)
            memoryCache = snap
            lastFailureAt = nil
            Self.writeDiskCache(snap)
            return fetched
        } else {
            lastFailureAt = Date()
            return memoryCache?.prices ?? [:]
        }
    }

    public static func parseModelsDevJSON(_ data: Data) -> [String: ModelAPIPricing]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var out: [String: ModelAPIPricing] = [:]

        func dbl(_ raw: Any?) -> Double? {
            if let d = raw as? Double, d.isFinite { return d }
            if let i = raw as? Int { return Double(i) }
            if let n = raw as? NSNumber { return n.doubleValue }
            return nil
        }

        func parseTier(_ cost: [String: Any]) -> ModelAPIPricing.LongContextTier? {
            if let tiers = cost["tiers"] as? [[String: Any]] {
                for entry in tiers {
                    guard let shape = entry["tier"] as? [String: Any],
                          (shape["type"] as? String) == "context",
                          let rawSize = (shape["size"] as? Int) ?? (shape["size"] as? NSNumber)?.intValue,
                          rawSize >= 128_000,
                          let inp = dbl(entry["input"]),
                          let outp = dbl(entry["output"]) else { continue }
                    let threshold = (rawSize - 1) % 1000 == 0 ? (rawSize - 1) : rawSize
                    return ModelAPIPricing.LongContextTier(
                        thresholdTokens: threshold,
                        inputPerMillion: inp,
                        outputPerMillion: outp,
                        cacheReadPerMillion: dbl(entry["cache_read"]) ?? inp,
                        cacheWrite5mPerMillion: dbl(entry["cache_write"]) ?? inp
                    )
                }
            }
            if let over = cost["context_over_200k"] as? [String: Any],
               let inp = dbl(over["input"]),
               let outp = dbl(over["output"]) {
                return ModelAPIPricing.LongContextTier(
                    thresholdTokens: 200_000,
                    inputPerMillion: inp,
                    outputPerMillion: outp,
                    cacheReadPerMillion: dbl(over["cache_read"]) ?? inp,
                    cacheWrite5mPerMillion: dbl(over["cache_write"]) ?? inp
                )
            }
            return nil
        }

        for provider in firstPartyProviders {
            guard let pObj = root[provider] as? [String: Any],
                  let models = pObj["models"] as? [String: Any] else { continue }
            for (rawID, rawVal) in models {
                let key = TokenSpendPricing.normalizeModelID(rawID)
                guard !key.isEmpty, out[key] == nil,
                      let mObj = rawVal as? [String: Any],
                      let cost = mObj["cost"] as? [String: Any],
                      let inp = dbl(cost["input"]),
                      let outp = dbl(cost["output"]) else { continue }
                let name = (mObj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let pricing = ModelAPIPricing(
                    displayName: (name?.isEmpty == false) ? name! : key,
                    inputPerMillion: inp,
                    outputPerMillion: outp,
                    cacheReadPerMillion: dbl(cost["cache_read"]),
                    cacheWrite5mPerMillion: dbl(cost["cache_write"]),
                    longContextTier: parseTier(cost)
                )
                out[key] = pricing
                // Also register dateless alias for mid-dated first-party snapshots like `grok-4.20-0309-reasoning`
                let dateless = key.replacingOccurrences(
                    of: #"-(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?=-|$)"#,
                    with: "",
                    options: .regularExpression
                )
                if dateless != key, !dateless.isEmpty, out[dateless] == nil {
                    out[dateless] = pricing
                }
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func fetchFromModelsDev() async -> [String: ModelAPIPricing]? {
        var req = URLRequest(url: sourceURL)
        req.timeoutInterval = 12.0
        let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
        req.setValue("AgentGauge/\(ver)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await ProviderHTTPClient.noRedirectSession.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }
        return parseModelsDevJSON(data)
    }

    private static func readDiskCache() -> DiskCache? {
        guard let data = try? Data(contentsOf: cacheFileURL()) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(DiskCache.self, from: data)
    }

    private static func writeDiskCache(_ cache: DiskCache) {
        let url = cacheFileURL()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(cache) {
            TokenSpendDisk.write(data, to: url)
        }
    }
}
