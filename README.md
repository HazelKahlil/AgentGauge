<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Website/assets/icons/nous-dark.png" />
    <img src="Website/assets/icons/nous.png" width="116" height="116" alt="Nous Icon" />
  </picture>
  <h1>Nous</h1>
  <p>
    <strong>Your AI quota, as clear as water.</strong><br />
    Turns every AI app and coding agent in your Mac's Dock into a living Metal liquid gauge — with 120Hz hover cards and a unified menu bar dashboard.
  </p>

  <p>
    <a href="https://usage.komorebi.date/#changelog"><img src="https://img.shields.io/badge/release-v3.1.2-141413?style=flat-square" alt="Release v3.1.2" /></a>
    <img src="https://img.shields.io/badge/platform-macOS%2026%20Tahoe%2B-3d3c39?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 Tahoe+" />
    <img src="https://img.shields.io/badge/engine-Swift%206%20%C2%B7%20Metal-587ba3?style=flat-square" alt="Swift 6 + Metal" />
    <img src="https://img.shields.io/badge/supported-90%20AI%20Services%20%26%20Gateways-478577?style=flat-square" alt="90 AI Services & Gateways" />
    <a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-77756f?style=flat-square" alt="MIT License" /></a>
  </p>

  <p>
    <strong>English</strong> · <a href="./README.zh-CN.md">简体中文</a> · <a href="https://usage.komorebi.date">Official Website</a> · <a href="https://usage.komorebi.date/#changelog">Changelog</a> · <a href="https://github.com/HazelKahlil/AgentGauge/releases/latest">Releases</a>
  </p>

  <br />
  <a href="https://usage.komorebi.date">
    <img src="docs/assets/hero-dock.jpg" width="100%" alt="Nous live Dock liquid gauge and gliding hover card on macOS" />
  </a>
</div>

<br />

## Why Nous?

Stop opening five different apps and settings pages just to discover you are out of credits mid-session. **Nous** places your remaining quota right where your eyes already rest — **the macOS Dock and the menu bar**.

Hover any AI app in your Dock and its icon comes alive as a 16-bit half-float Metal water surface: waves sway with cursor inertia, micro-bubbles refract underneath, the percentage badge cuts its own optical contrast across the waterline, and a native Liquid Glass card glides smoothly alongside your pointer with per-model windows, subscription tier, and reset countdowns. Move your cursor away, and AgentGauge goes completely still (`0%` idle CPU/GPU).

---

## Visual Overview

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/hero-dock.jpg" width="100%" alt="120Hz Hover Quota Cards" />
      <p><strong>120Hz Gliding Hover Cards</strong><br />Plan tier badge, primary window, weekly quota, and per-model bars in one native Liquid Glass card. Progress bars automatically shift to amber below <code>30%</code> and red below <code>15%</code>.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/menubar-dashboard.jpg" width="100%" alt="Unified Menu Bar Dashboard" />
      <p><strong>Unified Menu Bar Dashboard</strong><br />Click the wave icon in your menu bar to inspect every monitored app on the left and its full model breakdown on the right. Sweep vertically to switch apps instantaneously.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/liquid-styles.jpg" width="100%" alt="11 Curated Optical Liquid Styles" />
      <p><strong>11 Curated Styles · Unified Optical Water</strong><br />Top-timer scrims, dynamic polarity-split numerals, camera aperture sweeps, pixel LED matrices, Braun arc needles, and low-water dodge — all sharing signature refracting bubble water.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/apps-matrix.jpg" width="100%" alt="90 Supported AI Services, Models & Gateways" />
      <p><strong>90 AI Services &amp; Self-Hosted Gateways</strong><br />37 coding agents &amp; AI IDEs, 34 foundation-model subscriptions, and 19 API balance &amp; self-hosted gateway providers — plus 44 official status feeds, burn-rate forecasting, redacted diagnostics, and <code>--json</code> CLI output.</p>
    </td>
  </tr>
</table>

---

## What's New in v3.1.2 (See [CHANGELOG.md](./CHANGELOG.md))

**Account switching and Token Spend.** Nous keeps Codex history separate from the current login and clears the previous total when you switch accounts. Today’s usage rolls over at local midnight. Renamed copies of a session count once, and Pi refreshes faster as logs grow. Late browser callbacks can no longer overwrite a new sign-in.

