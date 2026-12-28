<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Website/assets/icons/nous-dark.png" />
    <img src="Website/assets/icons/nous.png" width="116" height="116" alt="Nous 图标" />
  </picture>
  <h1>Nous</h1>
  <p>
    <strong>AI 额度，清澈如水。</strong><br />
    将 Mac Dock 里的每一款 AI 应用与编程智能体，变成一枚实时流动的原生 Metal 液态仪表——悬停即见分模型余量，顶部菜单栏全局一触即达。
  </p>

  <p>
    <a href="https://usage.komorebi.date/#changelog"><img src="https://img.shields.io/badge/版本-v3.1.2-141413?style=flat-square" alt="Release v3.1.2" /></a>
    <img src="https://img.shields.io/badge/系统-macOS%2026%20Tahoe%2B-3d3c39?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 Tahoe+" />
    <img src="https://img.shields.io/badge/引擎-Swift%206%20%C2%B7%20Metal-587ba3?style=flat-square" alt="Swift 6 + Metal" />
    <img src="https://img.shields.io/badge/已支持-90%20款主流%20AI%20服务与网关-478577?style=flat-square" alt="90 款主流 AI 服务与网关" />
    <a href="./LICENSE"><img src="https://img.shields.io/badge/开源协议-MIT-77756f?style=flat-square" alt="MIT License" /></a>
  </p>

  <p>
    <a href="./README.md">English</a> · <strong>简体中文</strong> · <a href="https://usage.komorebi.date/?lang=zh">产品官网</a> · <a href="https://usage.komorebi.date/?lang=zh#changelog">更新日志</a> · <a href="https://usage.komorebi.date/downloads/Nous-macOS.dmg">下载安装包</a>
  </p>

  <br />
  <a href="https://usage.komorebi.date/?lang=zh">
    <img src="docs/assets/hero-dock.jpg" width="100%" alt="Nous 原生 macOS Dock 液态水位与悬停额度卡片" />
  </a>
</div>

<br />

## 为什么做 Nous？

别再挨个点开五六个应用和网页后台，才在写代码写到一半时发现额度早已见底。**Nous** 把所有 AI 工具的剩余配额，放在你目光本就停留的地方——**macOS 的 Dock 栏与顶部菜单栏**。

鼠标轻轻掠过 Dock 上的 AI 应用图标，16 位半精度 Metal 管线即刻唤醒双层液态水面：波浪随指针惯性轻晃，微泡在水下折射微光，百分比数字穿过水线时自动完成光学反相，上方液态玻璃卡片以 120Hz 丝滑跟随鼠标，一眼看清订阅套餐、5 小时/周限额、各模型独立进度与重置倒计时。移开鼠标，渲染即刻休眠，闲置占用严格归零。

---

## 核心体验一览

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/hero-dock.jpg" width="100%" alt="120Hz 丝滑跟随悬停卡片" />
      <p><strong>120Hz 悬停卡片 · 分模型明细</strong><br />订阅等级徽章（AI Ultra / Pro Lite · 5x / Max 20x 等）、主窗口额度、周限额与各模型独立进度条收进同一张原生液态玻璃卡片。低于 <code>30%</code> 自动转琥珀色预警，低于 <code>15%</code> 亮红提醒。</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/menubar-dashboard.jpg" width="100%" alt="顶部菜单栏全局看板" />
      <p><strong>菜单栏里的全局看板</strong><br />点击系统顶部菜单栏的水位图标，左侧纵览全部已监控应用与活跃绿点，右侧实时联动多模型进度条，鼠标上下滑过即可丝滑切换，支持单应用独立暂停与一键刷新。</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/liquid-styles.jpg" width="100%" alt="11 种精选光学水波样式与低水位避让" />
      <p><strong>11 种精选样式 · 全系光学水波</strong><br />涵盖截图顶栏时间、动态极性反相字、光圈扇叶扫描、像素 LED 点阵、博朗圆弧指针与低水位避让——统一搭载招牌微泡折射液态着色器。</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/apps-matrix.jpg" width="100%" alt="支持 90 款主流 AI 服务、大模型与自建网关" />
      <p><strong>90 款 AI 服务与自建网关 · 持续扩展</strong><br />完整覆盖 37 款 Coding Agent / AI IDE、34 款主流大模型订阅与 19 款 API 余额 / 自建网关，同时内置 44 个官方状态页故障监控、耗尽速率预测、脱敏连接诊断与 <code>--json</code> CLI 输出。</p>
    </td>
  </tr>
