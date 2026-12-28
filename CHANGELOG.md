# Changelog / 更新日志

All notable changes to **Nous (formerly AgentGauge)** are documented here.
**Nous（原 AgentGauge）** 的所有重要版本变更均记录于此。

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and releases adhere to [Semantic Versioning](https://semver.org/).  
格式遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 规范，版本号采用[语义化版本](https://semver.org/lang/zh-CN/)。

---

## [3.1.2] - 2026-12-28

**切换账号与 Token 花费统计 · Account switching and Token Spend**

### Fixed / 修复

- 切换 Codex 账号或退出登录后，历史资料不再被当作当前登录凭据。筛选账号时清除上一账号的合计，保留历史记录和零用量账号。启动时只恢复当天且与当前账号匹配的花费快照。
- 修复跨午夜后「今天」仍显示前一天用量的问题。同一 Codex 会话改名归档后只统计一次，空日志不再阻止从本地数据库恢复历史用量。按天和模型分摊回补的 Token 时，分项之和与总数一致。
- 修复并发保存时旧账本覆盖新记录的问题。文件读取或缓存保存失败后，下次扫描会重试。
- 补齐 Antigravity 的 Gemini 4 Helium 和 Carbon Ultra A 花费估算。优先使用对应型号的目录单价，未单列时按 Helium 和 Carbon 估算。
- 取消登录或重新发起登录后，旧的浏览器回调不会覆盖当前状态。离线测试隐藏原始诊断内容，防止凭据出现在日志里。

- Codex keeps past and zero-usage accounts without treating historical records as a current login. Switching filters clears the previous account’s total. Startup reports must match the current account and local date.
- Today’s totals roll over at local midnight. Renamed copies of the same Codex session count once, and empty logs no longer block recovery from the local database. Recovered tokens add up exactly across days and models.
- Concurrent saves no longer let an older ledger overwrite newer records. Failed file reads and cache writes are retried on the next scan.
- Antigravity estimates now cover Gemini 4 Helium and Carbon Ultra A. When no separate price is listed, Nous uses Helium and Carbon rates respectively.
- Late browser callbacks no longer change the status of a cancelled or replaced sign-in. Offline tests withhold raw diagnostics that could contain credentials.

### Changed / 调整

- 多处同时刷新时共用一次扫描。Codex 按账号预先计算历史对账截止日。Pi 日志追加内容后，先核对已有内容，再只解析新增记录。遇到重写、截断或未完行时重新读取。
- Concurrent refreshes share a scan. Codex calculates each account’s reconciliation cutoff once per scan. Pi verifies the previous file contents before parsing appended records and falls back to a full parse after rewrites, truncation or an incomplete line.

## [3.1.1] - 2026-12-23

**10 国语言与微缩景深切换器 · 10 Languages & Country Language Menu**

- 客户端与官网同步支持简体中文、English、日本語、Deutsch、Español、Français、Português、Türkçe、العربية、हिन्दी 共 10 种语言。
- 新增同款悬挂式语言切换卡片，可从设置窗口底栏胶囊或「通用 → 界面与运行 → 语言」唤出：含原位展开的 7 行滚轴胶囊、360° 经线地球仪、2 秒升起的 10 国微缩景深画卷，以及卡片与顶部导航栏的逐字翻转动画。
- 设置各分页、菜单栏弹窗、状态栏右键菜单与系统主菜单同步实时切换，采用纯内存态查表保持渲染与悬停热循环零 IPC 开销。
- Added full 10-language support across both the macOS app and official website: Simplified Chinese, English, Japanese, German, Spanish, French, Portuguese, Turkish, Arabic (with RTL prose support), and Hindi.
- Introduced the animated Country Language Menu in the Settings footer pill and General → Interface & Runtime → Language, featuring an in-place expanding language reel, 360° meridian globe, 2-second layered country dioramas decoded asynchronously via ImageIO, and letter-by-letter turning typography across the menu and top navigation bar.
- Wired live language switching through Settings, Menu Bar popover, AppKit status bar context menu, and macOS main menus with zero-IPC in-memory lookups.

## [3.0.2] - 2026-12-22

**Dock 与访达统一显示 Nous · Nous in the Dock and Finder**

- 标准路径下的旧版应用会在空闲时从 `/Applications/AgentGauge.app` 改名为 `/Applications/Nous.app` 并重新打开。已有同名应用或使用自定义安装位置时保留原路径。账号、用量记录、余额和图标选择保持不变。
- 「监控预警」显示和复制的命令都用实际安装路径，支持空格、引号等特殊字符。外部脚本若写死了旧路径，请在应用改名后更新。
- Older installations in Applications now switch to the Nous name when idle. The app reopens with its existing data. Custom locations and existing apps named Nous are left alone.
- The displayed and copied JSON command follows the installed app, including paths with spaces or quotes. Copy the command again if your scripts still use the old path.

## [3.0.1] - 2026-12-22

**Dock 图标与邮箱隐私 · Dock icons and email privacy**

- 修复更新后首次打开设置、Token 花费或登录窗口时，Dock 可能显示默认图标的问题。重新点选当前图标也会刷新，快速切换时以最后一次选择为准。
- Dock 看板为套餐名称和倍数留出完整空间，不再把「AI Ultra 20×」挤成「… 20×」。
- 平时直接显示邮箱。检测到系统截图时，菜单栏、Dock 看板、设置和花费明细会临时显示动态编号，截图结束或取消后恢复。即时截屏和部分第三方工具可能来不及触发打码，分享前请检查截图。
- 新增星铃、暖绒和冰晶，与圣诞款排在一起。暂时下架的款式会保留原选择，并显示本版默认图标。

- The Dock restores your choice when Settings, Token Spend or a sign-in window opens after an update. Selecting the same icon refreshes it. The last choice wins during rapid changes.
- Dock cards now give the plan name and multiplier enough room to display together, including AI Ultra 20×.
- Email addresses stay visible during normal use. When Nous detects a system screenshot, it temporarily shows changing codes in the menu bar, Dock cards, Settings and Token Spend. Addresses return when you finish or cancel. Instant screenshots and some third-party tools may capture the screen before masking takes effect. Check the image before sharing.
- Three new designs join the Christmas row. Unavailable choices stay saved while the current default is displayed.

## [3.0.0] - 2026-12-21

**你好，Nous · Meet Nous**

AgentGauge 现在叫 Nous。应用换上了竖琴标志。原来的账号、监控列表、用量、余额和偏好沿用同一份本地数据。

AgentGauge is now Nous. The new lyre icon marks the same app, with your accounts, monitored apps, usage, balances and preferences intact.

### Added / 新增

- 在「通用」里点开 Dock 图标即可选用 23 款图标。本版默认显示圣诞款，自己选过的图标会一直保留。外观页提供 16 种 Dock 余量样式。
- General offers 23 Dock icons including this release’s Christmas default. Your selection persists across updates. Appearance offers 16 Dock gauge styles.
- 开启自动检查后，发现新版满三天仍未安装时，设置概览会显示一张可关闭的提醒卡。每个版本每周最多提醒一次，由你确认安装。
- With automatic checks enabled, Overview can remind you about an available release after three days. The card appears at most once a week per release. You choose when to install.

### Changed / 调整

- 设置默认采用顶部导航，依次为概览、外观、Token 花费、监控预警和通用。「通用 → 设置导航」可切换至侧边栏，已有布局选择会保留。
- Settings opens with five tabs across the top by default. You can switch to the sidebar in General. Existing choices are respected.
- 菜单栏面板从图标下方展开，再点一次即可收起。切换额度、花费和统计时段时，数字随内容过渡。
- Click the menu bar icon to open the panel beneath it or click again to close. Quota, spend and date ranges transition in place.

### Fixed / 修复

- 对齐概览中的套餐名牌。菜单栏为应用名保留独立一行，长邮箱也能为套餐和倍率留出空间。
- Plan badges align in Overview. In the menu bar, app names have a dedicated line and long addresses leave space for plan tiers and multipliers.

---

## [2.2.1] - 2026-12-12

### Added / 新增

- **Instant Multi-Account Switch Preservation & Official Codex Profile Reconciliation**: Detects local account switches in `< 0.05 ms` across ChatGPT / Codex, Antigravity, Claude Code, Gemini CLI, Grok, and WorkBuddy (immediately recognizing newly switched unused accounts as `Active · 0` while permanently retaining previous accounts' cumulative spend and paid plan tiers). Adds monotonic read-only `/wham/profiles/me` daily usage reconciliation for Codex accounts so pruned or cloud-synced historical sessions match the official Codex App total to the single token with zero timezone-boundary or legacy-thread double-counting.  
  **多账号切换实时识别、历史保留累加与 Codex 官方主页用量对齐**：毫秒级识别 ChatGPT / Codex、Antigravity、Claude Code、Gemini CLI、Grok 与 WorkBuddy 账号切换（切到尚未产生消耗的新账号同样即刻识别并置顶，旧账号历史花费与付费套餐等级永久保留累加）；新增 Codex 官方个人主页每日/累计 Token 单调对齐，完整找回已轮转或跨端同步的历史消耗且零时区跨日虚增、零重复计费。
- **100% Model & Historical Spend Pricing Coverage Across All 16 Clients**: Prices historical and aggregate token buckets across Codex (weighted by local per-day `state_5.sqlite` model distributions and empirical prompt-cache ratios), Hermes (preserving disjoint `cache_read_tokens` + fresh `input_tokens`), Grok per-turn context totals, and legacy Kimi sessions (`~/.kimi/config.toml` `default_model` resolution), while expanding built-in pricing & effort-slash normalization (`gpt-5.4/xhigh`, Antigravity internal `gemini-3-flash-b` / `gemini-3.8-flash-n` / `gemini-pro-orchestrator*`, `codex-auto-review`, `gpt-oss-120b`, `mimo-v2.5-pro`, `hy3` / `hy4`, `deepseek-flash`, `gemini-3.6/3.7-flash`, `grok-4.5` / `grok-4.20`). Menu Bar `By Account` rows now display token totals and currency spend side-by-side.  
  **全量 16 类客户端模型定价补齐与历史消耗精准折算**：按本机每日真实模型分布与实测缓存比例为 Codex 历史回补消耗计费，补全 Hermes 缓存读与输入拆分计费、Grok 轮次上下文折算及 Kimi `config.toml` 默认模型关联；扩展 `gpt-5.4/xhigh` 档位后缀清洗及 Antigravity 内部模型别名、Codex 自动审查、MiMo V2.5、混元 HY3/HY4 等全部新模型牌价；菜单栏「按账号」列表同步并列展示 Token 用量与折算金额。

### Changed & Fixed / 优化与修复

- **Ultra-Fast `O(1)` Span Switching, `< 35 ms` POSIX `readdir` Warm Scans & Zero-Alloc Mouse Monitoring**: Pre-hydrates the last verified spend snapshot off-main-thread at launch (`~1.5 ms`, zero loading spinner), pre-computes all 5 time spans in the background for `0.001 ms` `O(1)` tab/filter switching (`0.0 ms` main-thread refresh overhead), replaces `FileManager.enumerator` with a symlink-safe pure POSIX `opendir/readdir` walker (`34.8 ms` 16-client warm scan), fixes a `state_5.sqlite` backup model flip-flop that previously rewrote the binary cache every 60s, eliminates heap `Task` allocations on global mouse movement, and hardens all local spend/snapshot ledgers to `0600` permissions.  
  **`O(1)` 零延迟时间段切换、纯 POSIX 目录极速热扫与零分配鼠标监听**：启动即在后台毫秒级预热上次核验快照（点开「花费」零转圈秒出），后台子线程预构建全部 5 档时间跨度实现 `0.001 ms` 瞬时切换；改用带防环保护的纯 POSIX `opendir/readdir` 扫描器将 16 工具常驻热扫压至 `34.8 ms`，修复备份库模型名覆盖导致的后台重复写盘，消除全局鼠标移动的堆分配，并将本地缓存与快照统一收紧为 `0600` 权限。

---

## [2.2.0] - 2026-12-11

### Added / 新增

- **60 Curated Lightweight Vector Menu Bar Icons + Custom Icon Import & 3 Live Proportions**: Ships 60 crisp monochrome vector SVG template icons across 4 thematic categories (Gauges, AI Agents, Compute, Focus & Mascots — including the custom steaming coffee carafe) alongside the signature Default Liquid Vessel, arbitrary custom icon import (`.svg` / `.png` / `.jpg` / `.icns`, automatically normalized to clean monochrome macOS templates), and 3 live size proportions (`Small 16pt` / `Standard 18pt` / `Large 20pt`).  
  **60 款精选轻量矢量菜单栏图标 + 自定义导入与三档比例**：除招牌默认液态量规外，内置 60 款手工精选单色矢量 SVG 模板图标（量规仪表、AI 智能体、算力工具、效率专注与萌宠微标，含专属冒热气咖啡壶），支持自由导入本地 `.svg`/`.png`/`.jpg`/`.icns` 自动适配深浅色，并提供「小 `16pt` / 标准 `18pt` / 大 `20pt`」实时比例调节。
- **Pure AppKit Right-Click Switcher & Unified Side-Expansion Interaction**: Right-clicking the top menu bar icon opens a pure AppKit panel with a 6×2 quick-pick visual grid, live `Small | Standard | Large` scale switcher, and a native side-expanding submenu (`All 60 Icons ▸`, zero-scroll 8×8 grid) supporting single-click live preview and double-click to close. In Settings, `Menu Bar Icon → Change` now opens a unified side-anchored popover (`arrowEdge: .trailing`) instead of a center-blocking modal sheet.  
  **纯 AppKit 右键快捷面板与统一侧边展开交互**：右键点击顶部菜单栏图标即可打开原生 AppKit 视觉面板，提供 6×2 常用快选格、实时「小 / 标准 / 大」比例切换与原生侧边展开子菜单（`全部 60 款图标 ▸`，8×8 零滚动矩阵），支持单击即时预览、双击选中关闭；设置页更换图标统一改为右侧锚定弹窗，不再居中弹窗遮挡界面。
- **Unmistakable Update Discovery & Native Top-Left macOS `AgentGauge` App Menu**: Installs a complete native macOS top-left `AgentGauge` application menu (`About AgentGauge`, dynamic `Check for Updates…`, `Settings…`, `Menu Bar Icons…`, `Local Token Spend…`), adds an interactive clickable update pill right beside the version number, a prominent in-window update banner inside Settings, a coral-red unread update indicator dot on the status bar icon, and a highlighted update banner in the Menu Bar popover.  
  **更醒目的远程更新提示与原生左上角 `AgentGauge` 应用菜单**：补全 macOS 左上角原生菜单（关于、动态「检查更新…」、设置、菜单栏图标、本地 Token 花费）；版本号旁新增可点击状态胶囊，设置窗顶部与菜单栏浮窗新增高亮更新横幅，顶部状态栏图标同步亮起珊瑚红未读更新提示点，有新版本一目了然。

### Changed & Fixed / 优化与修复

- **Instant Zero-Lag Icon Switching & 3× Faster `@2x` Dirty-Rect Rendering**: Eliminated the `@Published` `willSet` stale-read bug and `NSMenu` modal tracking lag by switching to a synchronous post-mutation `didChange` signal with immediate `CATransaction.flush()` status-bar repaints (`< 0.2ms` switch latency). Added background `@2x` Retina SVG pre-rasterization, pre-tinted `CGImage` blitting (zero `beginTransparencyLayer` overhead), surgical dirty-rect hover invalidation (`< 0.1ms` per hover move, cutting full 73-tile redraws from `37.4 ms` to `11.98 ms`), and per-tile isolated hover state in Settings.  
  **彻底根治菜单栏图标点击不换 / 慢半拍与悬停卡顿**：将 `@Published` 赋值前触发改为赋值后同步 `didChange` + 无动画 `CATransaction.flush()` 立即提交，点击即刻切换不再延迟或漏切；后台预渲染全部 60 枚 `@2x` 视网膜位图并改用预着色 `CGImage` 直绘 + 脏矩形局部重绘（每次悬停仅重绘 2 格 `< 0.1ms`，全量 73 格双面板绘制从 `37.4 ms` 提速至 `11.98 ms`），设置页侧边弹窗同步拆分为单格独立悬停。

---

## [2.1.0] - 2026-12-11

### Added / 新增

- **Multi-Account Persistent Spend Ledger & Per-Account Classification (`TokenSpendAccountRegistry`)**: Automatically records and classifies every observed account across Codex (`creator_account_id`), Antigravity (multi-account cockpit & live login switching), Claude Code, Gemini CLI, Grok, and WorkBuddy. Never drops historical sessions when old logs rotate or when you switch accounts, while strictly deduplicating the same account/session/message ID so totals never double-count.  
  **多账号持久化计费账本与分类统计**：自动记录并归类本机登录过的各个账号（覆盖 Codex、Antigravity 多账号切换、Claude Code、Gemini CLI、Grok 与 WorkBuddy）；日志轮转或切换账号后历史消耗永久保留，同账号同会话严格去重不重复计费，并在菜单栏与详表窗提供「按账号」一键筛选视图与「今年」时间跨度及亿级大数换算。
- **Codex Historical SQLite Recovery + WorkBuddy & Grok Readers (16 Client Families)**: Recovers rotated/archived Codex threads from `~/.codex/state_5.sqlite` and historical `backups/state_5*.sqlite` (deduplicated strictly by `thread_id` against live `.jsonl`/`.zst` rollouts), and adds native readers for **WorkBuddy** (`~/.workbuddy/projects`) and **Grok CLI / Build** (`~/.grok/sessions`).  
  **Codex 历史库精准回补 + 新增 WorkBuddy 与 Grok 解析（扩展至 16 类客户端）**：按 `thread_id` 严格去重回补 `~/.codex/state_5.sqlite` 及历史备份库中已轮转清理的会话，同时新增 WorkBuddy 与 Grok CLI/Build 本地用量解析器。
- **Complete 90 / 90 High-Res Model Brand Icons**: Added all 60 missing 256×256 macOS Tahoe squircle icons in `Resources/AgentIcons/` so every single one of the 90 supported models, IDEs, and gateways renders a crisp native logo.  
  **全部 90 款模型与网关高清图标补齐**：补齐缺失的 60 枚 256×256 连续超椭圆品牌图标，实现 90 / 90 无缺图覆盖。

### Changed / 优化

- **20–50× Faster Parallel Scanning & 120Hz Smooth UI**: Parallelizes Antigravity (`1,000+` DBs) and Claude/WorkBuddy/Grok parsing across CPU cores, skips scanning `steps` blobs when `gen_metadata` already carries timestamps, pre-warms installed-app lookup and 90 icon thumbnails off `@MainActor`, upgrades the 90-model catalog sheet to `LazyVStack` with precomputed search index, and narrows the 60Hz Dock `OverlayManager.tick()` loop to active motion items only.  
  **全链路 20–50 倍并行扫描加速与界面丝滑重构**：Antigravity / Claude / WorkBuddy / Grok 全面并行化并按需跳过大表扫描；启动后台预热已装应用和 90 枚图标缩略图；90 模型目录改用 `LazyVStack` + 预建索引；Dock 60Hz 动画循环收敛为 O(1) 活跃项遍历。
- **2026 Flagship Model Pricing & Instant Direct-API Probing**: Adds curated 2026 flagship list rates (`GPT-6.2/6.1/5.6/5.5`, `Gemini 4 Carbon/Neon/Hydrogen`, `Claude Opus/Sonnet 5.5`, `Grok 4.6/4.7`, `DeepSeek V4/V4.1`) with dot/dash & `-tiered/-fast` alias matching; prioritizes direct API probing for DeepSeek & Kimi with explicit error reporting instead of falling back to slow hidden `WKWebView` timeouts.  
  **2026 主力模型完整定价与 DeepSeek 秒级直连识别**：补齐 2026 主力模型公开牌价与别名映射；保存 API Key 后自动取消旧网页轮询并直连优先，消除 14–18 秒网页超时卡顿。

### Fixed / 修复

- **Fixed macOS `⌘V` Paste & One-Click Credential Input**: Installs standard App / Edit (`⌘Z/X/C/V/A`) / Window menus on `NSApp.mainMenu`, activates the app when opening the Menu Bar popover, strips accidental quotes / whitespace / `Bearer ` prefixes on paste, and adds one-click 「粘贴」 & Show/Hide buttons right inside both Settings and Menu Bar credential editors.  
  **彻底修复所有输入框无法 `⌘V` 粘贴 API Key**：为 `.accessory` 菜单栏应用注入标准原生「编辑」菜单并激活焦点，自动清洗粘贴附带的空格、引号与 `Bearer ` 前缀，并在设置与菜单栏浮窗直接提供一键「粘贴」与明文切换按钮。
- **Fixed Closed WAL-Mode Antigravity SQLite Undercount (`SQLITE_CANTOPEN`)**: Opens idle WAL-mode SQLite databases with `immutable=1` read-only URI fallback so hundreds of closed Antigravity IDE / CLI conversation databases are no longer silently skipped on macOS.  
  **彻底修复 Antigravity 历史 WAL 数据库被静默漏读**：为已关闭的 WAL 模式 SQLite 数据库增加只读 `immutable=1` URI 回退，完整统计全部历史 Antigravity IDE 与 CLI 会话数据库，不再漏算 99% 历史用量。
- **Fixed Grok Build v3.33+ Keychain Token Decryption, Native Gemini.app Usage & Codex CLI Recovery**: Decrypts `cursor-safe-storage:v1:` tokens silently via macOS Keychain (respecting non-interactive background polling), adds a native macOS Accessibility reader for `Gemini.app` Usage limits with 5-minute retention, and automatically re-resolves `codex` when a stale CLI symlink disappears before launch.  
  **修复 Grok Build v3.33+ 加密凭据解密、Gemini 原生客户端用量读取与 Codex CLI 失效软链自愈**：支持静默解密 `cursor-safe-storage:v1:` Token（后台轮询不弹窗）、新增 `Gemini.app` 用量限额辅助功能直读与 5 分钟上次读数保留，并在 `codex` 软链失效时自动重新解析回退。

---

## [2.0.0] - 2026-12-04

### Added / 新增

- **Local Token Spend Engine & Deep-Dive Audit Window (14 AI Client Families)**: Added a 100% local, zero-cloud Token Spend analyzer scanning session logs across 14 coding-agent client families (`Claude Code`, `Codex`, `Antigravity`, `Antigravity CLI`, `Gemini CLI`, `OpenCode`, `Kimi Code`, `Hermes`, `Pi Agent`, `Cline / Roo`, `Qwen Code`, `Factory Droid`, `Amp`, `OpenClaw`) with built-in & live LiteLLM tiered pricing, cache-read/write accounting, USD / CNY switching, and transparent per-source accuracy auditing.
  - **Menu Bar `额度 | 花费` Switcher**: Top-centered segmented toggle in the Menu Bar popover with `今日 · 7天 · 30天 · All` time spans, client breakdown, and spend trend bars.
  - **Native Centered Detail & Audit Window**: Standalone frosted-glass macOS window (`652 × 660pt`, accessible from both the Menu Bar popover and Settings) featuring daily/hourly charts, 90-day activity heatmap, per-model & per-client cost rankings, and per-source dedup & coverage audit details.  
  **新增本地 Token 花费统计引擎与透明审计详情窗（覆盖 14 类客户端）**：100% 本地解析 `Claude Code`、`Codex`、`Antigravity`、`Antigravity CLI`、`Gemini CLI`、`OpenCode`、`Kimi Code`、`Hermes`、`Pi Agent`、`Cline / Roo`、`Qwen Code`、`Factory Droid`、`Amp` 与 `OpenClaw` 本地会话日志，内置阶梯单价、缓存读写计费、实时价格目录同步与 USD/CNY 切换。菜单栏顶部新增居中 `额度 | 花费` 切换（支持 `今日 · 7天 · 30天 · All` 四档时间范围），并可一键弹出原生居中毛玻璃「Token 花费明细与口径审计」独立窗口，查看每日/每小时柱状图、90 天热力图、分模型/分客户端排行与逐源去重审计。
- **Expanded Quota Monitoring to 90 AI Services & Self-Hosted Gateways**: Scaled the provider ecosystem across 37 Coding Agents & AI IDEs, 34 Foundation Model subscriptions, and 19 API balance & self-hosted gateway providers (`sub2api`, `New API`, `LiteLLM`, `Bifrost`, `LLM Proxy`, `OpenAI Platform`, `xAI API`, `Vercel AI Gateway`, `SiliconFlow`, `DeepInfra`, `Venice AI`, `Kiro` ACP, `Z.ai`, `Volcengine`, `StepFun`, `Xiaomi MiMo`, etc.) with a `0600` local credential vault, gateway URL safety validator, and one-click redacted connection diagnostics.  
  **监控生态全面扩展至 90 款 AI 服务与自建网关**：涵盖 37 款 Coding Agent / AI IDE、34 款大模型订阅与 19 款 API 余额 / 自建网关（`sub2api`、`New API`、`LiteLLM`、`Bifrost`、`LLM Proxy`、`OpenAI Platform`、`xAI API`、`Vercel AI Gateway`、`SiliconFlow`、`DeepInfra`、`Kiro`、`Z.ai`、火山方舟、阶跃星辰、小米 MiMo 等），配备 `0600` 权限本地凭据保险箱、网关地址校验与一键脱敏连接诊断。
- **44 Official Service Status Feeds, Burn-Rate Forecast, Opt-In Local Alerts & `--json` CLI**: Added live incident aggregation across 44 official feeds (12 status platforms, deduplicated 5-min TTL cache), burn-rate time-to-exhaustion projections across Menu Bar, hover cards & detail views, optional local macOS alert notifications (OFF by default: low quota, window reset recovery, consecutive failures, official outages), and scriptable zero-network `AgentGauge --json` / `AgentGaugeProbe --json` CLI output for tmux, SketchyBar, and shell prompts.  
  **44 个官方服务状态页聚合、耗尽速率预测、按需预警通知与 `--json` CLI**：实时汇聚 12 类状态平台共 44 个官方状态源（按 Feed 去重与 5 分钟 TTL 缓存）；为具真实周期的限额窗口自动推算预计耗尽时间；新增默认关闭的本地去重通知（低额度、重置恢复、连续失败、官方故障）；提供 `AgentGauge --json` / `AgentGaugeProbe --json` 零网络秒级 JSON 输出，便于接入 tmux / SketchyBar 与终端状态栏。

### Changed / 优化

- **Incremental Binary File Cache (`TokenSpendFileCache`) & Instant Tab Switching**: Persists parsed file summaries keyed by `(dev, ino, size, mtime)` with 15-minute bucket rollups and quiet background startup warmup — bringing warm rescans down to ~325 ms and Menu Bar `花费` tab clicks to `0 ms` across 15+ GB of local logs.  
  **增量二进制文件缓存与零等待秒开**：按文件 `(dev, ino, size, mtime)` 指纹持久化已解析摘要并采用 15 分钟分桶聚合，配合启动静默后台预热，面对十余 GB 本地日志可实现约 325 ms 温刷与菜单栏「花费」标签 `0 ms` 秒开。
- **Permanently Animated Dock Liquid Waves & Tighter Settings Panel**: Removed the redundant「水波动态（灵动 / 静止）」toggle from Settings so Dock water waves stay permanently animated (while still respecting macOS Accessibility Reduce Motion), tightening the Settings window height from `590pt` to `556pt`.  
  **精简设置面板并默认固定灵动水波**：移除冗余的「水波动态（灵动 / 静止）」选项，默认始终保持灵动液态水波（同时继续尊重 macOS 系统「减弱动态效果」辅助功能设置），设置窗口基准高度同步收紧 `34pt` 至 `556pt`。

### Fixed / 修复

- **Token Spend Accuracy & Concurrency Hardening (14 Audit Fixes)**: Hardened all Token Spend readers and aggregators with per-thread `FileManager()` enumeration (eliminating concurrent enumerator races), streaming `message.id`/`requestId` deduplication for Claude Code, `forked_from_id` + running-total hash deduplication and `.zst` decompression for Codex, strict local-calendar timezone bucketing, and malformed-line resilience.  
  **Token 花费统计口径与并发安全深度加固（14 项审查修复）**：在并发目录遍历中改用线程独立 `FileManager()` 消除竞态；完善 Claude Code 流式回复按 `message.id`/`requestId` 去重、Codex 分叉会话与累计总量哈希去重及 `.zst` 归档解压；统一本地日历时区分桶并加固异常日志行容错。

---

## [1.4.3] - 2026-12-03

### Fixed / 修复

- **Kimi Code Desktop Bundle ID (`com.kimi.code.desktop`) Dock Matching**: Prepends the official macOS desktop Bundle ID `com.kimi.code.desktop` as the primary identifier for `AgentID.kimicode` so `/Applications/Kimi Code.app` is accurately discovered, matched on Dock hover, and rendered with live Metal water levels while remaining strictly isolated from consumer `AgentID.kimi`.  
  **修复 Kimi Code 桌面端 Dock 识别与水位显示**：将真实桌面端 Bundle ID `com.kimi.code.desktop` 补全为 `AgentID.kimicode` 首位主 ID，修复 `/Applications/Kimi Code.app` 无法在 Dock 匹配与渲染实时水位的问题，同时保持与消费端 Kimi 严格隔离。

---

## [1.4.2] - 2026-12-02

### Changed / 优化

- **Adaptive `Grok Build (Cursor)` Rebrand & Local Sand Quota Sync**: Upgrades the `cursor` slot with smart adaptive naming (`Grok Build` when `Grok Build.app` is installed, `Cursor` when legacy `Cursor.app` is installed, and `Grok Build (Cursor)` in the catalog & website), adds native `Grok Build` v3.32+ `sand-client-persistence` local quota reading, and keeps `Grok Build.app` (`com.todesktop.230313mzl4w4u92`) cleanly independent from standalone `Grok Bot.app` (`com.anysphere.sand`) so both Dock icons render live water levels simultaneously.  
  **同步适配 `Grok Build (Cursor)` 品牌升级与本地缓存额度**：原 `Cursor` 槽位支持智能自适应显示（安装新版自动显示 `Grok Build`，旧版显示 `Cursor`，应用选择列表与官网标注 `Grok Build (Cursor)`，无缝继承原有配置与配色），打通 `Grok Build.app`（v3.32+）本地 `sand-client-persistence` 额度读取，并与独立 `Grok Bot.app` 双图标并存互不干扰。

### Fixed / 修复

- **Kimi Code `/coding/v1/me` Profile Enrichment & Connected Account Display**: Concurrent cached `GET /coding/v1/me` lookup on local OAuth and Coding API paths now resolves both overseas `email` and domestic CN phone-login `nickname` + `user_level_name` (`Allegretto`, `Moderato`, `Vivace`, etc.) without polluting `accountEmail` continuity keys; Settings detail cards no longer display `"未识别 / 未登录"` or a primary `"登录同步"` button when a live quota reading is active.  
  **补全 Kimi Code 本地 OAuth/API 账号与套餐等级识别**：并发带缓存调用 `/coding/v1/me` 读取邮箱、国内区手机号昵称 `nickname` 与 `user_level_name`（如 `Allegretto` / `Moderato` / `Vivace`），消除已读到实时额度却仍显示「未识别 / 未登录」及挂着「登录同步」按钮的状态矛盾。

---

## [1.4.1] - 2026-12-02

### Changed / 优化

- **Direct Default-Browser Session Sync & Full Disk Access Auto-Resume**: Clicking "Login & Sync" now pulls signed-in sessions directly from the system default browser (Chrome, Arc, Edge, Brave, Firefox, Zen, Safari) in an isolated ephemeral WebKit container without opening redundant tabs when already logged in; detects macOS browser-directory System Policy blocks with one-click Full Disk Access guidance + automatic post-restart quota sync, while offering a permission-free in-app login fallback in the `⋯` menu.  
  **默认浏览器直连同步与磁盘权限自动接续**：点击「登录同步」若默认浏览器已登录则直接无痕拉取额度而无需多余跳出网页，未登录时再跳转默认浏览器原生登录；自动识别 macOS 浏览器目录权限拦截并一键引导「完全磁盘访问权限」（授权重启后自动接续同步），同时在 `⋯` 菜单提供免权限内置登录入口。

### Fixed / 修复

- **Subprocess & Launch Environment Sanitizer (`SubprocessEnvSanitizer`)**: Automatically strips dead terminal-sandbox loopback proxies, deleted temporary CA bundle paths, and host IDE bootstrap variables so `Antigravity` (`agy`), `Codex` (`codex app-server`), and WebKit probes always run reliably regardless of how `AgentGauge.app` was launched; preserves existing native WebKit sessions (such as `WorkBuddy`) across refreshes and broadens `Gemini` `/usage` hydration & redirect handling.  
  **子进程与启动环境自动净化**：自动剥离终端沙盒遗留的失效本地代理、临时证书路径与宿主环境变量，确保 `Antigravity`、`Codex` 与网页探针稳定运行；保留 `WorkBuddy` 等既有会话，并加固 `Gemini` 用量页重定向与多语言水合解析。

---

## [1.4.0] - 2026-12-01

### Added / 新增

- **First-Class Kimi Code Support (`AgentID.kimicode`)**: Added dedicated Kimi Code coding-agent quota monitoring across local OAuth (`credentials/kimi-code.json` with file-locked token refresh), `KIMI_CODE_API_KEY` / `/coding/v1/usages` API keys, and WebView Console sync (`kimi.com/code/console` `FEATURE_CODING`), strictly isolated from Moonshot Open Platform currency balances and enforcing `min(5h, 7d weekly)` bottleneck dominance.  
  **新增 Kimi Code 编程智能体独立支持**：支持本地 OAuth（含跨进程文件锁自动续期）、`KIMI_CODE_API_KEY` 直连接口与网页控制台（`FEATURE_CODING`）三通道真实额度同步，与 Moonshot 开放平台余额严格隔离，并执行 `min(5h, 7d 周限额)` 短板定律。

### Changed / 优化

- **Default-Browser Login & Automatic Session Sync**: Clicking "Login & Sync" now opens the user's system default browser (e.g. Google Chrome) directly and automatically imports domain-scoped browser cookies (Chrome `v10`/130+ WAL, Arc, Edge, Brave, Firefox, Safari) to pull quotas without re-entering credentials in an embedded WebView.  
  **默认浏览器一键跳转与登录态自动拉取**：「登录同步」直接跳转系统默认浏览器（如 Chrome 走原生 Google 登录），并按域自动同步浏览器登录态拉取额度，无需在内置窗口重复输密码；同时修复重定向中断导致的误超时。
- **Refined Compact Single-Column Settings & Native macOS 26 Tahoe Liquid Glass Controls**: Upgraded Settings to a 436pt soft-rounded inset-grouped list with 10-cell Braun precision quota ticks, color-wheel water-tint swatches, Liquid Glass sliding segmented controls, native macOS 26 Tahoe switches & sliders, bottom app selector bar, and a zero-stall slide-up Running Logs drawer.  
  **全新通栏清册设置界面与原生 macOS 26 Tahoe 液态玻璃控件**：设置窗口升级为 18pt 柔圆通栏单列列表 + 10 格博朗刻度条 + 色环换色微标 + 底置应用选择栏 + 融合运行日志抽屉，全面启用原生 macOS 26 Liquid Glass 胶囊开关、滑块与丝滑拖拽分段器。

---

## [1.3.7] - 2026-11-30

### Fixed / 修复

- AgentGauge can read Codex quota through the CLI bundled inside recent ChatGPT.app and Codex.app installations.
  仅安装新版 ChatGPT.app 或 Codex.app 时，AgentGauge 也能通过应用内置的 CLI 读取 Codex 额度。
- The Dock overlay, hover card, menu bar and Settings follow the Codex icon selected for the installed app.
  Dock 水位图标、悬停卡片、菜单栏和设置会跟随已安装应用选用的 Codex 图标。
- Dock monitoring starts after you grant Accessibility and stops when you revoke it. Granting access again resumes monitoring without restarting AgentGauge.
  授予辅助功能权限后，Dock 悬停监测会自动开启；撤销时停止，再次授权即可恢复，无需重启 AgentGauge。

Thanks to [@isalicema](https://github.com/HazelKahlil/AgentGauge/pull/1) for reporting and contributing fixes for all three issues.

---

## [1.3.6] - 2026-11-30

### Fixed / 修复

- AgentGauge now finds Codex and agy installed through a shell or version manager and starts them with the terminal runtime. Codex uses the same account directory for quota and plan information.
  在终端通过版本管理器安装的 Codex 和 agy 现在可以在 AgentGauge 中读取额度。Codex 的额度和套餐信息使用同一个账号目录。
- Settings shows the reason when a probe fails, including a missing CLI or a required Codex login. Antigravity reads the last quota written before the CLI exits.
  设置卡片在探测失败后显示具体原因，例如找不到可执行文件或需要登录 Codex。Antigravity 会读取 CLI 退出前写入的最后一份额度。

---

## [1.3.5] - 2026-11-25

### Fixed / 修复

- **Restored Anodized Mineral Plan Nameplate Contrast in Menu Bar Popover**: Replaced SwiftUI `Menu(.borderlessButton)` around `PlanTierBadgePill` (which stripped the dark smoked-mineral capsule background on macOS 26 Tahoe, leaving washed-out white text) with a native `.buttonStyle(.plain)` + AppKit `NSMenu` dropdown (`InteractivePlanBadgeButton`) so `Pro Lite · 5x` / `AI Ultra · 20x` nameplates render at full contrast while remaining 1-click switchable.  
  **修复菜单栏套餐铭牌透明看不清的问题**：移除会剥离胶囊深色矿石背景的 SwiftUI `Menu(.borderlessButton)`，改用原生 `.buttonStyle(.plain)` 保留完整深色阳极氧化矿石铭牌并在点击时直接弹出原生 `NSMenu`，兼顾高对比度与一键倍率切换。

---

## [1.3.4] - 2026-11-25

### Security & Reliability / 安全与可靠性加固

- **End-to-End Ed25519 Release Signing Across All OTA & Installer Paths (`UpdateManager`, `install.sh`)**: Removed unsigned GitHub Release fallback (`UpdateManager` now fetches and Ed25519-verifies GitHub's uploaded `latest.json` manifest and checks extracted bundle version/build/codesign & TeamIdentifier on disk hot-reloads); upgraded `Website/install.sh` with a zero-dependency Ed25519 verifier (fail-closed) and mandatory SHA-256 + `codesign` checks.  
  **全链路 Ed25519 强制验签（OTA + GitHub 回退 + 一行脚本安装器）**：消除未验签回退路径，GitHub Releases 回退源与 `Website/install.sh` 统一执行 Ed25519 签名 + SHA-256 + 解包后版本/代码签名校验（无验签能力或验签失败直接拦截）；磁盘替换自动热重启同步核验签名团队一致性。
- **Kernel-Atomic `renamex_np` Bundle Swap & Auto-Rollback**: Added `--atomic-swap` (`renamex_np(..., RENAME_SWAP)`) to `AgentGaugeCleanup`, staging updates on the target volume and verifying new process launch before deleting the previous app (automatically rolling back if launch fails) across OTA updates, `install.sh`, and DMG one-click upgraders.  
  **内核级 `renamex_np` 原子交换与启动失败自动回滚**：OTA 更新、终端一行安装器与 DMG 一键助手统一改为同卷暂存 + 内核原子交换，确认新版拉起存活后才清理旧包，启动异常自动无损回滚。

### Fixed / 修复

- **Concurrency, Mach Port & Subprocess Hardening**:
  - Fixed `WebUsageFetcher` FIFO ownership handoff gap and added per-request generation IDs + strict cancellation guards so concurrent web refreshes never orphan continuations or stall `refreshAll()`.
  - Fixed `TASK_BOOTSTRAP_PORT` Mach send-right leak (`mach_port_deallocate(bp)`) in `NativeDockTile.c`, moved Mach draw/release IPC onto an ordered off-main-thread `ipcQueue` with `<= 24ms` worst-case release budget, and tracked failed releases in `pendingReleases` so watchdog/main-process compensation never forgets an icon.
  - Guarded `ClaudeProvider` Keychain `/usr/bin/security` queries behind file-token fallback + `2.5s` hard timeout & reaping; guarded `UpdateManager.checkForUpdates` with generation checks so background checks never clobber `.downloading`/`.installing` progress.
  **并发、Mach 端口与子进程全量加固**：修复 `WebUsageFetcher` 队列所有权空档与回调串台导致的刷新卡死；修复 `NativeDockTile.c` 泄漏 `TASK_BOOTSTRAP_PORT` send right，将 Dock Mach 通信迁出主线程并增加 `pendingReleases` 补偿机制；为 `ClaudeProvider` Keychain 查询补齐 `2.5s` 硬超时与按需触发；为 `UpdateManager` 补齐代次守卫，防止后台检查覆盖下载/安装进度。
- **Account, Pool & Product Boundary Isolation**:
  - Hardened `Cursor` ↔ `Grok Bot` sharing behind a single strict predicate requiring exact identity + BOTH valid reset timestamps within `<= 300s`, and exact `sand.client.slice.account.<slot>.weekly-usage.cache` matching (never falling back to an old account blob).
  - Scoped `Cursor` & `Codex` caches/single-flight and `AgentGaugeStore` transient-error preservation strictly by account identity + request generation; prevented `AntigravityProvider` from borrowing the sibling pool when a fixed pool is missing; tagged `GeminiSnapshotCache` by source (`consumerWeb` vs `developerCLI`) so installing `Gemini.app` immediately rejects cached CLI quota.
  - Strictly scoped plan multipliers to `(agentID, confirmedEmail)` with a single application point in `AgentGaugeStore` (clean `5x -> 自动` recovery, zero cross-product leakage); unified `>= 2000-01-01` reset-date sanitization inside `QuotaSnapshot` / `QuotaWindow` across all providers; aligned Menu Bar login actions with each provider's actual auth mechanism (CLI/desktop vs WebKit).
  **账号、模型池与跨产品边界彻底隔离**：统一 `Cursor ↔ Grok Bot` 共享校验（严格精确槽位/邮箱 + 双有效重置时间 `<= 300s`），禁止新槽位回落旧账号缓存；`Cursor` / `Codex` 缓存与 Store 暂态报错保留严格按账号身份与代次隔离；修复 Antigravity 固定池缺数据时借用另一池的问题；`GeminiSnapshotCache` 按来源打标防安装桌面版后串读 CLI 缓存；套餐倍率收敛为单一生效点并严格按 `(应用, 确认邮箱)` 独立保存；全量 Provider 统一过滤 `1970` 哨兵时间戳，并按实际鉴权方式修正菜单栏登录引导。
- **Website Resilience & Fail-Closed Release Tooling**: Wrapped `localStorage` access in `Website/js/app.js` against storage-disabled browsers; made `Scripts/sync_version.sh` validate every file in memory before atomic writes (`--check` shared by `verify_release.sh`); and wired mandatory fail-closed release + delivered-ZIP inner-bundle verification directly into `Scripts/push_remote_update.sh --publish`.  
  **官网无痕模式容错与不可绕过发布门禁**：为官网 `localStorage` 读写补齐异常兜底；升级 `sync_version.sh` 先全量内存校验再原子落盘；`push_remote_update.sh --publish` 强制串联 `verify_release.sh` 并实际解包检验交付 ZIP 内 `.app` 的版本、构建号与代码签名。

---

## [1.3.3] - 2026-11-25

### Added / 新增

- **Engineering Guardrails, Single Version Source (`VERSION`) & Fast Offline `swift test` Suite**: Added repository-level `AGENTS.md` engineering invariants, single-source `VERSION` + `Scripts/sync_version.sh`, a 12-case `AgentGaugeCoreTests` offline unit test target (`<2s`), and `Scripts/verify_release.sh` pre-release automated gate verifying version parity, static invariants, unit tests, hysteresis, and Ed25519 OTA signatures before any release.  
  **沉淀项目工程规范（`AGENTS.md`）、单一版本源（`VERSION`）与 `swift test` 自动化发布门禁**：新增根级 `AGENTS.md` 硬约束规则、`Scripts/sync_version.sh` 单源版本号同步脚本、覆盖 12 项核心回归不变量的离线单元测试集 `AgentGaugeCoreTests`，以及发布前自动校验版本一致性、静态反回归规则、施密特防抖与 Ed25519 OTA 签名的 `Scripts/verify_release.sh` 门禁。

### Changed / 优化

- **Zero-IPC 60Hz/30Hz Dock Hover Loop & Activity-Aware CLI Caching**: Eliminated uncached `@MainActor` IPC calls in hot Dock hover/animation loops by caching `DockLocator.currentOrientation()` (`3s` TTL), reusing `NativeTileChannel` active tiles via `<1µs` `kill(pid, 0)` PID liveness checks, caching the `com.apple.dock.server` Mach port in `NativeDockTile.c` with a `16ms` send timeout (down from `100ms`), and gating `agy` / `codex app-server` subprocess launches behind local DB/history mtime activity caches (~65% fewer idle CLI spawns).  
  **零阻塞 60Hz/30Hz Dock 悬停性能优化与活动感知 CLI 缓存**：移除主线程高频循环中的未缓存跨进程 IPC（`DockLocator.currentOrientation()` 增加 `3s` 缓存、`NativeTileChannel` 通过 `kill(pid, 0)` `<1µs` 复用活跃图块、`NativeDockTile.c` 缓存 `com.apple.dock.server` Mach 端口并将发送超时由 `100ms` 压缩至 `16ms`），同时为 `Antigravity` / `Codex` 引入基于本地数据库/历史文件 mtime 的活动感知缓存，闲置期后台 CLI 唤醒次数降低约 `65%`。

### Fixed / 修复

- **Unified Cross-Platform `3x / 5x / 20x` Plan Multiplier Engine, `agy 1.5.16` `plan_tier` Sync & `tick()` Multi-Variant Tile Lock**: Unified subscription multiplier detection (`compactPlanBadge` never truncates `3x / 5x / 20x`) and per-`(agent, email)` overrides across **Antigravity / Gemini (`AI Ultra · 5x / 20x`)**, **ChatGPT / Codex (`Pro Lite · 5x` / `Pro · 20x`)**, **Claude (`Max · 5x / 20x`)**, **Cursor (`Pro+ · 3x` / `Ultra · 20x`)**, and **Grok Bot / Grok (`Heavy · 20x`)**; made the Menu Bar plan pill directly clickable to switch multipliers in `<1ms` when a vendor API omits the tier suffix; fixed the `agy 1.5.16` delayed `plan_tier` race & email-isolated cache; and closed the remaining `OverlayManager.tick()` multi-variant `preferredBundleID` omission.  
  **全平台统一 `3x / 5x / 20x` 套餐倍率引擎、`agy 1.5.16` 套餐异步补读与 `tick()` 多变体图块锁定**：统一适配 **Antigravity / Gemini（`AI Ultra · 5x / 20x`）**、**ChatGPT / Codex（`Pro Lite · 5x` / `Pro · 20x`）**、**Claude（`Max · 5x / 20x`）**、**Cursor（`Pro+ · 3x` / `Ultra · 20x`）** 与 **Grok Bot / Grok（`Heavy · 20x`）** 的倍数自动解析与防截断展示；在菜单栏顶部套餐徽章与设置详情均支持一键切换倍率并按「应用 + 邮箱」独立记忆；同步修复 `agy 1.5.16` 切换账号时 `plan_tier` 延迟写入竞态与 `OverlayManager.tick()` 遗漏 `preferredBundleID` 的多变体绘制边界。

---

## [1.3.2] - 2026-11-24

### Fixed / 修复

- **WYSIWYG Dock Water Color (No Forced Amber/Red Override on Dock Icons)**: Removed the hardcoded `<= 30%` amber and `<= 15%` red water-tint overrides inside `NativeIconRenderer` so Dock liquid water and icon badges always stay 100% faithful to your selected custom color or app brand theme color regardless of quota level, while keeping `<= 30%` amber and `<= 15%` red warning bars cleanly inside hover cards, menu bar rows, and Settings cards.  
  **修复低水位强制改变 Dock 水色的问题（颜色选择器 100% 所见即所得）**：移除 `NativeIconRenderer` 在剩余额度 `<= 30%` / `<= 15%` 时强制将整团水体和图标徽标覆盖为黄/红色的逻辑；现在无论余量高低，Dock 水波始终忠实呈现你选择的颜色或应用主题色，低额度变橙/变红预警统一保留在悬停卡片、菜单栏与设置进度条上。
- **Antigravity Real Model Pool Naming (`Claude / GPT`), `Google AI Ultra (5x / 20x)` Tier Badges & `1970-01-01` Epoch Sentinel Fix**: Renamed Antigravity's third-party model pool from the vendor name `"Anthropic"` to its actual model family **`Claude / GPT`** (`Claude / GPT · 周限额`, `Claude / GPT · 5h 限额`, switcher pill `Claude/GPT`), added full `Google AI Ultra (5x)` / `Google AI Ultra (20x)` compact badge (`AI Ultra · 5x` / `AI Ultra · 20x`) and Settings detail tier switcher support (matching `ChatGPT Pro Lite (5x)`), and filtered out Unix epoch `1970-01-01T00:00:00Z` sentinels emitted by `agy` on untouched `100%` weekly/5h pools so they honestly read `未消耗` instead of falsely displaying `即将重置` and bypassing cache.  
  **修正 Antigravity 模型池命名（`Claude / GPT`）、支持 `AI Ultra · 5x / 20x` 档位与 `1970` 时间戳修复**：将 Antigravity 第三方模型池由厂商名「Anthropic」更正为实际模型名 **`Claude / GPT`**；新增 `Google AI Ultra (5x / 20x)` 档位徽章（`AI Ultra · 5x` / `AI Ultra · 20x`）与邮箱副标题完整展示（与 ChatGPT 保持一致，并支持在详情弹窗一键切换 `自动 / 5x / 20x`）；同时过滤 `agy` 对未消耗 `100%` 池返回的 `1970-01-01` 哨兵重置时间，消除误标「即将重置」与重复穿透缓存的问题。

---

## [1.3.1] - 2026-11-23

### Fixed / 修复

- **Strict Product-Boundary Quota Isolation (`Gemini.app` vs `Antigravity`, `Grok.app` vs `Grok Bot`)**: Completely decoupled standalone consumer `Gemini.app` (`com.google.GeminiMacOS`) from `Antigravity.app` (`com.google.antigravity`) and `Gemini CLI` (`cloudcode-pa`), and decoupled consumer `Grok.app` (`com.grokapp.desktop`) from Anysphere's coding agent `Grok Bot.app` (`com.anysphere.sand`). Even under the same Google AI Ultra or xAI subscription, consumer chat apps and developer coding agents maintain separate billing buckets and reset epochs; `GeminiProvider` now parses `gemini.google.com/usage` (`当前用量 / Current usage` + `每周限额 / Weekly limit`) directly with `min(current, weekly)` bottleneck dominance, while `GrokBotProvider` ↔ `CursorProvider` additionally verifies `<= 300s` reset-epoch agreement before sharing unified quota readings.  
  **严格跨产品独立额度池硬隔离（`Gemini.app` vs `Antigravity`、`Grok.app` vs `Grok Bot`）**：彻底解耦消费级 `Gemini.app`（`com.google.GeminiMacOS`）与开发者 `Antigravity.app` / `Gemini CLI` 的算力池，并解耦消费级对话端 `Grok.app`（`com.grokapp.desktop`）与编程智能体 `Grok Bot.app`（`com.anysphere.sand`）的周限额池——即便同属一个 Google AI Ultra 或 xAI 账号，不同产品线亦拥有各自独立的计费桶与重置周期；`GeminiProvider` 现直连解析 `gemini.google.com/usage`（「当前用量」+「每周限额」取 `min` 瓶颈），`Grok Bot` ↔ `Cursor` 互通则额外增加重置时间戳一致性校验（偏差 `<= 5 分钟` 才视为同一合并池）。
- **Chat-Bubble False-Positive Prevention, Console Billing URLs & Multi-Variant Dock Tile Targeting**: `GenericWebUsageProvider` now strips user chat messages, `<pre>`/`<code>` blocks, and `.prose`/`.markdown-body` nodes before quota extraction so percentages discussed inside conversations are never mistaken for account quota, adds `360s` snapshot caching + trailing currency code parsing (`CNY`/`RMB`/`USD`/`元`), updates `Qwen` (`bailian.console.aliyun.com/#/efm/coding_plan`) and `MiniMax` (`platform.minimaxi.com/user-center/payment/balance`) billing URLs, and locks `NativeTileChannel.draw` strictly to the hovered Dock icon's exact `bundleID` when multi-variant apps (`Zed` vs `Zed Preview`, `WorkBuddy` vs `CodeBuddy`) coexist on the Dock.  
  **防对话文本误采、控制台账单直连校准与多变体 Dock 磁贴精准投递**：`GenericWebUsageProvider` 在提取网页额度前自动剥离聊天消息气泡、代码块与 Markdown 正文，杜绝对话中提及的百分比被误判为账户配额，补齐缓存与后置币种单位（`CNY`/`RMB`/`USD`/`元`）识别，校准千问百炼 Coding Plan 与 MiniMax 余额页直达地址；同时令 `NativeTileChannel` 严格锁定鼠标当前悬停的精确 `bundleID`，避免同系多变体应用（如 `Zed` 与 `Zed Preview`）并存时点亮相邻未悬停图标。

---

## [1.3.0] - 2026-11-22

### Added / 新增

- **Cryptographically Signed Remote Push Auto-Updater (`UpdateManager`)**: Added native in-app remote update notifications (menu bar indicator dot, one-click popover banner, and Settings version inspector) backed by Ed25519 digital signatures (`CryptoKit`) + SHA-256 verification over `usage.komorebi.date/updates/latest.json` with automatic GitHub Releases fallback, atomic `/Applications/AgentGauge.app` replacement without Gatekeeper re-quarantine, automatic takeover/cleanup of older `v1.1.0–v1.2.1` memory processes, on-disk bundle replacement hot-restart, evergreen CDN redirects (`_redirects`), and a one-line installer/upgrader (`curl -fsSL https://usage.komorebi.date/install.sh | bash`).  
  **新增 Ed25519 数字签名远程推送热更新系统（`UpdateManager`）**：支持在菜单栏角标、弹窗横幅与设置顶部接收远程版本推送，基于 `CryptoKit` Ed25519 签名 + SHA-256 双重校验静默下载更新包、原子覆盖 `/Applications/AgentGauge.app` 并自动重启（免重复触发 Gatekeeper 弹窗）；同时支持启动自动接管清理 `v1.1.0–v1.2.1` 旧版驻留进程、手动拖入覆盖自动热重启、历史旧链接自动 302 跳转至最新包，以及一行命令覆盖升级（`curl -fsSL https://usage.komorebi.date/install.sh | bash`）。

### Fixed / 修复

- **Antigravity `Gemini` vs `Anthropic` Dual-Pool Isolation & Real Desktop Model Tracking**: Fixed a major cross-pool masking issue where Antigravity's independent `Gemini` (`gemini-5h`, `gemini-weekly`) and `Anthropic` (`3p-5h`, `3p-weekly`) quota pools could hide one another because `agy` CLI reported its own CLI default model rather than the active model in Antigravity Desktop. `AntigravityProvider` now reads the active Desktop conversation model in `<0.5ms` upon Dock hover / Menu Bar wake, aligns `isPrimary` strictly with the limiting bucket, labels untouched rolling `5h` buckets honestly as `未消耗`, and exposes a 4-mode pool selector (`跟随模型` / `双池最低` / `Gemini` / `Anthropic`).  
  **修复 Antigravity 内 `Gemini` 与 `Anthropic` 双独立模型池隔离与真实活跃模型识别**：解决此前依赖 `agy` CLI 默认模型而忽略 Antigravity 桌面端当前实际使用模型（例如 Anthropic 周限仅剩 `2%` 却仍显示 Gemini 池 `63%`）的问题。现支持在鼠标靠近 Dock 或打开菜单栏时以 `<0.5ms` 实时识别桌面端当前对话模型池，严格对齐主读数与高亮行，将未消耗的 `5h` 滚动窗标为 `未消耗`，并在菜单栏与设置卡片提供四档主读数池切换（`跟随模型` / `双池最低` / `Gemini` / `Anthropic`）。
- **Anthropic `Claude` `0..100` Utilization Scaling & Series-Gate Bottleneck Law (`Claude` & `Codex`)**: Fixed a `100×` scaling bug in `ClaudeProvider` when `utilization <= 1.0%` (which previously misread `0.5%–1.0%` used as `50%–100%` used), and enforced `min(5h, 7d weekly)` bottleneck dominance across both `ClaudeProvider` and `CodexProvider` so an exhausted weekly cap is never masked as `100%` after a 5-hour session reset.  
  **修复 Claude 低消耗区间 `100×` 比例跳变及 Claude / Codex 多窗口木桶串联定律**：修复 `ClaudeProvider` 在 `utilization <= 1.0%` 时误按小数放大 100 倍导致刚用 `1%` 就掉成 `0%` 的计算缺陷；并在 `Claude` 与 `Codex` 中统一执行 `min(5h 会话窗口, 7d 周总额度)` 木桶串联规则，杜绝周限额见底但 5 小时窗口重置后假满血显示 `100%` 的误报。
- **Standalone `Gemini`, `Cursor` & `Grok Bot` Pool Isolation, `Dual-Track HUD` & Manual Refresh**: Isolated standalone `Gemini` from Antigravity's `Anthropic` pool, guarded `Grok Bot` ↔ `Cursor` live quota sharing behind strict account-slot verification with single-flight deduplication, fixed `Dual-Track HUD` (`#09`) duplicating the weekly bar instead of rendering `5h + Weekly` (or `Gemini + Anthropic` on Antigravity) with low-quota alert colors, restored the missing progress bar in `.primaryOnly` tooltip mode, added boundary-honest percentage rounding (`0.1%–0.9% → 1%`, `99.1%–99.9% → 99%`), and made Manual Refresh invalidate all in-memory provider caches immediately.  
  **修复独立 `Gemini` / `Cursor` / `Grok Bot` 账号池边界、双轨微仪表与手动刷新缓存穿透**：隔离独立 `Gemini` 应用与 Antigravity 的 Anthropic 池；为 `Grok Bot` 与 `Cursor` 增加严格同账号槽位校验与并发请求合并；修复 `双轨微仪表` 在周限成为瓶颈时双轨重复显示同一数值及低水位不变红的问题；补齐「仅主额度」悬停模式缺失的进度条；引入临界诚实取整（未耗尽不显示 `0%`、已消耗不显示 `100%`），并让手动点击「刷新」立即穿透全部内存缓存。

---

## [1.2.1] - 2026-11-22

### Fixed / 修复

- **Dock icon boundary & inter-icon seam no longer oscillate or blink (`A ↔ B` / `On ↔ Off`)**: Parking the pointer on the midpoint or empty glass gap between two adjacent Dock icons while macOS Dock Magnification is enabled no longer flickers between neighbors. `OverlayManager` previously blended 30Hz live magnified `AXFrame` coordinates with 60Hz unmagnified baseline `cachedDockTiles`, allowing the two coordinate frames to disagree along icon edges. `DockLocator` now classifies all five `AXUIElementCopyElementAtPosition` outcomes (`.matched`, `.dockGap`, `.untrackedItem`, `.outsideDock`, `.openMenu`) under a single-authority 60Hz state machine with a `3.8–5.5pt` Schmitt-trigger interior penetration threshold (`~17pt` total bidirectional deadband) and inter-icon seam hold.  
  **修复 Dock 相邻图标交界与中间缝隙处的来回闪烁跳变问题**：开启 macOS Dock 放大特效时，将鼠标停在两枚相邻图标中间或缝隙处不再发生 `A ↔ B` 反复切换或悬停卡片闪烁。此前 `OverlayManager` 同时混用了 30Hz 实时放大态 `AXFrame` 与 60Hz 未放大基线缓存 `cachedDockTiles`，两套坐标系在图标边缘产生竞争。现重构 `DockLocator` 五态分类状态机（命中受控图标、图标间空隙、非受控图标、离开 Dock、右键菜单），由单一 60Hz 权威状态机配合 `3.8–5.5pt` 施密特触发器（双向约 `17pt` 迟滞死区）与缝隙保持带彻底消除临界震荡。

### Added / 新增

- **Official Website Changelog (`#changelog`) & Repository `CHANGELOG.md`**: Added an interactive bilingual release timeline on [usage.komorebi.date/#changelog](https://usage.komorebi.date/#changelog) and a canonical Keep-a-Changelog file in the repository root.  
  **新增官网更新日志板块（`#changelog`）与仓库 `CHANGELOG.md`**：在产品官网上线中英双语版本演进时间轴，并在仓库根目录维护标准更新日志。

### Changed / 优化

- **Multi-Style Opening in the 62s Product Film & `30+` Ecosystem Framing**: Re-rendered the opening scenes, live Dock demo, and 2×2 draining quartet of the 1080p Remotion film so 6 distinct optical-water indicator styles appear side-by-side right from the start, paired with `30+` continuously expanding AI model & Coding-Plan framing.  
  **升级 62 秒产品宣传片多样式片头与 `30+` 持续扩展矩阵**：重制片头特写、实景 Dock 6 图标同屏混搭与 2×2 四宫格同步放水演示，开篇即呈现顶栏倒计时、像素 LED 点阵、博朗圆弧指针、双轨微仪表、动态反相字与同心 R 角胶囊的自由组合，并将厂商矩阵统一升级为 `30+` 持续接入表述。

---

## [1.2.0] - 2026-11-22

### Added / 新增

- **11 Curated Optical-Water Dock Styles**: Replaced experimental geometric semicircles with 11 pure-icon indicator designs — `Top Timer Scrim` (`截图顶栏时间`), `Dynamic Split` (`动态反相字`), `Micro-Halo Text` (`微晶描边字`), `Concentric R-Corner Dodge` (`同心 R 角避让`), `Aperture Sweep` (`光圈扇叶扫描`), `Pixel LED Matrix` (`像素 LED 点阵`), `Dual-Track HUD` (`双轨微仪表`), `Braun Arc Needle` (`博朗圆弧指针`), `5-Cell Prism Bar` (`底部 5 格晶块`), `Dynamic Micro-Island` (`顶部灵动微岛`), and `Top Energy Brow` (`顶部弧形光眉`) — all sharing the signature 16-bit half-float Metal bubble-refraction water shader (`waterMode = 1.0`).  
  **新增 11 款纯图标精选光学水波样式**：移除早期实验性几何半圆与外白圈边框，定制「截图顶栏时间、动态反相字、微晶描边字、同心 R 角（避让）、光圈扇叶扫描、像素 LED 点阵、双轨微仪表、博朗圆弧指针、底部 5 格晶块、顶部灵动微岛、顶部弧形光眉」11 款纯图标样式，全系共享招牌双层折射气泡水波。
- **First-Class API Currency Balances & Expanded Native Providers**: Added `balanceDisplay` and `dockBalanceShort` to `QuotaSnapshot` for currency-denominated API balance pools (`DeepSeek` and `Kimi` `¥` / `$` balances, e.g. `¥28.50` in cards and `¥29` on Dock tiles), local `GitHub Copilot` quota via `gh api /copilot_internal/user`, `Windsurf` local `state.vscdb` Protobuf parsing, `MiniMax` Coding Plan support, and complete `256×256` bundled fallback icons.  
  **新增官方 API 货币余额一等公民展示与多家原生 Provider**：支持 DeepSeek / Kimi 官方货币余额池（悬停卡片显示精确 `¥28.50`、Dock 图标显示紧凑 `¥29`），新增 VS Code (Copilot) 本地 `gh` 配额读取、Windsurf 本地 Protobuf 状态解析、MiniMax 接入，并内置全量 `256×256` 高清离线兜底图标。

### Changed / 优化

- **First-Principles Metering Catalog Purification (Zero Fake `100%`)**: Audited the entire app catalog and purged non-metered local browsers, orchestrators, and BYOK/offline shells (`Kaze`, `Multica`, `Muse`, `ChatCut`, `Ollama`, `LM Studio`, etc.). Unauthenticated providers strictly return `remainingPercent = nil` rather than fabricating `100%`.  
  **第一性原理配额目录提纯与「零假 100%」铁律**：全面核查并剔除本地浏览器、编排器与无计费体系的 BYOK 空壳客户端，严格聚焦拥有真实订阅配额、Coding Plan 积分与官方 API 余额的模型厂商；未登录或无凭证时绝不伪造 `100%`。
- **Gravity-Stabilized Liquid Physics & Adaptive Low-Water Contrast**: Removed async `AX` writes to `lastCursorX`/`tiltVel`, locked gravity equilibrium `targetTilt = 0`, tuned near-critical spring damping (`stiffness = 20, damping = 8.4`, wave speed `1.12×`), and boosted scrim contrast on white/light icons (`ChatGPT`, `Antigravity`) at low water (`14%–24%`).  
  **重力稳态液面物理与浅色图标低水位对比度增强**：消除异步坐标回写引发的水面抖动，锁定水平重力平衡态与近临界阻尼弹簧，并为纯白/浅色图标在 `14%–24%` 低水位区间自动加深底衬可读性。
- **Zero-Power Sleep & Self-Healing Mach IPC**: Added `NSWorkspace` sleep/screen-lock suspension, a 5-second `NativeTileChannel` Mach IPC circuit breaker (`3` consecutive `kern_return_t` errors), strict DNS label-boundary cookie matching in `WebUsageFetcher`, and deterministic `SIGTERM → SIGKILL → waitUntilExit` subprocess reaping.  
  **合盖休眠零功耗与底层自愈防护**：新增系统睡眠/锁屏自动挂起唤醒、Dock 图块 Mach 通道 5 秒断路自愈、严格 DNS 域名边界 Cookie 匹配及子进程确定性回收。

### Fixed / 修复

- **Restored Antigravity & Gemini `AI Ultra` Plan Tier Detection**: Replaced raw `openpty` (which lacked a controlling TTY for Ink's TUI) with unbuffered `/usr/bin/script -q -F /dev/null` + `/credits` header redraw, pure-Swift scalar ANSI stripping, `AntigravityCLISingleFlight` actor deduplication, and a 24h per-account `UserDefaults` tier cache.  
  **修复 Antigravity 与 Gemini `AI Ultra` 订阅套餐等级识别**：采用无缓冲 `script -q -F` 伪终端配合纯 Swift 标量状态机剥离 ANSI 控制序列，并引入 `AntigravityCLISingleFlight` 并发合并与 24 小时账号级缓存。
- **Eliminated ChatGPT White-Squircle Seam**: Resolved a horizontal optical discontinuity across bright white app icons in `NativeIconRenderer`.  
  **修复 ChatGPT 纯白图标断层问题**：消除亮白底色图标在水线过渡处的断层伪影。

---

## [1.1.2] - 2026-11-21

### Changed / 优化

- **120Hz Critically-Damped Horizontal Hover Rail & Per-App Anchor Lock**: Decoupled `NSHostingView` intrinsic content sizing from `NSPanel` frame origin calculation so `bottomY` stays locked to a single horizontal rail across the Dock (eliminating vertical jumps when switching between `Grok Bot` and `WorkBuddy`), and locked `centerX` per hovered app once AX-confirmed so Dock magnification breathing never wobbles the card.  
  **120Hz 悬停卡片水平导轨锁定与放大防抖**：将 SwiftUI 自适应尺寸测量与 `NSPanel` 锚点定位彻底解耦，左右切换不同高度卡片时底边严格锁定同一水平导轨；并在单应用 AX 确认后锁定水平中心，彻底消除 Dock 放大微呼吸导致的卡片晃动。
- **Unified Website Utility Capsule & Open-Source Documentation**: Unified the GitHub + Language switcher capsule in the navbar, added asset cache-busting, published bilingual `README.md` / `README.zh-CN.md`, and licensed under MIT.  
  **官网导航胶囊整合与开源双语文档**：统一顶部导航栏 GitHub 与语言切换胶囊组件，补充中英双语 README 图文架构说明与 MIT 开源协议。

---

## [1.1.0] - 2026-11-20

### Added / 新增

- **Native macOS 26 Tahoe Release & 16-Bit Half-Float Metal Dock Shader**: Real-time dual-wave optical liquid rendering (`~1.7 ms`/frame), 24 refracting micro-bubbles, low-water auto-dodge, `0%` CPU/GPU cost when away from the Dock, and crash-safe `AgentGaugeCleanup` icon restoration daemon.  
  **macOS 26 Tahoe 原生首发与 16-bit 半精度 Metal 液态着色器**：单帧约 `1.7 ms` 实时双层波浪与微泡色散折射渲染、低水位自动避让、离开 Dock 即刻零占用休眠，以及 `AgentGaugeCleanup` 异常退出自动还原守护进程。
- **Unified Menu Bar Dashboard, Settings Workbench & Interactive Website**: Single-piece Liquid Glass menu bar popover (`MenuBarPopoverView`), live badge customization studio, WebGL shader port (`Liquid Lab`), and 62-second 1080p Remotion product film at [usage.komorebi.date](https://usage.komorebi.date).  
  **菜单栏全局看板、原生设置工作台与交互式官网**：一体成型液态玻璃菜单栏弹窗、实时水位样式工作台，以及搭载浏览器实时 WebGL 液态实验室的产品官网。