<details>
<summary>Earlier releases</summary>

**v3.1.1**

**10 languages & animated Country Language Menu.** Both the macOS app and official website now support Simplified Chinese, English, Japanese, German, Spanish, French, Portuguese, Turkish, Arabic (with RTL prose), and Hindi. Open the language card from the Settings footer pill or **General → Interface & Runtime → Language** to expand the 7-row language reel, watch each country's 2-second layered diorama rise above the divider, and see menu and top navigation labels turn letter by letter.

**v3.0.2**

**Upgrades from AgentGauge now show Nous in the Dock and Finder.** The app renames itself in Applications when idle and reopens with your accounts, usage history, balances and icon choice intact. The JSON command follows the installed app.

**v3.0.1**

**Your Dock icon returns when you open Settings after an update.** Opening Token Spend or a sign-in window also restores it. Select the same design again to refresh it.

- **Screenshot privacy.** Email addresses stay visible during normal use. When Nous detects a system screenshot, it temporarily shows changing codes in the menu bar, Dock cards, Settings and Token Spend. Addresses return when you finish or cancel. Instant screenshots and some third-party tools may capture the screen before masking takes effect. Check the image before sharing.
- **Four Christmas designs in one row.** Find the three new designs in General → Dock Icon. If you haven’t pinned a design, the icon follows the release default.

**v3.0.0**

**AgentGauge is now Nous.** Look for the lyre on your Mac. Upgrade in place to keep your monitored apps, accounts, usage history, balances and preferences.

- **Read plans at a glance.** Plan badges line up in Overview. In the menu bar, app names and accounts have separate lines so long addresses leave room for tiers and multipliers.
- **Navigate across the top.** Overview, Appearance, Token Spend, Alerts and General now sit above the content. Switch to the sidebar in General. Nous remembers your choice.
- **Choose a Dock icon.** Click the icon name in General to see 23 designs. This release defaults to the Christmas edition. A personal pick stays in place across updates.
- **Follow the numbers.** Click the menu bar icon to open or close the panel. Quota, spend and date range changes now transition in place.
- **Update on your schedule.** With automatic checks enabled, a small card in Overview reminds you about an available update after three days, at most once a week per release.