</table>

---

## v3.1.2 更新亮点（完整记录见 [CHANGELOG.md](./CHANGELOG.md)）

**切换账号与 Token 花费统计。** 切换 Codex 账号时保留历史记录，清除上一账号的合计。「今天」的花费按本地午夜更新，同一会话改名归档后只统计一次。Pi 日志追加后的刷新更快，重新登录也不会被上一次的浏览器回调打断。

<details>
<summary>往期更新</summary>

**v3.1.1**

**10 国语言与微缩景深切换器。** 客户端与官网同步支持简体中文、English、日本語、Deutsch、Español、Français、Português、Türkçe、العربية、हिन्दी 共 10 种语言。在设置窗底栏胶囊或「通用 → 界面与运行 → 语言」即可展开滚轴胶囊，切换语言时升起对应国家的 2 秒微缩景深画卷，配合 360° 经线地球仪与顶栏导航逐字翻转动画。

**v3.0.2**

**旧版升级后，Dock 和访达都显示 Nous。** 标准位置的旧版会在空闲时自动改名并重新打开，原有账号、用量记录、余额和图标选择保持不变；「监控预警」命令跟随实际安装路径。

**v3.0.1**

**更新后打开设置，Dock 自动恢复你选的图标。** 打开 Token 花费、登录窗口或重新点选同一款时，也会重新应用图标。

- **截图隐私。** 平时直接显示邮箱。检测到系统截图时，菜单栏、Dock 看板、设置和花费明细会临时显示动态编号，截图结束或取消后恢复。即时截屏和部分第三方工具可能来不及触发打码，分享前请检查截图。
- **四款圣诞图标排在一起。** 在「通用 → Dock 图标」里可以找到圣诞、星铃、暖绒和冰晶。没有固定图标的用户继续跟随版本。

**v3.0.0**

**AgentGauge 现在叫 Nous。** 竖琴是它的新标志。升级后，原来的监控应用、账号、用量、余额和偏好都会保留，无需重新配置。

- **一眼看清额度。** 概览里的套餐名牌纵向对齐。菜单栏把应用名称和账号分行展示，长邮箱也能给 Pro、Ultra 和倍率留出位置。
- **导航移到顶部。** 概览、外观、Token 花费、监控预警和通用依次排开。喜欢侧边栏，可以在「通用 → 设置导航」切换。已有的布局选择会保留。
- **换一枚 Dock 图标。** 在「通用」里点开图标名称，预览并选择 23 款图标。这一版默认用圣诞款。选定一款后，后续更新会保留你的选择。
- **切换更连贯。** 菜单栏面板从图标下方展开，再次点击即可收起。切换额度、花费和统计时段时，内容与数字一起过渡。
- **自己决定何时更新。** 开启自动检查后，如发现新版满三天仍未安装，打开设置概览时会看到一张提醒卡。可以稍后再看，同一版本一周最多提醒一次。