- **Multi-Account Switch Preservation, Official Codex Reconciliation, 100% Cost Coverage & Ultra-Fast `O(1)` Engine (`v2.2.1`)**: Instant `< 0.05 ms` local account-switch recognition across ChatGPT / Codex, Antigravity, Claude Code, Gemini CLI, Grok, and WorkBuddy (retaining previous accounts' cumulative spend & paid tiers permanently while tracking newly switched unused accounts), official Codex profile daily-usage reconciliation to the exact token, 100% model & historical spend pricing across all 16 clients (Codex, Hermes `cache_read_tokens`, Grok, Kimi `config.toml`, Antigravity internal aliases, WorkBuddy `MiMo` / `Hunyuan`) with side-by-side token + cost readouts per account, plus `0.001 ms` `O(1)` memoized span switching, zero-spinner startup hydration, `35 ms` pure POSIX `opendir/readdir` warm scans, zero-allocation global mouse monitoring, and `0600` ledger permissions.
- **60 Curated Vector Menu Bar Icons, Side-Expanding AppKit Switcher, Zero-Lag Rendering & Unmistakable Updates (`v2.2.0`)**: Ships 60 curated lightweight monochrome SVG menu bar icons (plus the Default Liquid Vessel, arbitrary custom icon import, and live `Small / Standard / Large` scaling), a pure AppKit right-click visual switcher (`6×2` quick grid + live scale bar + side-expanding `8×8` zero-scroll submenu with single-click live preview & double-click close) paired with a unified trailing Settings popover, a native top-left macOS `AgentGauge` menu + clickable version pill + prominent update banners & coral status-bar dot, and zero-lag post-mutation switching (`< 0.2ms` repaint) with `@2x` pre-tinted `CGImage` dirty-rect blitting (`< 0.1ms` hover, 3.1× faster full redraw).
- **Multi-Account Persistent Spend Ledger, WAL Recovery, 90/90 Brand Icons & Cmd+V Paste Fix (`v2.1.0`)**: Recovers rotated Codex SQLite history (`state_5.sqlite` + backups, zero double-counting) and closed WAL-mode Antigravity IDE/CLI databases (`immutable=1` URI), adds **WorkBuddy** & **Grok CLI / Build** readers (16 client families), tracks and classifies multiple accounts permanently across account switches with a new `This Year (今年)` span, completes all 90/90 high-res model brand icons, fixes macOS `⌘V` paste everywhere with one-click Paste, adds curated 2026 flagship model pricing, accelerates DeepSeek direct-API probing & parallel scanning, and integrates Grok Build v3.33+ Keychain decryption, native `Gemini.app` Usage reading, and Codex CLI stale-symlink recovery.
- **Local Token Spend Engine, Menu Bar `花费` Tab & Frosted Detail/Audit Window (`v2.0.0`)**: 100% local zero-cloud token cost analyzer across 14 coding-agent client families (`Claude Code`, `Codex`, `Antigravity`, `Antigravity CLI`, `Gemini CLI`, `OpenCode`, `Kimi Code`, `Hermes`, `Pi Agent`, `Cline / Roo`, `Qwen Code`, `Factory Droid`, `Amp`, `OpenClaw`) with tiered & cache-token pricing, USD/CNY toggle, Menu Bar `Quota | Spend` switcher (`Today · 7d · 30d · All`), standalone frosted Detail & Audit window with 90-day heatmap & per-source dedup transparency, and an incremental binary file cache (`TokenSpendFileCache`) for ~325 ms warm scans & instant `0 ms` clicks across 15+ GB of local logs.
- **90 AI Services & Self-Hosted Gateways, 44 Official Status Feeds, Burn-Rate & `--json` CLI (`v2.0.0`)**: Expanded to 37 Coding Agents & AI IDEs, 34 Foundation Model subscriptions, and 19 API balance & self-hosted gateway providers (`sub2api`, `New API`, `LiteLLM`, `Bifrost`, `LLM Proxy`, `OpenAI Platform`, `xAI API`, `Vercel AI Gateway`, `SiliconFlow`, etc.), plus 44 official status feeds, burn-rate time-to-exhaustion forecasting, opt-in local alerts (OFF by default), `0600` credential vault, redacted diagnostics, and scriptable `--json` CLI output; streamlined Settings by removing the redundant static wave toggle (permanently animated waves respecting macOS Reduce Motion, tighter `556pt` height).
- **Kimi Code Desktop Bundle ID, Adaptive `Grok Build (Cursor)` & Default-Browser Login Sync (`v1.4.1 – v1.4.3`)**: Fixed Kimi Code macOS desktop Bundle ID (`com.kimi.code.desktop`) Dock matching, enriched Kimi Code `/coding/v1/me` profile & tier badges, upgraded the Cursor slot to smart adaptive `Grok Build (Cursor)` with local Sand quota sync, and streamlined default-browser session sync with Full Disk Access auto-resume and subprocess environment sanitization.

- **First-Class Kimi Code Support & Compact Braun-Tick Settings (`v1.4.0`)**: Added dedicated Kimi Code coding-agent quota monitoring across local OAuth (with file-locked token refresh), `KIMI_CODE_API_KEY`, and Console sync (`FEATURE_CODING`), strictly isolated from Moonshot Open Platform balances and enforcing `min(5h, 7d weekly)` bottleneck dominance; upgraded Settings to a 436pt soft-rounded inset-grouped list with 10-cell Braun ticks, color-wheel swatches, Liquid Glass sliding segments, native macOS 26 Tahoe switches/sliders, and a smooth Running Logs drawer.
- **v1.3.7** AgentGauge can read Codex quota through the CLI bundled inside recent ChatGPT.app and Codex.app installations. The Dock overlay, hover card, menu bar and Settings follow the Codex icon selected for the installed app. Dock monitoring starts after you grant Accessibility and stops when you revoke it. Granting access again resumes monitoring without restarting AgentGauge.
- **v1.3.6** AgentGauge now finds Codex and agy installed through a shell or version manager and starts them with the terminal runtime. Codex uses the same account directory for quota and plan information. Settings shows the reason when a probe fails, including a missing CLI or a required Codex login. Antigravity reads the last quota written before the CLI exits.
- **Crisp Menu Bar Mineral Plan Nameplate (`v1.3.5`)**: Replaced SwiftUI `.menuStyle(.borderlessButton)` on the clickable Menu Bar plan badge with a native `.buttonStyle(.plain)` + AppKit `NSMenu` popup so `Pro Lite · 5x` / `AI Ultra · 20x` dark anodized capsules render at full contrast on macOS 26 Tahoe.
- **Security, Concurrency & Account-Isolation Audit Hardening (`v1.3.4`)**: Enforced fail-closed Ed25519 + SHA-256 verification across all OTA paths (including GitHub fallback & `install.sh`) with kernel-atomic `renamex_np` swaps and auto-rollback; eliminated `WebUsageFetcher` FIFO continuation races, `NativeDockTile.c` bootstrap port leaks, and main-thread Dock IPC blocking; tightened `Cursor` ↔ `Grok Bot`, Antigravity single-pool, `Gemini.app` CLI cache, and per-account multiplier isolation; and wired mandatory delivered-ZIP verification directly into `push_remote_update.sh --publish`.
- **Unified `3x / 5x / 20x` Multipliers, Zero-IPC Dock Optimization & Release Guardrails (`v1.3.3`)**: Unified `3x / 5x / 20x` plan badges and per-`(app, email)` 1-click Menu Bar switching across Antigravity/Gemini (`AI Ultra · 5x / 20x`), ChatGPT/Codex (`Pro Lite · 5x` / `Pro · 20x`), Claude (`Max · 5x / 20x`), Cursor (`Pro+ · 3x` / `Ultra · 20x`), and Grok (`Heavy · 20x`); fixed `agy 1.5.16` delayed `plan_tier` sync; eliminated 60Hz/30Hz main-thread Dock IPC stalls (cached orientation & Mach port, `16ms` send timeout, `<1µs` PID reuse) plus activity-aware CLI caching (~65% fewer idle spawns); and added `AGENTS.md`, single-source `VERSION`, offline `swift test`, and `Scripts/verify_release.sh`.
- **WYSIWYG Water Colors, `Claude / GPT` Model Naming & `AI Ultra · 5x / 20x` Tiers (`v1.3.2`)**: Dock water and icon badges now stay 100% faithful to your selected custom or brand color at every level (keeping `<= 30%` amber / `<= 15%` red warnings cleanly on card progress bars), Antigravity's third-party pool displays real model names **`Claude / GPT`** instead of vendor name `Anthropic`, `Google AI Ultra (5x / 20x)` badges match ChatGPT's multiplier display, and `1970-01-01` sentinel reset timestamps on untouched `100%` pools are properly filtered to `未消耗`.
- **Strict Cross-Product Quota Isolation (`v1.3.1`)**: Completely decoupled standalone consumer `Gemini.app` (`gemini.google.com/usage` current + weekly limits) from `Antigravity` developer pools and decoupled consumer `Grok.app` from `Grok Bot` coding pools, added reset-epoch agreement verification for `Cursor` ↔ `Grok Bot`, stripped chat bubbles/code blocks during web quota scraping to prevent conversational false positives, and locked multi-variant Dock tiles (`Zed` / `Zed Preview`, `WorkBuddy` / `CodeBuddy`) strictly to the hovered bundle ID.
- **Ed25519 Signed Remote Push Auto-Updater (`v1.3.0`)**: Native in-app remote update notifications, one-click verified download (`CryptoKit` Ed25519 + SHA-256), atomic `/Applications/Nous.app` overwrite & seamless restart without Gatekeeper prompts, plus automatic cleanup of older running instances.
- **First-Principles Multi-Pool Quota Engine (`v1.3.0`)**: Separated Antigravity's independent `Gemini` and `Anthropic` quota pools with `<0.5ms` Desktop active-model tracking and 4-mode pool switching (`Auto`, `Min Bottleneck`, `Gemini`, `Anthropic`), fixed Anthropic `0..100` utilization scaling, enforced `min(5h, 7d weekly)` bottleneck dominance across `Claude` & `Codex`, upgraded `Dual-Track HUD` (`#09`), and added full cache invalidation on manual refresh.
- **Zero-Flicker Schmitt-Trigger Dock Handoff (`v1.2.1`)**: Eliminated hover oscillation (`A ↔ B` / `On ↔ Off`) when parking the pointer on the boundary or empty gap between adjacent magnified Dock icons via a single-authority 60Hz `DockAXHitOutcome` state machine with `~17pt` bidirectional hysteresis and inter-icon seam hold.
- **11 Curated Optical-Water Styles**: Pure-icon indicator suite (`Top Timer Scrim`, `Dynamic Split`, `Micro-Halo Text`, `Concentric R-Corner Dodge`, `Aperture Sweep`, `Pixel LED Matrix`, `Dual-Track HUD`, `Braun Arc Needle`, `5-Cell Prism Bar`, `Dynamic Micro-Island`, `Top Energy Brow`) unified onto the signature optical bubble-refraction Metal shader.
- **Gravity-Stabilized 120Hz Physics & Rail Centering**: Critically damped wave equilibrium (`0` async jitter) and constant horizontal hover rail without vertical bounce.
- **Authentic 30+ Model & Coding-Plan Purification + API Balances**: Focused on real metered models & plans; added direct currency balance rendering (`DeepSeek` / `Kimi` `¥` / `$` API balances), GitHub Copilot (`gh api /copilot_internal/user`), Windsurf local Protobuf state, and cached Antigravity `AI Ultra` plan tier detection.
- **Zero-Power Sleep & Self-Healing IPC**: Automatic `NSWorkspace` sleep/screen-lock suspension, 5s Mach Dock-tile circuit breaker, and deterministic subprocess reaping.

</details>

---

## Installation

### Download Installer (`.dmg`)

- **Official OTA download**: [**Nous-macOS.dmg**](https://usage.komorebi.date/downloads/Nous-macOS.dmg) (`v3.1.2`, Apple Silicon)
- [Previous GitHub releases](https://github.com/HazelKahlil/AgentGauge/releases)

The standard installation path is `/Applications/Nous.app`. Older installations at `/Applications/AgentGauge.app` keep the same identifier and data directory during migration. Custom locations, read-only folders and installations with a name conflict keep their current paths.

1. Open `Nous-macOS.dmg` and drag **Nous** (`Nous.app`) into `/Applications` (or double-click `双击一键覆盖旧版.command` when upgrading from `v1.1–v1.2.1`; `v1.3.0+` supports one-click in-app OTA updates).
2. Launch **Nous** and grant **Accessibility** permission when macOS prompts once for Dock hover detection.
3. *(Optional)* If macOS Gatekeeper displays an unverified developer prompt on first launch, run the following command in Terminal or click **Open Anyway** in **System Settings → Privacy & Security**:
   ```bash
   xattr -cr /Applications/Nous.app
   ```

### Build from Source

Requires **macOS 26 Tahoe+** (SDK 14+ compatible build target) and **Swift 6.0 / Xcode Command Line Tools**:

```bash
git clone https://github.com/HazelKahlil/AgentGauge.git Nous
cd Nous

# Build Release binary & install to /Applications/Nous.app
./Scripts/build_app.sh

# Package a distributable DMG in Website/downloads/
./Scripts/package_dmg.sh
```

---

## Supported AI Services, Models & Gateways (90 Total)

| Category | Count | Vendors, Official Clients & Gateways |
| :--- | :---: | :--- |
| **Coding Agents & AI IDEs** | **37** | ChatGPT / Codex, Antigravity, Claude, Grok Build (Cursor), Grok Bot, Kimi Code, Windsurf, WorkBuddy, Trae, Kiro (`kiro-cli` ACP), VS Code (Copilot), Gemini CLI, Grok CLI, Qoder, Zed, Warp, Devin, IntelliJ IDEA, PyCharm, WebStorm, JetBrains AI, OpenCode Go, Cline Pass, Factory (Droid), Kilo Code, Augment Code, Amp, Codebuff, Command Code, v0, Open Design, IBM Bob, GitKraken AI, xKiro, DevPass, HelmCode, TypeSafe |
| **Foundation Models & Plans** | **34** | Gemini, Grok, DeepSeek, Kimi, GLM / ChatGLM (CN), Z.ai (Intl), Alibaba Coding Plan (Qwen), Alibaba Token Plan, Qwen Cloud, Doubao / Volcengine, MiniMax (Intl/CN), StepFun, Xiaomi MiMo, Perplexity, Le Chat (Mistral), Manus, Poe, Notion AI, Raycast AI, T3 Chat, Abacus.AI, LongCat, ZoomMate, DimAgent, Ollama Cloud, Hugging Face, Synthetic, ElevenLabs, Chutes, Nous Portal, Sakana AI, Replicate, V2EX AI, Aixy |
| **API Balances & Self-Hosted Gateways** | **19** | sub2api, New API, LiteLLM, Bifrost, LLM Proxy, OpenAI Platform, xAI API, Vercel AI Gateway, SiliconFlow (Intl / CN), DeepInfra, Venice AI, Hyper (Charm), Atlas Cloud, Neuralwatt, ClawRouter, TrustedRouter, ZenMux, Tripo 3D |

### Advanced Monitoring Capabilities
- **Local Token Spend & Accuracy Audit (16 Clients)**: Zero-cloud local log scanner with Codex historical SQLite recovery, closed WAL Antigravity recovery, persistent multi-account ledger, 2026 tiered/cache pricing, multi-core incremental caching, Menu Bar `Today · 7d · 30d · This Year · All` & `By Tool / By Account` switcher, and a standalone frosted Detail & Audit window with heatmap, multi-account cards, and per-source dedup metrics.
- **44 Official Service Status Feeds**: Aggregates live incident status across 12 status platforms (Statuspage, incident.io, Flashcat, Better Stack, Instatus, Upptime, Gatus, UptimeRobot, OpenCode, DeepInfra, IBM Bob, Google Cloud) with feed deduplication and 5-minute TTL caching.
- **Burn-Rate Forecast**: Projects time-to-exhaustion on rate-limit windows that report true cycle length, surfacing early warnings across the menu bar, hover cards, and detail popovers.
- **Opt-In Local Alerts (OFF by Default)**: Deduplicated macOS notifications for low quota, window reset recovery, consecutive probe failures, and official provider outages.
- **0600 Local Credential Vault & Redacted Diagnostics**: Stores API keys, validated self-hosted gateway URLs, and manual session cookies in `0600` local storage; copy fully redacted connection diagnostics directly from Settings.
- **Scriptable `--json` CLI**: Run `/Applications/Nous.app/Contents/MacOS/Nous --json [--agent <id>]` or `NousProbe --json [--agent <id>]` for instant, zero-network, non-sensitive JSON output in tmux, SketchyBar, or shell prompts.

---

## Privacy, Permissions & Architecture

Nous is architected to be **100% local and auditable**:

| Concern | How Nous Handles It | Source Reference |
| :--- | :--- | :--- |
| **No Cloud Sync or Telemetry** | Zero Nous accounts, zero analytics SDKs, and zero remote servers. Quota data stays on your Mac. | `Sources/NousCore/Providers/` |
| **Why Accessibility Permission?** | Nous identifies the Dock icon under your pointer. When permitted, it also detects screenshot shortcuts to temporarily hide your email. It does not record keystrokes or capture your screen. | `Sources/NousCore/NousStore.swift` |
| **Non-Destructive Dock Overlays** | Liquid frames are live GPU overlays (`~1.7 ms`/frame on Metal), never permanent edits to `.app` bundles. Quit AgentGauge and every icon restores immediately; `NousCleanup` guards against unexpected termination. | `Sources/CNativeDockTile/` · `Sources/NousCleanup/` |
| **Zero Cost at Rest** | Rendering runs strictly while hovering the Dock. Move your pointer away and the render loop suspends completely. | `Sources/NousCore/` |

---

## Repository Structure

```text
Nous/
├── Sources/
│   ├── CNativeDockTile/      # Low-level macOS Dock tile bridge
│   ├── NousCore/       # 16-bit half-float Metal shader, store, 90 providers & monitoring engine
│   ├── NousApp/        # MenuBarPopoverView, HoverTooltipPanel & Settings workbench
│   ├── NousCleanup/    # Crash-safe Dock icon restoration daemon
│   └── NousProbe/      # CLI diagnostics & tile verification tool
├── Website/                  # Bilingual product site & WebGL shader port (usage.komorebi.date)
├── Promo/                    # Remotion 62s 1080p product film project
└── Scripts/                  # Release app bundler (build_app.sh) & DMG packager (package_dmg.sh)
```

---

## License

Released under the [MIT License](./LICENSE).  
All third-party product names, logos, and trademarks belong to their respective owners.