- **多账号切换无损保留、Codex 官方主页对齐、全模型 100% 计费覆盖与 `O(1)` 极速引擎（`v2.2.1`）**：毫秒级识别 ChatGPT / Codex、Antigravity、Claude Code、Gemini CLI、Grok 与 WorkBuddy 账号切换（切至未消耗新号即刻识别置顶，旧号历史花费与付费套餐等级永久保留累加）；新增 Codex 官方个人主页每日/累计用量对齐，找回轮转与跨端历史消耗且零重算；补齐全部 16 类客户端与新模型牌价折算（Codex 历史按日模型拆解、Hermes `cache_read_tokens` 完整找回、Grok 轮次折算、Kimi `config.toml` 默认模型关联、Antigravity 内部模型别名与 WorkBuddy MiMo/混元模型），菜单栏「按账号」同步并列展示 Token 与金额；引入启动快照预热（零转圈秒开）、后台五档时间跨度预构建（`0.001 ms` `O(1)` 切换）、纯 POSIX `opendir/readdir` `35 ms` 极速热扫、零分配全局鼠标监听与全账本 `0600` 权限保护。
- **60 款精选轻量矢量菜单栏图标、纯 AppKit 侧边快选、零延迟切换与全入口醒目更新提示（`v2.2.0`）**：内置 60 款手工精选单色矢量 SVG 模板图标（含专属冒热气咖啡壶）与默认液态量规，支持任意导入自定义图标及「小 / 标准 / 大」实时比例切换；右键顶部图标展开纯 AppKit 视觉面板（6×2 常用快选 + 实时比例条 + 侧边展开 8×8 零滚动矩阵，单击即时预览、双击关闭），设置页统一改为右侧锚定弹窗；补全左上角原生 `AgentGauge` 应用菜单（含动态「检查更新…」）、版本号旁交互状态胶囊、设置与菜单栏高亮更新横幅及顶部珊瑚红更新点；彻底根治 `@Published` `willSet` 点击不换与悬停卡顿，采用赋值后同步 `didChange` + `@2x` 预着色 `CGImage` 脏矩形局部重绘（悬停 `< 0.1ms`，全量绘制提速 3.1 倍）。
- **多账号持久化计费账本、Antigravity WAL 修复、90/90 全量图标与 ⌘V 粘贴修复（`v2.1.0`）**：按 `thread_id` 零重算回补 Codex 历史数据库，修复关闭态 WAL 模式 Antigravity IDE/CLI 数据库漏读，新增 **WorkBuddy** 与 **Grok CLI / Build** 解析（扩展至 16 类客户端）及 2026 主力模型牌价；上线永不遗忘的多账号分类账本、菜单栏「按工具 / 按账号」切换与「今年」统计；补齐全部 90/90 高清品牌图标，彻底修复全局 `⌘V` 粘贴并加速 DeepSeek 直连识别与多核并行扫描；同步整合 Grok Build v3.33+ 加密凭据解密、`Gemini.app` 原生用量面板直读与 Codex CLI 失效软链自愈。
- **本地 Token 花费统计引擎、菜单栏「花费」标签与透明审计详情窗（`v2.0.0`）**：100% 本地解析 `Claude Code`、`Codex`、`Antigravity`、`Antigravity CLI`、`Gemini CLI`、`OpenCode`、`Kimi Code`、`Hermes`、`Pi Agent`、`Cline / Roo`、`Qwen Code`、`Factory Droid`、`Amp` 与 `OpenClaw` 共 14 类客户端本地日志；支持阶梯与缓存计费、USD/CNY 切换、菜单栏居中 `额度 | 花费` 切换（`今日 · 7天 · 30天 · All`）与独立毛玻璃明细/审计窗口（每日/每小时柱图、90 天热力图、逐源去重透明审计），并借助增量二进制文件缓存（`TokenSpendFileCache`）与后台预热实现十余 GB 日志约 325 ms 温刷与 `0 ms` 秒开。
- **90 款 AI 服务与自建网关、44 官方状态源、耗尽预测与 `--json` CLI（`v2.0.0`）**：全面扩展至 37 款编程智能体/IDE、34 款大模型订阅与 19 款 API 余额/自建网关（`sub2api`、`New API`、`LiteLLM`、`Bifrost`、`LLM Proxy`、`OpenAI Platform`、`xAI API`、`Vercel AI Gateway`、`SiliconFlow` 等），内置 44 个官方服务状态页聚合、耗尽速率预测、按需本地通知（默认关闭）、`0600` 凭据保险箱、一键脱敏诊断与 `--json` CLI 输出；同时精简设置页冗余的「水波动态」静止选项，默认固定灵动水波（继续尊重系统减弱动态效果）并将设置窗高度收紧至 `556pt`。
- **Kimi Code 桌面端 Dock 识别、`Grok Build (Cursor)` 自适应与默认浏览器直连同步（`v1.4.1 – v1.4.3`）**：补全 `com.kimi.code.desktop` 首位主 ID 并打通 `/coding/v1/me` 昵称与套餐等级识别；升级 Cursor 槽位为智能自适应 `Grok Build (Cursor)` 并支持与独立 `Grok Bot` 双图标并存；升级默认浏览器无痕直连登录同步、磁盘权限自动接续与子进程环境净化。

- **新增 Kimi Code 独立适配与通栏博朗刻度设置界面（`v1.4.0`）**：新增 Kimi Code 编程智能体三通道真实额度监测（本地 OAuth 文件锁续期、`KIMI_CODE_API_KEY` 与控制台 `FEATURE_CODING` 同步），与 Moonshot 开放平台余额严格隔离并执行 `min(5h, 7d 周限)` 短板定律；设置窗口升级为 436pt 柔圆通栏单列列表 + 10 格博朗刻度条 + 色环微标 + 底置应用选择栏 + 丝滑运行日志抽屉，并全面启用 macOS 26 Tahoe 原生 Liquid Glass 开关与滑块。
- **v1.3.7** 仅安装新版 ChatGPT.app 或 Codex.app 时，AgentGauge 也能通过应用内置的 CLI 读取 Codex 额度。 Dock 水位图标、悬停卡片、菜单栏和设置会跟随已安装应用选用的 Codex 图标。 授予辅助功能权限后，Dock 悬停监测会自动开启；撤销时停止，再次授权即可恢复，无需重启 AgentGauge。
- **v1.3.6** 在终端通过版本管理器安装的 Codex 和 agy 现在可以在 AgentGauge 中读取额度。Codex 的额度和套餐信息使用同一个账号目录。设置卡片在探测失败后显示具体原因，例如找不到可执行文件或需要登录 Codex。Antigravity 会读取 CLI 退出前写入的最后一份额度。
- **菜单栏套餐矿石铭牌高对比度修复（`v1.3.5`）**：移除 macOS 26 Tahoe 上会剥离胶囊深色背景的 `Menu(.borderlessButton)` 包装，改用原生按钮保留完整矿石阳极氧化铭牌并弹出原生 `NSMenu` 一键切换倍率。
- **全仓安全、并发与多账号隔离深度加固（`v1.3.4`）**：全链路（OTA / GitHub 回退 / `install.sh`）强制 Ed25519 + SHA-256 验签与内核级 `renamex_np` 原子交换自动回滚；修复 `WebUsageFetcher` 队列卡死、`NativeDockTile.c` bootstrap 端口泄漏并将 Dock IPC 迁出主线程配合失败补偿释放；全面加固 `Cursor ↔ Grok Bot`、Antigravity 缺池、Gemini CLI 缓存与按账号倍率隔离，并将交付 ZIP 内包核验强制接入发布流程。
- **全平台 `3x / 5x / 20x` 倍率引擎、零阻塞 Dock 悬停优化与自动化测试门禁（`v1.3.3`）**：统一 Antigravity / Gemini（`AI Ultra · 5x / 20x`）、ChatGPT / Codex（`Pro Lite · 5x` / `Pro · 20x`）、Claude（`Max · 5x / 20x`）、Cursor（`Pro+ · 3x` / `Ultra · 20x`）与 SuperGrok（`Heavy · 20x`）倍率识别与按邮箱独立记忆，菜单栏套餐徽章可直接一键切换；修复 `agy 1.5.16` 异步 `plan_tier` 竞态；彻底消除 60Hz/30Hz Dock 主线程高频 IPC 阻塞并将闲置期 CLI 唤醒降低约 65%；同步沉淀 `AGENTS.md`、单一 `VERSION` 源、`swift test` 离线单测与 `Scripts/verify_release.sh` 发布门禁。
- **水色所见即所得、`Claude / GPT` 真实模型名与 `AI Ultra · 5x / 20x` 档位（`v1.3.2`）**：Dock 水波与图标徽标始终忠实呈现你选定的水色或应用主题色（低额度变橙/红提醒统一留在悬停与面板进度条上）；Antigravity 第三方池更正为实际模型名 **`Claude / GPT`**；新增 `AI Ultra · 5x / 20x` 档位徽章与一键标注；修复未消耗满血池因 `1970-01-01` 哨兵时间戳误显示「即将重置」并反复穿透缓存的问题。
- **跨产品独立额度池硬隔离与防误采校准（`v1.3.1`）**：彻底解耦消费级 `Gemini.app`（专属解析 `gemini.google.com/usage` 当前用量 + 每周限额）与 `Antigravity` 开发者算力池，解耦消费级对话应用 `Grok.app` 与编程智能体 `Grok Bot` 周额度池，为 `Cursor` ↔ `Grok Bot` 增加重置时间戳一致性校验，自动剥离网页聊天消息与代码块防误判，并锁定多变体应用（`Zed` / `Zed Preview`、`WorkBuddy` / `CodeBuddy`）按当前悬停图标精准渲染。
- **Ed25519 数字签名远程推送热更新（`v1.3.0`）**：新增应用内远程更新推送、菜单栏与设置页一键静默下载覆盖并自动重启（基于 `CryptoKit` Ed25519 + SHA-256 双重校验，升级免重复触发系统拦截弹窗），同时自动接管清理旧版后台进程。
- **第一性原理多算力池隔离与木桶串联引擎（`v1.3.0`）**：精准分离 Antigravity 内独立的 `Gemini` 与 `Anthropic` 模型限额池，支持 `<0.5ms` 桌面端活跃模型自动识别与四档读数池一键切换（`跟随模型` / `双池最低` / `Gemini` / `Anthropic`）；修复 Claude 低用量区间比例缩放缺陷，在 Claude 与 Codex 中统一执行 `min(5h, 周限)` 木桶串联定律，升级 `双轨微仪表` 低水位预警，并支持手动刷新全量穿透缓存。
- **Dock 相邻图标缝隙零闪烁施密特防抖（`v1.2.1`）**：重构单一权威 60Hz `DockAXHitOutcome` 五态分类状态机，引入 `3.8–5.5pt` 施密特触发器迟滞死区（双向约 `17pt`）与空隙保持带，彻底消除开启 Dock 放大时鼠标停在两图标交界或缝隙处的来回闪烁跳变。
- **11 款纯图标精选指示样式 + 统一光学水波**：定制「截图顶栏时间、动态反相字、微晶描边字、同心 R 角避让、光圈扇叶扫描、像素 LED 点阵、双轨微仪表、博朗圆弧指针、底部 5 格晶块、顶部灵动微岛、顶部弧形光眉」，全系共享招牌微泡折射水波与浅色图标低水位自适应增强。
- **重力稳态 120Hz 水波物理与悬停水平导轨**：消除异步位移抖动，升级临界阻尼水面恢复，左右横滑时悬停卡片严格沿水平导轨丝滑平移、绝不上下跳动。
- **30+ 主流模型与套餐直连 & API 余额一等公民**：聚焦真实订阅与计费厂商并持续扩展；新增 DeepSeek / Kimi 官方货币余额池（如 `¥28.50`）、GitHub Copilot、Windsurf 本地状态与 Antigravity `AI Ultra` 套餐等级自动识别。
- **合盖休眠零功耗与自愈式底层防护**：新增系统睡眠/锁屏自动挂起、Dock 图块 Mach 通道 5 秒断路自愈及子进程确定性回收。

</details>

---

## 下载与安装

### 方式一：直接下载安装包（`.dmg`）

- **官网全球 / 国内高速直链（Cloudflare CDN 推荐）**：[**Nous-macOS.dmg**](https://usage.komorebi.date/downloads/Nous-macOS.dmg)（`v3.1.2`，Apple Silicon）
- [GitHub 历史版本](https://github.com/HazelKahlil/AgentGauge/releases)
- **终端一行命令安装 / 旧版直接覆盖升级**：
  ```bash
  curl -fsSL https://usage.komorebi.date/install.sh | bash
  ```

默认安装路径为 `/Applications/Nous.app`。旧版从 `/Applications/AgentGauge.app` 迁移时，会保留应用标识和数据目录。遇到同名应用、目录不可写或自定义路径时，保留原安装。

1. 打开 `Nous-macOS.dmg`，将 **Nous**（`Nous.app`） 拖入 `/Applications`（若从 `v1.1–v1.2.1` 旧版升级，也可直接双击镜像内的 `双击一键覆盖旧版.command`；升至 `v1.3.0+` 后均支持菜单栏一键远程推送更新）。
2. 首次启动时按系统提示授予一次 **辅助功能（Accessibility）** 权限，以便识别 Dock 悬停。
3. *(可选)* 若首次打开时遇到 macOS Gatekeeper 开发者验证提示，可在「系统设置 → 隐私与安全性」中点击**仍要打开**，或在终端执行：
   ```bash
   xattr -cr /Applications/Nous.app
   ```

### 方式二：从源码编译

环境要求：**macOS 26 Tahoe 或更新版本**，已安装 **Swift 6.0 / Xcode Command Line Tools**：

```bash
git clone https://github.com/HazelKahlil/AgentGauge.git Nous
cd Nous

# 编译 Release 版本并安装至 /Applications/Nous.app
./Scripts/build_app.sh

# 打包可分发的 DMG 安装镜像（输出至 Website/downloads/）
./Scripts/package_dmg.sh
```

---

## 已支持的 AI 服务、大模型与自建网关（共 90 款）

| 类别 | 数量 | 支持厂商、官方客户端与网关 |
| :--- | :---: | :--- |
| **Coding Agent & AI IDE** | **37** | ChatGPT / Codex, Antigravity, Claude, Grok Build (Cursor), Grok Bot, Kimi Code, Windsurf, WorkBuddy, Trae, Kiro (`kiro-cli` ACP), VS Code (Copilot), Gemini CLI, Grok CLI, Qoder, Zed, Warp, Devin, IntelliJ IDEA, PyCharm, WebStorm, JetBrains AI, OpenCode Go, Cline Pass, Factory (Droid), Kilo Code, Augment Code, Amp, Codebuff, Command Code, v0, Open Design, IBM Bob, GitKraken AI, xKiro, DevPass, HelmCode, TypeSafe |
| **自研大模型与消费订阅** | **34** | Gemini, Grok, DeepSeek, Kimi, 智谱 GLM (中国站), Z.ai (国际站), 阿里云百炼 Coding Plan (Qwen), 阿里云 Token Plan, Qwen Cloud, 豆包 / 火山方舟, MiniMax (国际/国内双站), 阶跃星辰 StepFun, 小米 MiMo, Perplexity, Le Chat (Mistral), Manus, Poe, Notion AI, Raycast AI, T3 Chat, Abacus.AI, LongCat, ZoomMate, DimAgent, Ollama Cloud, Hugging Face, Synthetic, ElevenLabs, Chutes, Nous Portal, Sakana AI, Replicate, V2EX AI, Aixy |
| **API 余额与自建网关** | **19** | sub2api, New API, LiteLLM, Bifrost, LLM Proxy, OpenAI Platform, xAI API, Vercel AI Gateway, SiliconFlow (国际站 / 中国站), DeepInfra, Venice AI, Hyper (Charm), Atlas Cloud, Neuralwatt, ClawRouter, TrustedRouter, ZenMux, Tripo 3D |

### 进阶额度监控能力
- **本地 Token 花费统计与口径审计（16 类客户端）**：纯本地零上传解析多客户端会话日志，支持 Codex 历史库回补、Antigravity WAL 数据库只读恢复与永不遗忘的多账号分类账本；内置 2026 主力模型阶梯/缓存单价与多核增量缓存，菜单栏支持 `今日 · 7天 · 30天 · 今年 · All` 与 `按工具 / 按账号` 视图切换，并可打开原生居中毛玻璃明细与审计窗口查看热力图、多账号卡片与逐源去重核对。
- **44 个官方服务状态页实时聚合**：覆盖 12 类官方状态平台（Statuspage、incident.io、Flashcat、Better Stack、Instatus、Upptime、Gatus、UptimeRobot、OpenCode、DeepInfra、IBM Bob、Google Cloud），按 Feed 去重缓存（5 分钟 TTL）。
- **耗尽速率预测（Burn-Rate Forecast）**：针对报告真实周期长度的限额窗口自动估算预计耗尽剩余时间，在菜单栏、悬停卡片与详情页提前预警。
- **按需本地通知预警（默认关闭）**：支持低额度阈值、额度满血重置恢复、连续探测失败与官方服务故障四类去重提醒。
- **零泄密凭据保险箱与脱敏连接诊断**：API Key / 网关地址 / 会话 Cookie 独立保存于 `0600` 本地文件；详情页可一键复制自动抹除 Token、Authorization 与邮箱的诊断报告。
- **脚本友好 CLI 输出**：`/Applications/Nous.app/Contents/MacOS/Nous --json [--agent <id>]` 或 `NousProbe --json [--agent <id>]` 零网络秒级输出最新非敏感额度快照，方便接入 tmux、SketchyBar 与终端状态栏。

---

## 隐私边界与架构审计

Nous 从底层设计上坚持 **100% 本地运行、源码完全可审计**：

| 安全关切 | Nous 的实现边界 | 对应源码路径 |
| :--- | :--- | :--- |
| **零云端同步 · 零遥测上报** | 无需注册 Nous 账号，不接入任何第三方统计 SDK，不向任何外部服务器上传配额或凭证。 | `Sources/NousCore/Providers/` |
| **为什么需要辅助功能权限？** | Nous 用辅助功能判断指针悬停在哪个 Dock 图标上。在系统允许时，Nous 还会识别截图快捷键，以便临时隐藏邮箱。不会保存按键内容或截取屏幕图像。 | `Sources/NousCore/NousStore.swift` |
| **绝不永久修改应用图标** | 液态水位为实时 GPU 图块叠加层（Metal 单帧约 `1.7 ms`），不改动原 `.app` 包内资源；退出即刻复原，并内置 `NousCleanup` 守护进程防止异常退出残留。 | `Sources/CNativeDockTile/` · `Sources/NousCleanup/` |
| **离开视线即零占用** | 仅在指针悬停 Dock 时运行渲染循环；鼠标移开后立即挂起休眠。 | `Sources/NousCore/` |

---

## 目录结构

```text
Nous/
├── Sources/
│   ├── CNativeDockTile/      # macOS 原生 Dock 图块底层桥接
│   ├── NousCore/       # 16-bit 半精度 Metal 液态着色器、状态存储与 90 款服务 Provider / 监控引擎
│   ├── NousApp/        # 菜单栏全局看板 (MenuBarPopoverView)、悬停卡片与设置工作台
│   ├── NousCleanup/    # 崩溃安全的原生 Dock 图标自动还原守护进程
│   └── NousProbe/      # 命令行诊断与图块渲染校验工具
├── Website/                  # 中英双语产品官网与 WebGL 实时液态着色器移植版 (usage.komorebi.date)
├── Promo/                    # Remotion 62 秒 1080p 产品宣传片工程
└── Scripts/                  # Release 构建脚本 (build_app.sh) 与 DMG 打包脚本 (package_dmg.sh)
```

---

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源发布。  
文中提及的所有第三方产品名称、商标与应用图标均归其各自所有者所有。
