/* Nous website · native macOS 26 Tahoe interactive experience */
(function () {
  "use strict";

  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const motionPreference = window.matchMedia("(prefers-reduced-motion: reduce)");
  let reduceMotion = motionPreference.matches;
  const I18N = window.AG_I18N;
  const ASSET_V = window.AG_CONFIG.version;
  const ICON = (id) => `assets/icons/${id}.png?v=${ASSET_V}`;
  const DEFAULT_LIQUID_SVG = `<svg viewBox="0 0 18 18" fill="none"><defs><clipPath id="mbc_d"><rect x="2.95" y="2.95" width="12.1" height="12.1" rx="2.5"/></clipPath></defs><rect x="1.8" y="1.8" width="14.4" height="14.4" rx="3.6" stroke="currentColor" stroke-width="1.4"/><g clip-path="url(#mbc_d)"><path d="M2.2 8.2C6.2 6.2 11.2 10.2 15.8 8.4" stroke="currentColor" stroke-opacity=".5" stroke-width="1.05"/><path fill-rule="evenodd" fill="currentColor" d="M2 16V9.8c4.4 1.8 9.4-2.4 14-.4V16zM5.5 12.75a1.15 1.15 0 102.3 0 1.15 1.15 0 10-2.3 0z"/></g></svg>`;
  const renderMbGlyph = (id) => {
    if (id === "default") return DEFAULT_LIQUID_SVG;
    const u = `assets/menubar-icons/${id}.svg?v=${ASSET_V}`;
    return `<span class="mb-mask-ico" style="-webkit-mask-image:url('${u}');mask-image:url('${u}')"></span>`;
  };

  /* ------------------------------------------------------------------ All 90 supported AI Coding Agents, Foundation Models & Gateways */
  const APPS = [
    ["codex", "ChatGPT / Codex", "c", "#3E8C79"],
    ["antigravity", "Antigravity", "c", "#5479B2"],
    ["claude", "Claude", "c", "#AD6E54"],
    ["cursor", "Grok Build (Cursor)", "c", "#7165AD"],
    ["grokbot", "Grok Bot", "c", "#B37452"],
    ["windsurf", "Windsurf", "c", "#428E85"],
    ["workbuddy", "WorkBuddy", "c", "#498596"],
    ["kimicode", "Kimi Code", "c", "#4B749F"],
    ["trae", "Trae", "c", "#4C9468"],
    ["kiro", "Kiro", "c", "#7C62AD"],
    ["vscode", "VS Code (Copilot)", "c", "#4878A8"],
    ["qoder", "Qoder", "c", "#6368A8"],
    ["zed", "Zed", "c", "#4A6FA5"],
    ["warp", "Warp", "c", "#4A86A8"],
    ["devin", "Devin", "c", "#458C86"],
    ["intellij", "IntelliJ IDEA", "c", "#AD5F6E"],
    ["pycharm", "PyCharm", "c", "#4A9476"],
    ["webstorm", "WebStorm", "c", "#468996"],
    ["geminicli", "Gemini CLI", "c", "#4E78B5"],
    ["grokcli", "Grok CLI", "c", "#6D798A"],
    ["jetbrainsai", "JetBrains AI", "c", "#9C5E7B"],
    ["opencodego", "OpenCode Go", "c", "#4B867A"],
    ["commandcode", "Command Code", "c", "#5579A8"],
    ["clinepass", "Cline Pass", "c", "#5E72A8"],
    ["dimagent", "DimAgent", "c", "#62739E"],
    ["factory", "Factory (Droid)", "c", "#8C6D58"],
    ["kilocode", "Kilo Code", "c", "#96744C"],
    ["augment", "Augment Code", "c", "#557D8F"],
    ["ibmbob", "IBM Bob", "c", "#4973A6"],
    ["gitkraken", "GitKraken AI", "c", "#45877B"],
    ["xkiro", "xKiro", "c", "#7A67A8"],
    ["amp", "Amp", "c", "#A66356"],
    ["codebuff", "Codebuff", "c", "#4F8A6E"],
    ["v0", "v0 (Vercel)", "c", "#66707D"],
    ["devpass", "DevPass", "c", "#5B74A6"],
    ["helmcode", "Helmcode", "c", "#4E7A96"],
    ["opendesign", "Open Design", "c", "#8C6599"],
    ["gemini", "Gemini", "a", "#597AB2"],
    ["grok", "Grok", "a", "#788494"],
    ["deepseek", "DeepSeek", "a", "#536DA8"],
    ["kimi", "Kimi (Moonshot API)", "a", "#6B7685"],
    ["chatglm", ["GLM", "智谱 GLM"], "a", "#4F6FB0"],
    ["zai", ["Z.ai", "Z.ai (GLM 国际站)"], "a", "#5975B8"],
    ["qwen", ["Qwen", "通义千问 Qwen"], "a", "#6A64A8"],
    ["alibabatokenplan", ["Alibaba Coding Plan", "阿里云百炼套餐"], "a", "#7A69B0"],
    ["qwencloud", ["DashScope API", "百炼 DashScope"], "a", "#686EB2"],
    ["doubao", ["Doubao / Volcengine", "豆包 / 火山方舟"], "a", "#547EB0"],
    ["minimax", "MiniMax", "a", "#A8667A"],
    ["stepfun", ["StepFun", "阶跃星辰"], "a", "#4C7CA8"],
    ["xiaomimimo", ["Xiaomi MiMo", "小米 MiMo"], "a", "#B5734A"],
    ["ollamacloud", "Ollama Cloud", "a", "#6D7682"],
    ["openaiapi", "OpenAI Platform (API)", "a", "#3C8271"],
    ["xaiapi", "xAI API (Console)", "a", "#697585"],
    ["perplexity", "Perplexity", "a", "#3E7C87"],
    ["lechat", "Le Chat (Mistral)", "a", "#B57A4E"],
    ["manus", "Manus", "a", "#6B7685"],
    ["poe", "Poe", "a", "#7B66AD"],
    ["t3chat", "T3 Chat", "a", "#9C5B7C"],
    ["elevenlabs", "ElevenLabs", "a", "#626C7A"],
    ["longcat", ["LongCat", "美团 LongCat"], "a", "#B58D43"],
    ["zoommate", "ZoomMate", "a", "#467AB3"],
    ["notionai", "Notion AI", "a", "#6E737A"],
    ["nousportal", "Nous Portal", "a", "#557C7D"],
    ["raycastai", "Raycast AI", "a", "#AD5C5C"],
    ["abacus", "Abacus.AI (ChatLLM)", "a", "#4E78A3"],
    ["venice", "Venice AI", "a", "#8F6652"],
    ["sakana", "Sakana AI", "a", "#B06875"],
    ["huggingface", "Hugging Face", "a", "#B59348"],
    ["replicate", "Replicate", "a", "#6D737D"],
    ["tripo", "Tripo 3D", "a", "#4E8496"],
    ["v2ex", "V2EX AI", "a", "#6E7782"],
    ["sub2api", "sub2api", "g", "#49828C"],
    ["newapi", ["New API", "New API 网关"], "g", "#557AA8"],
    ["litellm", "LiteLLM Proxy", "g", "#627EA3"],
    ["bifrost", "Bifrost Gateway", "g", "#7A69A6"],
    ["llmproxy", "LLM API Key Proxy", "g", "#5B7D78"],
    ["synthetic", "Synthetic", "g", "#4E8577"],
    ["chutes", "Chutes", "g", "#5579A6"],
    ["hyper", "Hyper (Charm)", "g", "#9C658C"],
    ["atlascloud", "Atlas Cloud", "g", "#4D7DA1"],
    ["aixy", "Aixy", "g", "#6971A6"],
    ["neuralwatt", "Neuralwatt", "g", "#4E8C73"],
    ["clawrouter", "ClawRouter", "g", "#A66A54"],
    ["zenmux", "ZenMux", "g", "#537C8C"],
    ["deepinfra", "DeepInfra", "g", "#5571A6"],
    ["typesafe", "TypeSafe", "g", "#4E78A8"],
    ["vercelaigateway", "Vercel AI Gateway", "g", "#66707D"],
    ["trustedrouter", "TrustedRouter", "g", "#49807B"],
    ["siliconflow", ["SiliconFlow", "SiliconFlow (国际站)"], "g", "#6966AD"],
    ["siliconflowcn", ["SiliconFlow CN", "硅基流动 CN"], "g", "#7363B0"],
  ];

  /* ------------------------------------------------------------------ Default Liquid Vessel + 60 Curated Vector Menu Bar SVGs */
  const MB_ICONS = [
    ["default", ["Default · Liquid Vessel", "默认 · 液位量规"], "gauges"],
    ["gauge-dial-wave", ["Liquid Dial", "液位表盘"], "gauges"],
    ["gauge-bar-vertical", ["Vertical Gauge", "竖向刻度柱"], "gauges"],
    ["gauge-dial-drop", ["Wave Dial", "水波仪表盘"], "gauges"],
    ["gauge-beaker", ["Graduated Beaker", "刻度烧杯"], "gauges"],
    ["gauge-dual-pill", ["Dual Pill Gauge", "双柱量规"], "gauges"],
    ["gauge-dual-capsule", ["Dual Capsules", "双液位胶囊"], "gauges"],
    ["gauge-flask-bubbles", ["Bubble Flask", "气泡圆底瓶"], "gauges"],
    ["gauge-fuel-50", ["Fuel Gauge", "燃油余量表"], "gauges"],
    ["gauge-barrel-tube", ["Tank Barrel", "储液桶量计"], "gauges"],
    ["gauge-twin-tanks", ["Twin Tanks", "双联液位罐"], "gauges"],
    ["gauge-chat-level", ["Level Bubble", "液位气泡框"], "gauges"],
    ["gauge-drop-dial", ["Droplet Dial", "水滴刻度盘"], "gauges"],
    ["gauge-wave-pulse", ["Wave Pulse", "液位脉冲屏"], "gauges"],
    ["gauge-speed-ring", ["Minimal Dial", "极简表盘"], "gauges"],
    ["gauge-tachometer", ["Tachometer", "指针转速表"], "gauges"],
    ["compute-terminal-box", ["Terminal Box", "终端窗口"], "compute"],
    ["compute-terminal-chat", ["Spark Terminal", "星光终端"], "compute"],
    ["compute-meter-case", ["Meter Briefcase", "算力仪表箱"], "compute"],
    ["compute-radar", ["Radar Scope", "扫描雷达"], "compute"],
    ["compute-donut-chart", ["Donut Chart", "环形占比图"], "compute"],
    ["compute-signal-bars", ["Signal Bars", "阶梯柱状图"], "compute"],
    ["compute-api-coins", ["API Stack", "API 币堆"], "compute"],
    ["compute-api-meter", ["API Meter", "API 额度槽"], "compute"],
    ["compute-balance-scale", ["Balance Scale", "算力天平"], "compute"],
    ["compute-piggy-bank", ["Piggy Bank", "算力存钱罐"], "compute"],
    ["compute-bar-screen", ["Chart Monitor", "图表监控屏"], "compute"],
    ["agent-satellite", ["Satellite Dish", "信号雷达锅"], "agents"],
    ["agent-sparkles", ["AI Sparkles", "AI 星芒"], "agents"],
    ["agent-node-smile", ["Smile Nodes", "微笑节点网"], "agents"],
    ["agent-brain-profile", ["Neural Mind", "神经网络脑"], "agents"],
    ["agent-astro-cat", ["Astro Cat", "宇航猫"], "agents"],
    ["agent-brain-bar", ["Mind Meter", "思考进度条"], "agents"],
    ["focus-tea-cup", ["Liquid Mug", "液位茶杯"], "focus"],
    ["focus-teapot", ["Steam Teapot", "蒸汽茶壶"], "focus"],
    ["focus-coffee-cup", ["Hot Coffee", "浓香咖啡杯"], "focus"],
    ["focus-hourglass", ["Hourglass", "专注沙漏"], "focus"],
    ["focus-bicycle", ["Bicycle", "轻骑单车"], "focus"],
    ["focus-carafe", ["Coffee Carafe", "手冲咖啡壶"], "focus"],
    ["focus-mug-steam", ["Steaming Mug", "暖手咖啡杯"], "focus"],
    ["focus-sprout", ["Potted Sprout", "盆栽嫩芽"], "focus"],
    ["focus-brew-pot", ["Glass Teapot", "玻璃茶壶"], "focus"],
    ["mascot-owl-face", ["Owl Face", "大眼猫头鹰"], "mascot"],
    ["mascot-cat-face", ["Cute Cat", "乖巧小猫"], "mascot"],
    ["mascot-puppy-face", ["Cute Puppy", "垂耳小狗"], "mascot"],
    ["mascot-bunny-face", ["Cute Bunny", "长耳小兔"], "mascot"],
    ["mascot-bear-face", ["Cute Bear", "圆耳小熊"], "mascot"],
    ["mascot-fox-face", ["Cute Fox", "灵动小狐"], "mascot"],
    ["mascot-crown-octopus", ["Crown Octopus", "皇冠小章鱼"], "mascot"],
    ["mascot-whale", ["Spout Whale", "喷水鲸鱼"], "mascot"],
    ["mascot-squirrel", ["Squirrel", "捧果松鼠"], "mascot"],
    ["mascot-bird", ["Songbird", "枝头小鸟"], "mascot"],
    ["mascot-hedgehog", ["Hedgehog", "小刺猬"], "mascot"],
    ["mascot-dolphin", ["Dolphin", "跃海海豚"], "mascot"],
    ["mascot-snail", ["Snail", "慢行蜗牛"], "mascot"],
    ["mascot-dino", ["Little Dino", "小恐龙"], "mascot"],
    ["mascot-owl-stand", ["Standing Owl", "站姿猫头鹰"], "mascot"],
    ["mascot-music-cat", ["Music Cat", "耳机猫"], "mascot"],
    ["mascot-robo-dog", ["Robo Dog", "天线小狗"], "mascot"],
    ["mascot-octopus", ["Smile Octopus", "微笑小章鱼"], "mascot"],
    ["mascot-ruler-owl", ["Ruler Owl", "刻度猫头鹰"], "mascot"],
  ];
  const MB_QUICK_FAVS = [
    "default", "gauge-dial-wave", "focus-carafe", "focus-mug-steam", "agent-sparkles", "compute-terminal-chat",
    "mascot-cat-face", "mascot-owl-face", "agent-astro-cat", "compute-radar", "gauge-beaker", "mascot-whale",
  ];
  const TINT = Object.fromEntries(APPS.map((a) => [a[0], a[3]]));

  /* ------------------------------------------------------------------ 10 curated famous museum paintings (randomized) */
  const WALLPAPERS = [
    {
      src: "assets/wallpapers/monet-water-lilies.jpg",
      en: "Claude Monet · Water Lilies, c. 1915",
      zh: "克劳德·莫奈 · 睡莲, 约 1915",
    },
    {
      src: "assets/wallpapers/monet-antibes.jpg",
      en: "Claude Monet · Gardener’s House at Antibes, 1888",
      zh: "克劳德·莫奈 · 昂蒂布园丁小屋, 1888",
    },
    {
      src: "assets/wallpapers/monet-pourville.jpg",
      en: "Claude Monet · Low Tide at Pourville, 1882",
      zh: "克劳德·莫奈 · 普尔维尔退潮, 1882",
    },
    {
      src: "assets/wallpapers/vangogh-saint-remy.jpg",
      en: "Vincent van Gogh · Saint-Rémy Plane Trees, 1889",
      zh: "文森特·梵高 · 圣雷米的法国梧桐, 1889",
    },
    {
      src: "assets/wallpapers/hokusai-red-fuji.jpg",
      en: "Katsushika Hokusai · Fine Wind, Clear Morning, c. 1831",
      zh: "葛饰北斋 · 凯风快晴（赤富士）, 约 1831",
    },
    {
      src: "assets/wallpapers/turner-lucerne.jpg",
      en: "J. M. W. Turner · Lake of Lucerne, 1845",
      zh: "威廉·透纳 · 琉森湖晨雾, 1845",
    },
    {
      src: "assets/wallpapers/cezanne-victoire.jpg",
      en: "Paul Cézanne · Mont Sainte-Victoire, c. 1904",
      zh: "保罗·塞尚 · 圣维克多山, 约 1904",
    },
    {
      src: "assets/wallpapers/church-twilight.jpg",
      en: "Frederic Edwin Church · Twilight in the Wilderness, 1860",
      zh: "弗雷德里克·丘奇 · 荒野暮色, 1860",
    },
    {
      src: "assets/wallpapers/bierstadt-yosemite.jpg",
      en: "Albert Bierstadt · Yosemite Valley, 1866",
      zh: "阿尔伯特·比尔施塔特 · 优胜美地山谷, 1866",
    },
    {
      src: "assets/wallpapers/heade-point-judith.jpg",
      en: "Martin Johnson Heade · Point Judith, 1867",
      zh: "马丁·约翰逊·希德 · 朱迪思角夜海, 1867",
    },
  ];

  /* ------------------------------------------------------------------ synthetic demo snapshots (1:1 PromoDemoData.swift) */
  const DEMO = {
    antigravity: { level: 64, name: "Antigravity" },
    codex: { level: 82, name: "ChatGPT", working: true },
    cursor: { level: 68, name: "Grok Build" },
    grokbot: { level: 69, name: "Grok Bot" },
    claude: { level: 83, name: "Claude" },
    workbuddy: { level: 52, name: "WorkBuddy", label: "3.2k" },
  };
  const LAB_APPS = ["grokbot", "cursor", "antigravity", "codex", "claude", "workbuddy"];
  const POPOVER_ORDER = ["antigravity", "cursor", "workbuddy", "deepseek", "grokbot", "gemini", "claude", "codex"];

  const SNAPSHOTS = {
    antigravity: {
      short: "Antigravity", title: "Antigravity", level: 64, reset: "4d 22h",
      badge: ["AI Ultra", "AI Ultra"],
      sub: ["hello@agentgauge.app · Google AI Ultra", "hello@agentgauge.app · Google AI Ultra"],
      windows: [
        [["Gemini 4 (Current)", "Gemini 4 (当前)"], 72, "1h 41m", true],
        [["Gemini · Weekly", "Gemini · 周限额"], 64, "4d 22h", true],
        [["Claude/GPT · Weekly", "Claude/GPT · 周限额"], 100, "6d 23h", true],
        [["Orchestrator", "Orchestrator"], 72, "1h 41m", false],
        [["Gemini 3.8 Flash", "Gemini 3.8 Flash"], 86, "1h 41m", false],
        [["Claude Opus 5.5", "Claude Opus 5.5"], 41, "4h 55m", false],
        [["Claude Sonnet 5.5", "Claude Sonnet 5.5"], 93, "4h 55m", false],
        [["GPT-OSS 120B", "GPT-OSS 120B"], 100, "4h 55m", false],
      ],
      note: ["500 credits available", "可用积分 500"],
    },
    cursor: {
      short: "Grok Build", title: "Grok Build (Cursor)", level: 68, reset: "5d 4h",
      badge: ["Ultra · 20x", "Ultra · 20x"],
      sub: ["code@agentgauge.app", "code@agentgauge.app"],
      windows: [
        [["Grok Build Weekly (Primary)", "Grok Build 周额度 (主)"], 68, "5d 4h", true],
        [["Auto Model", "Auto 模型"], 88, "5d 4h", false],
        [["Claude Opus 5.5", "Claude Opus 5.5"], 46, "5d 4h", false],
        [["GPT-5.5 Codex", "GPT-5.5 Codex"], 74, "5d 4h", false],
      ],
      note: ["On-demand $0 / $200 cap", "按量计费 $0 / $200 上限"],
    },
    workbuddy: {
      short: "WorkBuddy", title: "WorkBuddy", level: 52, reset: "10d 11h",
      sidebarVal: "3.2k", heroVal: "3177/6068", credits: true,
      badge: ["Trial", "体验版"],
      sub: ["CodeBuddy Credits", "CodeBuddy 积分"],
      windows: [
        [["Credits Remaining", "剩余积分额度"], 52, "10d 11h", true, ["3177 pts", "3177 积分"]],
      ],
    },
    deepseek: {
      short: "DeepSeek", title: "DeepSeek", level: 48, reset: ["Pay-as-you-go", "按量计费"],
      sidebarVal: "¥29", heroVal: "¥28.50", credits: true,
      badge: ["API Balance", "API 余额"],
      sub: ["DeepSeek Balance API · Pay-as-you-go", "DeepSeek 官方 API · 按量计费"],
      windows: [
        [["Available API Balance", "DeepSeek API 可用余额"], 48, ["Pay-as-you-go", "按量计费"], true, ["¥28.50", "¥28.50"]],
      ],
      note: ["Direct local API key balance · Zero fake 100%", "本地 API Key 直连查询 · 真实可用余额"],
    },
    grokbot: {
      short: "Grok Bot", title: "Grok Bot", level: 69, reset: "5d 4h",
      badge: ["Premium", "Premium"],
      sub: ["grok@agentgauge.app", "grok@agentgauge.app"],
      windows: [
        [["Grok Weekly (Primary)", "Grok 周额度 (主)"], 69, "5d 4h", true],
        [["Auto / Flagship", "Auto / 主力模型"], 69, "5d 4h", false],
      ],
      note: ["31% of weekly plan used", "本周已使用 31% 的套餐额度"],
    },
    gemini: {
      short: "Gemini", title: "Gemini", level: 77, reset: "6h 10m", defaultPaused: true,
      badge: ["AI Ultra", "AI Ultra"],
      sub: ["hello@agentgauge.app · Google AI Ultra", "hello@agentgauge.app · Google AI Ultra"],
      windows: [
        [["Gemini Daily Quota", "Gemini App 每日额度"], 77, "6h 10m", true],
      ],
    },
    codex: {
      short: "Codex", title: "Codex", level: 82, reset: "3h 12m", working: true,
      badge: ["Pro Lite · 5x", "Pro Lite · 5x"],
      sub: ["dev@agentgauge.app", "dev@agentgauge.app"],
      windows: [
        [["5h Window (Primary)", "5 小时窗口 (主)"], 82, "3h 12m", true],
        [["Weekly Quota", "周额度"], 91, "5d 20h", true],
      ],
      note: ["Credits $128.90 · Reset voucher ×2", "Credits $128.90 · 满额重置券 ×2"],
    },
    claude: {
      short: "Claude", title: "Claude", level: 83, reset: "2h 18m",
      badge: ["Max 20x", "Max 20x"],
      sub: ["claude@agentgauge.app", "claude@agentgauge.app"],
      windows: [
        [["5h Session (Primary)", "5 小时会话 (主)"], 83, "2h 18m", true],
        [["Weekly · Opus", "周额度 · Opus"], 57, "3d 10h", true],
      ],
    },
  };

  /* ------------------------------------------------------------------ i18n (10 languages, English primary fallback) */
  const SUPPORTED_LANGS = window.AG_LANGS || ["en", "zh", "ja", "de", "es", "fr", "pt", "tr", "ar", "hi"];
  const LANG_TAGS = window.AG_LANG_TAGS || { en: "en", zh: "zh-Hans", ja: "ja", de: "de", es: "es", fr: "fr", pt: "pt", tr: "tr", ar: "ar", hi: "hi" };
  let lang = "en";
  const safeGetStorage = (key) => {
    try { return window.localStorage.getItem(key); } catch (_) { return null; }
  };
  const safeSetStorage = (key, val) => {
    try { window.localStorage.setItem(key, val); } catch (_) {}
  };
  const normalizeLangCode = (raw) => {
    if (!raw) return null;
    const low = String(raw).toLowerCase().trim();
    if (SUPPORTED_LANGS.includes(low)) return low;
    const base = low.split(/[-_]/)[0];
    return SUPPORTED_LANGS.includes(base) ? base : null;
  };
  const pickLang = () => {
    const q = normalizeLangCode(new URLSearchParams(location.search).get("lang"));
    if (q) return q;
    const s = normalizeLangCode(safeGetStorage("ag-lang-v2"));
    if (s) return s;
    const navList = (navigator.languages && navigator.languages.length ? navigator.languages : [navigator.language]);
    for (const candidate of navList) {
      const m = normalizeLangCode(candidate);
      if (m) return m;
    }
    return "en";
  };
  const t = (k) => (I18N[lang] && I18N[lang][k] !== undefined ? I18N[lang][k] : I18N.en[k]);
  const tf = (k, ...args) => {
    let str = String(t(k) ?? "");
    args.forEach((a, idx) => { str = str.replace(`{${idx}}`, String(a)); });
    return str;
  };
  const bi = (v) => {
    if (Array.isArray(v)) return lang === "zh" ? v[1] : v[0];
    if (v && typeof v === "object") return v[lang] || v.en || "";
    return v;
  };
  const appName = bi;
  const langListeners = [];
  let countryMenuCtrl = null;

  function applyLang(next, persist = false) {
    const resolved = normalizeLangCode(next) || "en";
    lang = resolved;
    document.documentElement.lang = LANG_TAGS[lang] || lang;
    $$("[data-i18n]").forEach((el) => {
      if (el.dataset.cmTurning === "1") return;
      const v = t(el.dataset.i18n);
      if (typeof v === "string") el.innerHTML = v;
    });
    $$("[data-i18n-placeholder]").forEach((el) => {
      const v = t(el.dataset.i18nPlaceholder);
      if (typeof v === "string") el.setAttribute("placeholder", v);
    });
    document.title = t("meta.title");
    const md = $('meta[name="description"]');
    if (md) md.setAttribute("content", t("meta.desc"));
    if (persist) safeSetStorage("ag-lang-v2", lang);
    langListeners.forEach((fn) => fn());
  }
  $$("[data-lang-toggle]").forEach((b) => b.addEventListener("click", () => {
    const next = lang === "zh" ? "en" : "zh";
    if (countryMenuCtrl) countryMenuCtrl.setLanguage(next, true);
    else applyLang(next, true);
  }));

  /* ------------------------------------------------------------------ color math (anodized mineral badge & bars) */
  function hexToHsl(hex) {
    const h = hex.replace("#", "");
    const r = parseInt(h.slice(0, 2), 16) / 255, g = parseInt(h.slice(2, 4), 16) / 255, b = parseInt(h.slice(4, 6), 16) / 255;
    const max = Math.max(r, g, b), min = Math.min(r, g, b);
    let hue = 0, sat = 0;
    const l = (max + min) / 2;
    if (max !== min) {
      const d = max - min;
      sat = l > 0.5 ? d / (2 - max - min) : d / (max + min);
      switch (max) {
        case r: hue = (g - b) / d + (g < b ? 6 : 0); break;
        case g: hue = (b - r) / d + 2; break;
        default: hue = (r - g) / d + 4;
      }
      hue *= 60;
    }
    return { h: Math.round(hue), s: Math.round(sat * 100), l: Math.round(l * 100) };
  }
  const PTB_SVGS = {
    pro: '<svg viewBox="0 0 10 10" aria-hidden="true"><path d="M5 .9L6.3 3.7 9.1 5 6.3 6.3 5 9.1 3.7 6.3.9 5 3.7 3.7Z" fill="currentColor"/><path d="M5 .9L6.3 3.7 5 5 3.7 3.7Z" fill="#fff6df" fill-opacity=".42"/></svg>',
    max: '<svg viewBox="0 0 10 10" aria-hidden="true"><path d="M1.5 6.55L1.95 2.95 3.85 4.7 5 1.75 6.15 4.7 8.05 2.95 8.5 6.55Z" fill="currentColor"/><rect x="1.7" y="7.2" width="6.6" height="1.15" rx=".55" fill="currentColor"/></svg>',
    ultra: '<svg viewBox="0 0 10 10" aria-hidden="true"><path d="M5 2.05L5.8 4.2 7.95 5 5.8 5.8 5 7.95 4.2 5.8 2.05 5 4.2 4.2Z" fill="currentColor" fill-opacity=".6" transform="rotate(45 5 5)"/><path d="M5 .75L6.05 3.95 9.25 5 6.05 6.05 5 9.25 3.95 6.05.75 5 3.95 3.95Z" fill="currentColor"/><circle cx="5" cy="5" r=".9" fill="#fff7e2" fill-opacity=".65"/></svg>',
    team: '<svg viewBox="0 0 10 10" aria-hidden="true"><path d="M5 1L8.35 2.25V4.95C8.35 7.02 6.92 8.52 5 9.15 3.08 8.52 1.65 7.02 1.65 4.95V2.25Z" fill="currentColor"/><path d="M5 1.85V8.28C6.42 7.7 7.5 6.5 7.5 4.9V2.78Z" fill="#6b4e1e" fill-opacity=".34"/></svg>'
  };
  function escBadge(v) {
    return String(v == null ? "" : v)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }
  function planBadgeInner(rawBadge) {
    const raw = String(rawBadge ? bi(rawBadge) || "" : "").trim();
    if (!raw) return "";
    let tier = raw, mult = "";
    const mEnd = tier.match(/(?:^|[\s·•・|/,–—(（-]+)(\d+(?:\.\d+)?)\s*[xX×]\s*[)）]?\s*$/);
    if (mEnd) {
      mult = mEnd[1];
      tier = tier.slice(0, mEnd.index);
    } else {
      const mAny = tier.match(/(?:^|[\s·•・|/,–—(（-]+)(\d+(?:\.\d+)?)\s*[xX×][)）]?(?=$|[\s·•・|/,–—-]+)/);
      if (mAny) {
        mult = mAny[1];
        tier = tier.slice(0, mAny.index) + " " + tier.slice(mAny.index + mAny[0].length);
      }
    }
    tier = tier.replace(/^[\s·•・|/,–—-]+|[\s·•・|/,–—-]+$/g, "").trim();
    const probe = rawBadge && typeof rawBadge === "object" ? `${tier} ${Object.values(rawBadge).join(" ")}` : tier;
    let kind = "soft", key = "free";
    if (/(?:^|[^a-z0-9])(trial|hobby)(?:$|[^a-z0-9])|体验|试用/i.test(probe)) {
      key = "trial";
    } else if (/(?:^|[^a-z0-9])ultra(?:$|[^a-z0-9])|至尊/i.test(probe)) {
      kind = "enamel"; key = "ultra";
    } else if (/(?:^|[^a-z0-9])max(?:$|[^a-z0-9])/i.test(probe)) {
      kind = "enamel"; key = "max";
    } else if (/(?:^|[^a-z0-9])(team|enterprise|business)(?:$|[^a-z0-9])|团队|企业/i.test(probe)) {
      kind = "enamel"; key = "team";
    } else if (/(?:^|[^a-z0-9])(pro(?:\s*lite|[+])?|premium[+]?)(?:$|[^a-z0-9])|专业|高级|尊享/i.test(probe)) {
      kind = "enamel"; key = "pro";
    } else if (/(?:^|[^a-z0-9])plus(?:$|[^a-z0-9])/i.test(probe)) {
      key = "plus";
    } else if (/(?:^|[^a-z0-9])(api|payg)(?:$|[^a-z0-9])|按量|密钥/i.test(probe)) {
      key = "api";
    }
    const multEl = mult ? `<span class="ptb-mult">${escBadge(mult)}<i class="ptb-x">×</i></span>` : "";
    const pill = tier
      ? `<span class="ptb ptb--${kind} ptb--${key}">${kind === "enamel" ? `<span class="ptb-emb" aria-hidden="true">${PTB_SVGS[key]}</span>` : ""}<span class="ptb-lbl">${escBadge(tier)}</span>${multEl}</span>`
      : "";
    return pill || multEl;
  }
  function planBadgeHTML(rawBadge) {
    const inner = planBadgeInner(rawBadge);
    return inner ? `<span class="ptb-wrap">${inner}</span>` : "";
  }
  function barStyle(pct, hex) {
    if (pct <= 15) return `--bar-lo:#d9382e;--bar-hi:#ff453a`;
    if (pct <= 30) return `--bar-lo:#d98206;--bar-hi:#ff9f0a`;
    const { h, s, l } = hexToHsl(hex || "#587BA3");
    return `--bar-lo:hsl(${h},${clamp(s, 28, 56)}%,${clamp(l - 4, 38, 54)}%);--bar-hi:hsl(${h},${clamp(s + 6, 34, 66)}%,${clamp(l + 9, 50, 68)}%)`;
  }
  function pctClass(pct) { return pct <= 15 ? " low" : pct <= 30 ? " warn" : ""; }

  /* ------------------------------------------------------------------ reusable HoverTooltipCard renderer */
  function renderHoverCardHTML(id) {
    const s = SNAPSHOTS[id];
    if (!s) return "";
    const hex = TINT[id] || "#587BA3";
    const hero = s.heroVal || `${s.level}%`;
    const cdText = typeof s.reset === "string"
      ? tf("ui.resetsIn", s.reset)
      : bi(s.reset);
    const wins = s.windows || [];
    const multi = wins.length > 1;
    return `
      <div class="htc-head">
        <div class="mbp-hico">
          <img src="${ICON(id)}" alt="" draggable="false" />
          ${s.working ? '<span class="mbp-work"></span>' : ""}
        </div>
        <div class="mbp-hmeta">
          <div class="mbp-htitle">
            <b>${s.title}</b>
            ${planBadgeHTML(s.badge)}
          </div>
          <div class="mbp-hsub">${bi(s.sub)}</div>
        </div>
        <div class="htc-right">
          <span class="htc-hero${s.credits ? " credits" : ""}${pctClass(s.level)}">${hero}</span>
          <span class="htc-cd${s.working ? " work" : ""}">${cdText}</span>
        </div>
      </div>
      ${multi ? `<div class="htc-rows">${wins.map(([lbl, pct, cd, pri, customVal]) => `
        <div class="htc-row${pri ? " pri" : ""}">
          <span class="htc-rlbl">${bi(lbl)}</span>
          <span class="htc-rbar" style="${barStyle(pct, hex)}"><i style="width:${clamp(pct, 4, 100)}%"></i></span>
          <span class="htc-rpct${pctClass(pct)}">${customVal ? bi(customVal) : `${pct}%`}</span>
          <span class="htc-rcd">${bi(cd)}</span>
        </div>`).join("")}</div>` : `<div class="htc-single" style="${barStyle(s.level, hex)}"><i style="width:${clamp(s.level, 5, 100)}%"></i></div>`}
      ${s.note ? `<div class="htc-sub" style="--sub-accent:${hex}"><i>✦</i><span>${bi(s.note)}</span></div>` : ""}
    `;
  }

  /* ------------------------------------------------------------------ Synthetic Multi-Account Local Token Spend dataset (16 clients, 1:1 v2.2.1 schema) */
  const CNY_RATE = 7.25;
  const fmtMoney = (usd, cur, compact = false) => {
    const v = cur === "cny" ? usd * CNY_RATE : usd;
    const sym = cur === "cny" ? "¥" : "$";
    if (v <= 0.0001) return `${sym}0.00`;
    if (compact && v >= 1_000_000) return `${sym}${(v / 1_000_000).toFixed(2)}M`;
    if (compact && v >= 100_000) return `${sym}${Math.round(v / 1000)}k`;
    if (compact && v >= 1_000) return `${sym}${(v / 1_000).toFixed(1)}k`;
    if (v < 0.01) return `${sym}${v.toFixed(3)}`;
    if (v >= 1000) return `${sym}${Math.round(v).toLocaleString("en-US")}`;
    if (v >= 100) return `${sym}${v.toFixed(1)}`;
    return `${sym}${v.toFixed(2)}`;
  };
  const fmtCompactTok = (n) => {
    if (n <= 0) return "0";
    if (n >= 100_000_000_000) return `${(n / 1_000_000_000).toFixed(1)}B`;
    if (n >= 1_000_000_000) return `${(n / 1_000_000_000).toFixed(2)}B`;
    if (n >= 100_000_000) return `${(n / 1_000_000).toFixed(0)}M`;
    if (n >= 10_000_000) return `${(n / 1_000_000).toFixed(1)}M`;
    if (n >= 1_000_000) return `${(n / 1_000_000).toFixed(2)}M`;
    if (n >= 10_000) return `${(n / 1_000).toFixed(1)}K`;
    if (n >= 1_000) return `${(n / 1_000).toFixed(2)}K`;
    return String(n);
  };
  const fmtYi = (n) => (n >= 100_000_000 ? `${(n / 100_000_000).toFixed(1)} 亿` : null);

  // Client definitions mirroring TokenSpendClient accents
  const SPEND_CLIENTS = {
    codex: { short: "Codex", name: "Codex", hex: "#3E8C79" },
    antigravity: { short: "Antigravity", name: "Antigravity", hex: "#5479B2" },
    claude: { short: "Claude Code", name: "Claude Code", hex: "#AD6E54" },
    kimicode: { short: "Kimi Code", name: "Kimi Code", hex: "#4B749F" },
    cursor: { short: "Grok Build", name: "Grok Build", hex: "#7165AD" },
    workbuddy: { short: "WorkBuddy", name: "WorkBuddy", hex: "#498596" },
  };

  // Multi-span realistic synthetic dataset (privacy-safe demo accounts, 0 unpriced)
  const SPEND_DATA = {
    today: {
      label: ["Today", "今日"],
      usd: 18.42, promptUsd: 14.18, outputUsd: 4.24, saved: 34.60,
      tokens: 84_200_000, events: 184, activeDays: 1, streak: 68, cacheHit: 95,
      comp: [91, 5, 2, 2], // cacheRead, input, cacheWrite, output %
      peakUnit: ["/h", "/h"],
      axis: ["00:00", "06:00", "12:00", "18:00", "23:00"],
      bars: [
        [0, 0], [0, 0], [0, 0], [0, 0], [0, 0], [0, 0], [0, 0], [0.22, 1.1e6],
        [0.84, 4.2e6], [1.62, 7.6e6], [2.45, 11.4e6], [1.88, 8.9e6],
        [0.92, 4.3e6], [1.74, 8.1e6], [2.68, 12.6e6], [2.12, 9.8e6],
        [1.42, 6.4e6], [0.96, 4.1e6], [0.48, 2.2e6], [0.54, 2.3e6],
        [0.36, 1.5e6], [0.19, 0.7e6], [0, 0], [0, 0],
      ],
      tools: [
        { id: "codex", tokens: 42_600_000, usd: 8.94 },
        { id: "antigravity", tokens: 24_100_000, usd: 5.18 },
        { id: "claude", tokens: 11_800_000, usd: 3.24 },
        { id: "kimicode", tokens: 5_700_000, usd: 1.06 },
      ],
      accounts: [
        { key: "codex:dev", client: "codex", label: "@kalamos.dev", plan: "Pro Lite", active: true, tokens: 31_400_000, usd: 6.48 },
        { key: "ag:studio", client: "antigravity", label: "studio@ag.dev", plan: "AI Ultra", active: true, tokens: 24_100_000, usd: 5.18 },
        { key: "claude:team", client: "claude", label: "team@ag.dev", plan: "Max 20x", active: true, tokens: 11_800_000, usd: 3.24 },
        { key: "codex:work", client: "codex", label: "@work.dev", plan: "Plus", active: false, tokens: 11_200_000, usd: 2.46 },
        { key: "codex:lab", client: "codex", label: "@lab.dev", plan: "Plus", active: true, tokens: 0, usd: 0 },
      ],
      models: [
        { name: "GPT-5.6 Codex", client: "codex", tokens: 42_600_000, usd: 8.94 },
        { name: "Gemini 4 Pro", client: "antigravity", tokens: 24_100_000, usd: 5.18 },
        { name: "Claude Opus 5.5", client: "claude", tokens: 11_800_000, usd: 3.24 },
        { name: "Kimi K2.5", client: "kimicode", tokens: 5_700_000, usd: 1.06 },
      ],
    },
    "7d": {
      label: ["7d", "7天"],
      usd: 142.80, promptUsd: 110.40, outputUsd: 32.40, saved: 268.50,
      tokens: 692_000_000, events: 1_248, activeDays: 7, streak: 68, cacheHit: 96,
      comp: [93, 4, 2, 1],
      peakUnit: ["/d", "/日"],
      axis: ["12/06", "12/09", "今天"],
      bars: [
        ["12/06", 14.2, 71e6], ["12/07", 18.6, 94e6], ["12/08", 22.8, 112e6],
        ["12/09", 17.4, 86e6], ["12/10", 26.4, 128e6], ["12/11", 25.0, 117e6], ["12/12", 18.4, 84e6],
      ],
      tools: [
        { id: "codex", tokens: 348_000_000, usd: 68.40 },
        { id: "antigravity", tokens: 196_000_000, usd: 41.20 },
        { id: "claude", tokens: 94_000_000, usd: 24.10 },
        { id: "workbuddy", tokens: 54_000_000, usd: 9.10 },
      ],
      accounts: [
        { key: "codex:dev", client: "codex", label: "@kalamos.dev", plan: "Pro Lite", active: true, tokens: 246_000_000, usd: 48.90 },
        { key: "ag:studio", client: "antigravity", label: "studio@ag.dev", plan: "AI Ultra", active: true, tokens: 152_000_000, usd: 32.10 },
        { key: "claude:team", client: "claude", label: "team@ag.dev", plan: "Max 20x", active: true, tokens: 94_000_000, usd: 24.10 },
        { key: "codex:work", client: "codex", label: "@work.dev", plan: "Plus", active: false, tokens: 102_000_000, usd: 19.50 },
        { key: "codex:lab", client: "codex", label: "@lab.dev", plan: "Plus", active: true, tokens: 0, usd: 0 },
      ],
      models: [
        { name: "GPT-5.6 Codex", client: "codex", tokens: 348_000_000, usd: 68.40 },
        { name: "Gemini 4 Pro", client: "antigravity", tokens: 196_000_000, usd: 41.20 },
        { name: "Claude Opus 5.5", client: "claude", tokens: 94_000_000, usd: 24.10 },
        { name: "Kimi K2.5", client: "workbuddy", tokens: 54_000_000, usd: 9.10 },
      ],
    },
    "30d": {
      label: ["30d", "30天"],
      usd: 586.20, promptUsd: 454.80, outputUsd: 131.40, saved: 1124.00,
      tokens: 3_140_000_000, events: 5_410, activeDays: 29, streak: 68, cacheHit: 97,
      comp: [94, 3, 2, 1],
      peakUnit: ["/d", "/日"],
      axis: ["11/13", "11/28", "今天"],
      bars: [
        ["11/13", 12.4, 64e6], ["11/15", 16.8, 88e6], ["11/17", 15.2, 81e6], ["11/19", 24.1, 128e6],
        ["11/21", 21.6, 114e6], ["11/23", 28.4, 152e6], ["11/25", 18.9, 98e6], ["11/27", 26.2, 141e6],
        ["11/29", 31.8, 169e6], ["12/01", 29.4, 158e6], ["12/03", 20.5, 110e6], ["12/05", 33.4, 182e6],
        ["12/07", 24.8, 134e6], ["12/09", 36.2, 196e6], ["12/11", 29.6, 161e6], ["12/12", 26.8, 145e6],
      ],
      tools: [
        { id: "codex", tokens: 1_620_000_000, usd: 284.50 },
        { id: "antigravity", tokens: 860_000_000, usd: 168.90 },
        { id: "claude", tokens: 430_000_000, usd: 96.40 },
        { id: "cursor", tokens: 230_000_000, usd: 36.40 },
      ],
      accounts: [
        { key: "codex:dev", client: "codex", label: "@kalamos.dev", plan: "Pro Lite", active: true, tokens: 1_180_000_000, usd: 206.80 },
        { key: "ag:studio", client: "antigravity", label: "studio@ag.dev", plan: "AI Ultra", active: true, tokens: 640_000_000, usd: 126.40 },
        { key: "claude:team", client: "claude", label: "team@ag.dev", plan: "Max 20x", active: true, tokens: 430_000_000, usd: 96.40 },
        { key: "codex:work", client: "codex", label: "@work.dev", plan: "Plus", active: false, tokens: 440_000_000, usd: 77.70 },
        { key: "codex:lab", client: "codex", label: "@lab.dev", plan: "Plus", active: true, tokens: 0, usd: 0 },
      ],
      models: [
        { name: "GPT-5.6 Codex", client: "codex", tokens: 1_620_000_000, usd: 284.50 },
        { name: "Gemini 4 Pro", client: "antigravity", tokens: 860_000_000, usd: 168.90 },
        { name: "Claude Opus 5.5", client: "claude", tokens: 430_000_000, usd: 96.40 },
        { name: "Grok 4.2 Fast", client: "cursor", tokens: 230_000_000, usd: 36.40 },
      ],
    },
    ytd: {
      label: ["This Year", "今年"],
      usd: 4280.50, promptUsd: 3408.20, outputUsd: 872.30, saved: 8940.00,
      tokens: 68_820_000_000, events: 42_810, activeDays: 229, streak: 68, cacheHit: 97,
      comp: [95, 3, 1, 1],
      peakUnit: ["/d", "/日"],
      axis: ["01/04", "06/28", "今天"],
      bars: [
        ["01/04", 11.2, 180e6], ["01/22", 14.8, 240e6], ["02/09", 18.5, 290e6], ["02/27", 21.4, 340e6],
        ["03/17", 17.6, 280e6], ["04/04", 26.8, 420e6], ["04/22", 31.2, 490e6], ["05/10", 29.4, 460e6],
        ["05/28", 38.6, 610e6], ["06/15", 42.1, 670e6], ["07/03", 36.4, 580e6], ["07/21", 49.5, 790e6],
        ["08/08", 54.2, 860e6], ["08/26", 46.8, 740e6], ["09/13", 61.4, 980e6], ["10/01", 67.8, 1080e6],
        ["10/19", 58.2, 930e6], ["11/06", 74.6, 1190e6], ["11/24", 89.4, 1420e6], ["12/12", 79.8, 1280e6],
      ],
      tools: [
        { id: "codex", tokens: 41_200_000_000, usd: 2390.00 },
        { id: "antigravity", tokens: 16_800_000_000, usd: 1084.50 },
        { id: "claude", tokens: 7_420_000_000, usd: 592.00 },
        { id: "kimicode", tokens: 3_400_000_000, usd: 214.00 },
      ],
      accounts: [
        { key: "codex:dev", client: "codex", label: "@kalamos.dev", plan: "Pro Lite", active: true, tokens: 29_600_000_000, usd: 1710.00 },
        { key: "ag:studio", client: "antigravity", label: "studio@ag.dev", plan: "AI Ultra", active: true, tokens: 12_400_000_000, usd: 802.50 },
        { key: "codex:work", client: "codex", label: "@work.dev", plan: "Plus", active: false, tokens: 11_600_000_000, usd: 680.00 },
        { key: "claude:team", client: "claude", label: "team@ag.dev", plan: "Max 20x", active: true, tokens: 7_420_000_000, usd: 592.00 },
        { key: "codex:lab", client: "codex", label: "@lab.dev", plan: "Plus", active: true, tokens: 0, usd: 0 },
      ],
      models: [
        { name: "GPT-5.6 Codex", client: "codex", tokens: 41_200_000_000, usd: 2390.00 },
        { name: "Gemini 4 Pro", client: "antigravity", tokens: 16_800_000_000, usd: 1084.50 },
        { name: "Claude Opus 5.5", client: "claude", tokens: 7_420_000_000, usd: 592.00 },
        { name: "Kimi K2.5", client: "kimicode", tokens: 3_400_000_000, usd: 214.00 },
      ],
    },
    all: {
      label: ["All", "All"],
      usd: 4862.90, promptUsd: 3876.40, outputUsd: 986.50, saved: 10120.00,
      tokens: 76_400_000_000, events: 49_260, activeDays: 274, streak: 68, cacheHit: 97,
      comp: [95, 3, 1, 1],
      peakUnit: ["/d", "/日"],
      axis: ["10/18", "05/16", "今天"],
      bars: [
        ["10/18", 9.6, 150e6], ["11/12", 12.8, 200e6], ["12/08", 16.4, 260e6], ["01/04", 18.2, 290e6],
        ["01/30", 22.6, 360e6], ["02/25", 20.4, 320e6], ["03/22", 28.9, 460e6], ["04/18", 34.2, 540e6],
        ["05/14", 39.8, 630e6], ["06/09", 45.6, 730e6], ["07/05", 41.2, 660e6], ["07/31", 52.4, 830e6],
        ["08/26", 58.6, 930e6], ["09/21", 64.2, 1020e6], ["10/17", 69.8, 1110e6], ["11/12", 78.4, 1250e6],
        ["11/28", 89.4, 1420e6], ["12/12", 82.1, 1310e6],
      ],
      tools: [
        { id: "codex", tokens: 45_800_000_000, usd: 2680.40 },
        { id: "antigravity", tokens: 18_600_000_000, usd: 1240.20 },
        { id: "claude", tokens: 8_200_000_000, usd: 688.30 },
        { id: "workbuddy", tokens: 3_800_000_000, usd: 254.00 },
      ],
      accounts: [
        { key: "codex:dev", client: "codex", label: "@kalamos.dev", plan: "Pro Lite", active: true, tokens: 32_900_000_000, usd: 1924.00 },
        { key: "ag:studio", client: "antigravity", label: "studio@ag.dev", plan: "AI Ultra", active: true, tokens: 13_800_000_000, usd: 918.20 },
        { key: "codex:work", client: "codex", label: "@work.dev", plan: "Plus", active: false, tokens: 12_900_000_000, usd: 756.40 },
        { key: "claude:team", client: "claude", label: "team@ag.dev", plan: "Max 20x", active: true, tokens: 8_200_000_000, usd: 688.30 },
        { key: "codex:lab", client: "codex", label: "@lab.dev", plan: "Plus", active: true, tokens: 0, usd: 0 },
      ],
      models: [
        { name: "GPT-5.6 Codex", client: "codex", tokens: 45_800_000_000, usd: 2680.40 },
        { name: "Gemini 4 Pro", client: "antigravity", tokens: 18_600_000_000, usd: 1240.20 },
        { name: "Claude Opus 5.5", client: "claude", tokens: 8_200_000_000, usd: 688.30 },
        { name: "Kimi K2.5 + 12 CLI", client: "workbuddy", tokens: 3_800_000_000, usd: 254.00 },
      ],
    },
  };

  const SPEND_AUDIT_ROWS = [
    { client: "codex", files: 1248, events: 24180, dropped: 11420, tokens: 45_800_000_000, usd: 2680.40, note: ["state_5 + Live", "历史库+实时"] },
    { client: "antigravity", files: 1042, events: 13640, dropped: 4890, tokens: 18_600_000_000, usd: 1240.20, note: ["WAL immutable=1", "WAL 只读回补"] },
    { client: "claude", files: 618, events: 7820, dropped: 1710, tokens: 8_200_000_000, usd: 688.30, note: ["1h cache tiers", "完整核验"] },
    { client: "kimicode", files: 312, events: 3620, dropped: 400, tokens: 3_800_000_000, usd: 254.00, note: ["+12 CLI families", "含其余12端"] },
  ];

  // Derive filtered view consistently for both MenuBarTokenSpendView & TokenSpendDetailSheet
  function computeSpendView(spanKey, clientFilter, accountFilter) {
    const base = SPEND_DATA[spanKey] || SPEND_DATA.ytd;
    const accObj = accountFilter ? base.accounts.find((a) => a.key === accountFilter) : null;
    const activeClient = clientFilter || (accObj ? accObj.client : null);
    let usd = base.usd, tokens = base.tokens, saved = base.saved, ratio = 1;
    let promptUsd = base.promptUsd, outputUsd = base.outputUsd, events = base.events;

    if (accObj) {
      usd = accObj.usd;
      tokens = accObj.tokens;
      ratio = base.tokens > 0 ? accObj.tokens / base.tokens : 0;
      saved = base.saved * ratio;
      promptUsd = base.promptUsd * ratio;
      outputUsd = base.outputUsd * ratio;
      events = accObj.tokens > 0 ? Math.max(1, Math.round(base.events * ratio)) : 0;
    } else if (clientFilter) {
      const toolObj = base.tools.find((x) => x.id === clientFilter);
      if (toolObj) {
        usd = toolObj.usd;
        tokens = toolObj.tokens;
        ratio = base.tokens > 0 ? toolObj.tokens / base.tokens : 0;
        saved = base.saved * ratio;
        promptUsd = base.promptUsd * ratio;
        outputUsd = base.outputUsd * ratio;
        events = Math.max(1, Math.round(base.events * ratio));
      }
    }

    const models = accObj
      ? (accObj.tokens > 0 ? base.models.filter((m) => m.client === accObj.client).map((m) => ({
          ...m,
          usd: accObj.usd,
          tokens: accObj.tokens,
        })) : [])
      : (clientFilter ? base.models.filter((m) => m.client === clientFilter) : base.models);

    const bars = base.bars.map((b) => {
      if (spanKey === "today") return [b[0] * ratio, Math.round(b[1] * ratio)];
      return [b[0], b[1] * ratio, Math.round(b[2] * ratio)];
    });

    return {
      base,
      accObj,
      activeClient,
      usd,
      promptUsd,
      outputUsd,
      saved,
      tokens,
      events,
      ratio,
      models,
      bars,
      unfilteredUsd: base.usd,
      unfilteredTokens: base.tokens,
      hasFilter: Boolean(clientFilter || accountFilter),
    };
  }

  /* ------------------------------------------------------------------ reusable MenuBarPopoverView component (1:1 v2.2.1 Quota | Spend) */
  const ICON_REFRESH = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55"><path d="M13.2 8a5.2 5.2 0 11-1.5-3.7M13.2 2.8v2.9h-2.9" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
  const ICON_SLIDERS = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M2.5 4.5h11M2.5 8h11M2.5 11.5h11"/><circle cx="5.5" cy="4.5" r="1.4" fill="#212228"/><circle cx="10.5" cy="8" r="1.4" fill="#212228"/><circle cx="6.8" cy="11.5" r="1.4" fill="#212228"/></svg>`;
  const ICON_POWER = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linecap="round"><path d="M8 2.4v5.2M4.6 4.3a5.2 5.2 0 106.8 0"/></svg>`;
  const ICON_SHIELD = `<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8 1.8l5 2.1v3.7c0 3.2-2.1 5.6-5 6.6-2.9-1-5-3.4-5-6.6V3.9l5-2.1z"/><path d="M5.7 8.1l1.6 1.6 3.1-3.2"/></svg>`;

  function mountPopover(mountEl, opts = {}) {
    const state = {
      tab: opts.initialTab || "quota",
      span: "ytd",
      group: opts.initialGroup || "clients",
      cur: "usd",
      clientFilter: null,
      accountFilter: null,
      hoveredBar: null,
      selected: opts.initial || "antigravity",
      running: true,
      paused: new Set(POPOVER_ORDER.filter((id) => SNAPSHOTS[id].defaultPaused)),
    };

    mountEl.innerHTML = `
      <div class="mbp${opts.staticSurface ? " mbp-static" : ""}">
        <div class="mbp-top" data-mbp-pane="quota">
          <div class="mbp-left">
            <div class="mbp-list">
              <div class="mbp-sel"></div>
              ${POPOVER_ORDER.map((id) => `
                <button type="button" class="mbp-row" data-mbp-row="${id}">
                  <span class="mbp-ico"><img src="${ICON(id)}" alt="" draggable="false" /><span class="mbp-work" hidden></span></span>
                  <span class="mbp-name"></span>
                  <span class="mbp-val"></span>
                </button>`).join("")}
            </div>
          </div>
          <div class="mbp-right">
            <div class="mbp-head">
              <div class="mbp-hico"><img src="" alt="" draggable="false" /><span class="mbp-work" hidden></span></div>
              <div class="mbp-hmeta">
                <div class="mbp-htitle"><b></b><span class="mbp-hhero"></span></div>
                <div class="mbp-account"><span class="mbp-hsub"></span><span class="ptb-wrap" hidden></span></div>
              </div>
              <button type="button" class="mbp-ibtn" data-mbp-refresh-one aria-label="Refresh">${ICON_REFRESH}</button>
            </div>
            <div class="mbp-div"></div>
            <div class="mbp-body"></div>
          </div>
        </div>
        <div class="mbp-spend" data-mbp-pane="spend" hidden></div>
        <div class="mbp-foot">
          <button type="button" class="mbp-cbtn" data-mbp-toggle><span class="mbp-sdot"></span><span data-mbp-runlbl></span></button>
          <button type="button" class="mbp-cbtn" data-mbp-refresh-all>${ICON_REFRESH}<span data-mbp-reflbl></span></button>
          <div class="mbp-mseg" role="tablist">
            <button type="button" data-mbp-tab="quota"></button>
            <button type="button" data-mbp-tab="spend"></button>
          </div>
          <span class="mbp-spacer"></span>
          <button type="button" class="mbp-cbtn" data-mbp-settings>${ICON_SLIDERS}<span data-mbp-setlbl></span></button>
          <button type="button" class="mbp-ibtn" data-mbp-power aria-label="Close">${ICON_POWER}</button>
        </div>
      </div>`;

    const root = $(".mbp", mountEl);
    const selEl = $(".mbp-sel", root);
    const rows = $$(".mbp-row", root);
    const bodyEl = $(".mbp-body", root);
    const quotaPane = $('[data-mbp-pane="quota"]', root);
    const spendPane = $('[data-mbp-pane="spend"]', root);
    const tabBtns = $$("[data-mbp-tab]", root);

    function syncTabs() {
      const labels = { quota: t("ui.quota"), spend: t("ui.spend") };
      tabBtns.forEach((b) => {
        b.textContent = labels[b.dataset.mbpTab];
        b.classList.toggle("on", b.dataset.mbpTab === state.tab);
      });
      quotaPane.hidden = state.tab !== "quota";
      spendPane.hidden = state.tab !== "spend";
    }

    function buildChartCaption(v) {
      if (state.span === "today") {
        if (state.hoveredBar !== null && v.bars[state.hoveredBar]) {
          const hr = String(state.hoveredBar).padStart(2, "0");
          const [cost, tok] = v.bars[state.hoveredBar];
          return `${hr}:00–${hr}:59 · ${fmtMoney(cost, state.cur)} · ${fmtCompactTok(tok)}`;
        }
        return tf("ui.todayPace", v.events);
      }
      if (state.hoveredBar !== null && v.bars[state.hoveredBar]) {
        const [dt, cost, tok] = v.bars[state.hoveredBar];
        return `${dt} · ${fmtMoney(cost, state.cur)} · ${fmtCompactTok(tok)}`;
      }
      const avg = v.usd / Math.max(1, v.base.activeDays);
      return tf("ui.activeAvg", fmtMoney(avg, state.cur), v.base.streak);
    }

    function syncSpend() {
      if (state.tab !== "spend") return;
      const zh = lang === "zh";
      const v = computeSpendView(state.span, state.clientFilter, state.accountFilter);
      const spanDefs = [
        ["today", t("ui.today")],
        ["7d", t("ui.7d")],
        ["30d", t("ui.30d")],
        ["ytd", t("ui.year")],
        ["all", t("ui.all")],
      ];
      const yi = zh ? fmtYi(v.tokens) : null;
      const tokMain = `${fmtCompactTok(v.tokens)}${yi ? ` (${yi})` : ""}${v.hasFilter ? "" : " tokens"}`;
      const savTxt = v.saved >= 0.01
        ? tf("ui.saved", fmtMoney(v.saved, state.cur, true))
        : "";

      const peakVal = state.span === "today"
        ? Math.max(...v.bars.map((b) => b[0]), 0)
        : Math.max(...v.bars.map((b) => b[1]), 0);
      const peakTxt = peakVal > 0
        ? `${t("ui.peak")} ${fmtMoney(peakVal, state.cur, true)}${bi(v.base.peakUnit)}`
        : "";
      const barHex = v.activeClient
        ? SPEND_CLIENTS[v.activeClient].hex
        : (state.span === "today" ? "#478577" : "#587BA3");
      const maxBar = Math.max(peakVal, 0.0001);
      const maxTool = Math.max(...v.base.tools.map((x) => x.usd), 0.001);
      const maxAccTok = Math.max(...v.base.accounts.map((x) => x.tokens), 1);
      const [cCR, cIn, cCW, cOut] = v.base.comp;
      const axisTicks = state.span === "today"
        ? v.base.axis
        : v.base.axis.map((x) => (x === "今天" ? t("ui.today") : x));

      spendPane.innerHTML = `
        <div class="mbp-sp-head">
          <div class="mbp-sp-row1">
            <div class="mbp-sp-money">
              <button type="button" data-sp-detail><b>${fmtMoney(v.usd, state.cur)}</b></button>
              <button type="button" class="mbp-cur" data-sp-cur title="${zh ? "切换 USD / CNY（1 USD = 7.25 CNY）" : "Toggle USD / CNY (1 USD = 7.25 CNY)"}">${state.cur.toUpperCase()}</button>
              ${savTxt ? `<span class="mbp-sp-sav">${savTxt}</span>` : ""}
            </div>
            <div class="mbp-spans">
              ${spanDefs.map(([k, l]) => `<button type="button" data-sp-span="${k}" class="${k === state.span ? "on" : ""}">${l}</button>`).join("")}
            </div>
          </div>
          <div class="mbp-sp-row2">
            <button type="button" class="mbp-sp-tokline" data-sp-detail>${tokMain}</button>
            ${!v.hasFilter ? `<span class="mbp-sp-sep">·</span><span class="mbp-sp-hit">${tf("ui.cachePct", v.base.cacheHit)}</span>` : ""}
            ${state.clientFilter ? `<button type="button" class="mbp-sp-chip" data-sp-clear="client"><i style="background:${SPEND_CLIENTS[state.clientFilter].hex}"></i><span>${SPEND_CLIENTS[state.clientFilter].short}</span><em>×</em></button>` : ""}
            ${v.accObj ? `<button type="button" class="mbp-sp-chip" data-sp-clear="account"><span>${v.accObj.label}</span><em>×</em></button>` : ""}
            ${v.hasFilter && v.unfilteredTokens > v.tokens ? `<span class="mbp-sp-ledger">· ${t("ui.total")} ${fmtMoney(v.unfilteredUsd, state.cur, true)}</span>` : ""}
          </div>
        </div>

        <button type="button" class="mbp-sp-chart" data-sp-detail aria-label="${zh ? "查看花费趋势与明细" : "View spend details"}">
          <span class="mbp-sp-cap">
            <span class="mbp-sp-capl${state.hoveredBar !== null ? " hi" : ""}" data-sp-capl>${buildChartCaption(v)}</span>
            <span class="mbp-sp-capr">${peakTxt}</span>
          </span>
          <span class="mbp-sp-bars${state.span === "today" ? " hourly" : ""}" style="--sp-bar:${barHex}">
            ${v.bars.map((b, idx) => {
              const val = state.span === "today" ? b[0] : b[1];
              const hPct = val > 0 ? Math.max(12, Math.round((val / maxBar) * 100)) : 5;
              const isLast = idx === v.bars.length - 1 && state.span !== "today";
              return `<span class="mbp-sp-barcol${val <= 0 ? " zero" : ""}${isLast ? " last" : ""}${state.hoveredBar === idx ? " on" : ""}" data-sp-bar="${idx}"><i style="height:${hPct}%"></i></span>`;
            }).join("")}
          </span>
          <span class="mbp-sp-axis">${axisTicks.map((x) => `<span>${x}</span>`).join("")}</span>
        </button>

        <div class="mbp-sp-split">
          <div class="mbp-sp-col-l">
            <div class="mbp-sp-colh">
              <div class="mbp-gseg">
                <button type="button" data-sp-grp="clients" class="${state.group === "clients" ? "on" : ""}">${t("ui.tools")}</button>
                <button type="button" data-sp-grp="accounts" class="${state.group === "accounts" ? "on" : ""}">${t("ui.accounts")}</button>
              </div>
              <span class="mbp-sp-cnt">${state.group === "clients" ? (zh ? "16 项" : "16") : (zh ? `${v.base.accounts.length} 号` : `${v.base.accounts.length}`)}</span>
            </div>
            <div class="mbp-sp-scroll">
              ${state.group === "clients"
                ? v.base.tools.map((item) => {
                    const meta = SPEND_CLIENTS[item.id];
                    const sel = state.clientFilter === item.id;
                    const w = Math.max(4, Math.round((item.usd / maxTool) * 100));
                    return `
                      <button type="button" class="mbp-sp-item${sel ? " on" : ""}" data-sp-tool="${item.id}">
                        <span class="mbp-sp-itop">
                          <i class="mbp-sp-dot" style="background:${meta.hex}"></i>
                          <span class="mbp-sp-iname">${meta.short}</span>
                          <span class="mbp-sp-ival">${fmtMoney(item.usd, state.cur)}</span>
                        </span>
                        <span class="mbp-sp-ibar"><em style="width:${w}%;background:${meta.hex}"></em></span>
                      </button>`;
                  }).join("")
                : v.base.accounts.map((acc) => {
                    const meta = SPEND_CLIENTS[acc.client];
                    const sel = state.accountFilter === acc.key;
                    const w = acc.tokens > 0 ? Math.max(4, Math.round((acc.tokens / maxAccTok) * 100)) : 0;
                    const rightVal = acc.tokens > 0
                      ? `<span class="mbp-sp-atoks">${fmtCompactTok(acc.tokens)}</span><span class="mbp-sp-ival">${fmtMoney(acc.usd, state.cur, true)}</span>`
                      : `<span class="mbp-sp-zero${acc.active ? " act" : ""}">${acc.active ? (zh ? "当前 · 0" : "Active · 0") : (zh ? "已录 · 0" : "Saved · 0")}</span>`;
                    return `
                      <button type="button" class="mbp-sp-item${sel ? " on" : ""}" data-sp-acc="${acc.key}">
                        <span class="mbp-sp-itop">
                          <i class="mbp-sp-dot" style="background:${meta.hex}"></i>
                          <span class="mbp-sp-iname${acc.active ? " act" : ""}">${acc.label}</span>
                          ${acc.active && acc.tokens > 0 ? `<i class="mbp-sp-actdot"></i>` : ""}
                          <span class="mbp-sp-rpair">${rightVal}</span>
                        </span>
                        <span class="mbp-sp-ibar"><em style="width:${w}%;background:${acc.active && acc.tokens === 0 ? "#478577" : meta.hex}"></em></span>
                      </button>`;
                  }).join("")}
            </div>
          </div>

          <div class="mbp-sp-col-r">
            <div class="mbp-sp-colh">
              <span class="mbp-sp-rh">${t("ui.topModels")}</span>
              <span class="mbp-sp-rsub">${t("ui.apiEquiv")}</span>
            </div>
            ${v.models.length === 0
              ? `<div class="mbp-sp-empty"><b>${zh ? "该账号在此时间段暂无本地消耗" : "No local spend yet in this span"}</b><span>${zh ? "账号已识别并纳入本机账本，产生新对话后自动独立累计。" : "Account tracked in local ledger; future sessions accrue automatically."}</span></div>`
              : `<div class="mbp-sp-models">
                  ${v.models.slice(0, 4).map((m) => `
                    <div class="mbp-sp-mrow">
                      <span>${m.name}</span>
                      <b>${fmtMoney(m.usd, state.cur)}</b>
                    </div>`).join("")}
                </div>
                <div class="mbp-sp-comp">
                  <div class="mbp-sp-cbar">
                    <i style="width:${cCR}%;background:#478577"></i>
                    <i style="width:${cCW}%;background:#C67A52"></i>
                    <i style="width:${cIn}%;background:#587BA3"></i>
                    <i style="width:${cOut}%;background:#857599"></i>
                  </div>
                  <div class="mbp-sp-cleg">
                    <span><i style="background:#478577"></i>${zh ? "缓读" : "CR"} ${cCR}%</span>
                    <span><i style="background:#587BA3"></i>${zh ? "输入" : "In"} ${cIn}%</span>
                    <span><i style="background:#C67A52"></i>${zh ? "缓写" : "CW"} ${cCW}%</span>
                    <span><i style="background:#857599"></i>${zh ? "输出" : "Out"} ${cOut}%</span>
                  </div>
                </div>`}
          </div>
        </div>

        <button type="button" class="mbp-sp-foot" data-sp-detail>
          <span class="mbp-sp-honest">${ICON_SHIELD}<span>${zh ? "API 牌价折算 · 全库日志已去重 18,420 条" : "API list-price equiv · 18,420 dupes removed"}</span></span>
          <span class="mbp-sp-detail">${t("ui.auditSheet")}</span>
        </button>`;
    }

    spendPane.addEventListener("pointermove", (e) => {
      const col = e.target.closest("[data-sp-bar]");
      const next = col ? Number(col.dataset.spBar) : null;
      if (next !== state.hoveredBar) {
        state.hoveredBar = next;
        const cap = $("[data-sp-capl]", spendPane);
        if (cap) {
          const v = computeSpendView(state.span, state.clientFilter, state.accountFilter);
          cap.textContent = buildChartCaption(v);
          cap.classList.toggle("hi", next !== null);
        }
        $$(".mbp-sp-barcol", spendPane).forEach((el, i) => el.classList.toggle("on", i === next));
      }
    });
    spendPane.addEventListener("pointerleave", () => {
      if (state.hoveredBar !== null) {
        state.hoveredBar = null;
        const cap = $("[data-sp-capl]", spendPane);
        if (cap) {
          const v = computeSpendView(state.span, state.clientFilter, state.accountFilter);
          cap.textContent = buildChartCaption(v);
          cap.classList.remove("hi");
        }
        $$(".mbp-sp-barcol.on", spendPane).forEach((el) => el.classList.remove("on"));
      }
    });

    spendPane.addEventListener("click", (e) => {
      const sb = e.target.closest("[data-sp-span]");
      if (sb) { if (opts.onInteract) opts.onInteract(); state.span = sb.dataset.spSpan; state.hoveredBar = null; syncSpend(); return; }
      const gb = e.target.closest("[data-sp-grp]");
      if (gb) { if (opts.onInteract) opts.onInteract(); state.group = gb.dataset.spGrp; syncSpend(); return; }
      const cb = e.target.closest("[data-sp-cur]");
      if (cb) {
        if (opts.onInteract) opts.onInteract();
        setGlobalCurrency(state.cur === "usd" ? "cny" : "usd");
        return;
      }
      const tb = e.target.closest("[data-sp-tool]");
      if (tb) {
        if (opts.onInteract) opts.onInteract();
        const tid = tb.dataset.spTool;
        state.clientFilter = state.clientFilter === tid ? null : tid;
        state.accountFilter = null;
        syncSpend();
        return;
      }
      const ab = e.target.closest("[data-sp-acc]");
      if (ab) {
        if (opts.onInteract) opts.onInteract();
        const key = ab.dataset.spAcc;
        state.accountFilter = state.accountFilter === key ? null : key;
        syncSpend();
        return;
      }
      const clr = e.target.closest("[data-sp-clear]");
      if (clr) {
        if (opts.onInteract) opts.onInteract();
        if (clr.dataset.spClear === "client") state.clientFilter = null;
        if (clr.dataset.spClear === "account") state.accountFilter = null;
        syncSpend();
        return;
      }
      if (e.target.closest("[data-sp-detail]")) {
        if (opts.onInteract) opts.onInteract();
        Object.assign(ledgerState, {
          span: state.span, cur: state.cur, clientFilter: state.clientFilter,
          accountFilter: state.accountFilter, hoveredCell: null,
        });
        renderBentoLedger();
        const lc = $("#ledgerCard");
        if (lc) lc.scrollIntoView({ behavior: "smooth", block: "center" });
      }
    });

    tabBtns.forEach((b) => b.addEventListener("click", () => {
      if (opts.onInteract) opts.onInteract();
      state.tab = b.dataset.mbpTab;
      render(false);
    }));

    function syncSidebar() {
      const idx = Math.max(0, POPOVER_ORDER.indexOf(state.selected));
      const selHex = TINT[state.selected] || "#5479B2";
      selEl.style.transform = `translate3d(0, ${idx * 36}px, 0)`;
      selEl.style.setProperty("--row-accent", selHex);

      rows.forEach((row) => {
        const id = row.dataset.mbpRow;
        const s = SNAPSHOTS[id];
        const isPaused = !state.running || state.paused.has(id);
        const isSel = id === state.selected;
        row.classList.toggle("on", isSel);
        row.classList.toggle("paused", isPaused);
        $(".mbp-name", row).textContent = s.short;
        $(".mbp-work", row).hidden = isPaused || !s.working;
        const valEl = $(".mbp-val", row);
        if (isPaused) {
          valEl.className = "mbp-val pause-tag";
          valEl.textContent = t("ui.paused");
        } else {
          valEl.className = `mbp-val${pctClass(s.level)}`;
          valEl.textContent = s.sidebarVal || `${s.level}%`;
        }
      });
    }

    function syncDetail(animateBars = false) {
      const id = state.selected;
      const s = SNAPSHOTS[id];
      const hex = TINT[id] || "#5479B2";
      const isPaused = !state.running || state.paused.has(id);

      const hImg = $(".mbp-hico img", root);
      hImg.src = ICON(id);
      hImg.style.opacity = isPaused ? "0.5" : "1";
      $(".mbp-hico .mbp-work", root).hidden = isPaused || !s.working;
      $(".mbp-htitle b", root).textContent = s.title;
      const ptbWrap = $(".mbp-account .ptb-wrap", root);
      const ptbInner = planBadgeInner(s.badge);
      ptbWrap.innerHTML = ptbInner;
      ptbWrap.hidden = !ptbInner;
      const account = $(".mbp-hsub", root);
      const subtitle = bi(s.sub);
      account.textContent = ptbInner && subtitle.includes("@") ? subtitle.split(" · ")[0] : subtitle;
      account.title = subtitle;

      const heroEl = $(".mbp-hhero", root);
      if (isPaused) {
        heroEl.className = "mbp-hhero";
        heroEl.style.color = "rgba(255,255,255,0.38)";
        heroEl.textContent = "—";
      } else {
        heroEl.style.color = "";
        heroEl.className = `mbp-hhero${s.credits ? " credits" : ""}${pctClass(s.level)}`;
        heroEl.textContent = s.heroVal || `${s.level}%`;
      }

      if (isPaused) {
        const msg = !state.running
          ? t("ui.monitoringPaused")
          : tf("ui.appPaused", s.short);
        const btnTxt = t("ui.resume");
        bodyEl.innerHTML = `
          <div class="mbp-empty">
            <div>${msg}</div>
            <button type="button" class="mbp-cbtn accent" data-mbp-resume>${btnTxt}</button>
          </div>`;
        $("[data-mbp-resume]", bodyEl).addEventListener("click", () => {
          if (opts.onInteract) opts.onInteract();
          state.running = true;
          state.paused.delete(id);
          render(true);
        });
      } else {
        const wins = s.windows || [];
        const multiAcctMap = { codex: 3, antigravity: 2 };
        const multiCnt = multiAcctMap[id];
        const multiBtn = multiCnt
          ? `<button type="button" class="mbp-macct" data-mbp-open-acct="${id}"><span>${tf("ui.multiAcct", multiCnt)}</span></button>`
          : "";
        bodyEl.innerHTML = wins.map(([lbl, pct, cd, pri, customVal]) => `
          <div class="mbp-mrow${pri ? " pri" : ""}">
            <div class="mbp-mline">
              <span class="mbp-mlbl">${bi(lbl)}</span>
              <span class="mbp-mpct${pctClass(pct)}">${customVal ? bi(customVal) : `${pct}%`}</span>
              <span class="mbp-mcd">${bi(cd)}</span>
            </div>
            <div class="mbp-bar" style="${barStyle(pct, hex)}"><i style="width:${animateBars ? 6 : clamp(pct, 4, 100)}%" data-target-w="${clamp(pct, 4, 100)}"></i></div>
          </div>`).join("") + (s.note ? `<div class="mbp-sub" style="--sub-accent:${hex}"><i>✦</i><span>${bi(s.note)}</span></div>` : "") + multiBtn;

        const maBtn = $("[data-mbp-open-acct]", bodyEl);
        if (maBtn) {
          maBtn.addEventListener("click", () => {
            if (opts.onInteract) opts.onInteract();
            state.tab = "spend";
            state.group = "accounts";
            state.clientFilter = maBtn.dataset.mbpOpenAcct;
            state.accountFilter = null;
            render(false);
          });
        }

        if (animateBars) {
          requestAnimationFrame(() => requestAnimationFrame(() => {
            $$("[data-target-w]", bodyEl).forEach((b) => { b.style.width = `${b.dataset.targetW}%`; });
          }));
        }
      }
    }

    function syncFooter() {
      $(".mbp-sdot", root).classList.toggle("off", !state.running);
      $("[data-mbp-runlbl]", root).textContent = state.running
        ? t("ui.running")
        : t("ui.paused");
      $("[data-mbp-reflbl]", root).textContent = t("ui.refresh");
      $("[data-mbp-setlbl]", root).textContent = t("ui.settings");
    }

    function render(animateBars = false) {
      syncTabs();
      syncSidebar();
      syncDetail(animateBars);
      syncSpend();
      syncFooter();
    }

    function select(id, fromUser = false) {
      if (!SNAPSHOTS[id]) return;
      if (fromUser && opts.onInteract) opts.onInteract();
      if (fromUser && state.tab !== "quota") { state.tab = "quota"; syncTabs(); }
      if (state.selected === id) return;
      state.selected = id;
      syncSidebar();
      syncDetail(false);
    }

    rows.forEach((row) => {
      const id = row.dataset.mbpRow;
      row.addEventListener("pointerenter", () => select(id, true));
      row.addEventListener("click", () => select(id, true));
    });

    // Smooth wheel scrolling inside model body without hijacking page scroll unnecessarily
    bodyEl.addEventListener("wheel", (e) => {
      if (bodyEl.scrollHeight > bodyEl.clientHeight) e.stopPropagation();
    }, { passive: true });

    function spinAndPulse(btn) {
      if (opts.onInteract) opts.onInteract();
      btn.classList.remove("spin-once");
      void btn.offsetWidth;
      btn.classList.add("spin-once");
      syncDetail(true);
    }

    $("[data-mbp-refresh-one]", root).addEventListener("click", (e) => spinAndPulse(e.currentTarget));
    $("[data-mbp-refresh-all]", root).addEventListener("click", (e) => spinAndPulse(e.currentTarget));
    $("[data-mbp-toggle]", root).addEventListener("click", () => {
      if (opts.onInteract) opts.onInteract();
      state.running = !state.running;
      render(state.running);
    });
    $("[data-mbp-settings]", root).addEventListener("click", () => {
      if (opts.onInteract) opts.onInteract();
      const sc = $("#settingsCard");
      if (sc) {
        sc.scrollIntoView({ behavior: "smooth", block: "center" });
        const art = $("#bentoWinArt");
        if (art) { art.classList.add("focus-settings"); setTimeout(() => art.classList.remove("focus-settings"), 2200); }
      }
    });
    $("[data-mbp-power]", root).addEventListener("click", () => {
      if (opts.onInteract) opts.onInteract();
      if (opts.onClose) opts.onClose();
      else { state.running = !state.running; render(state.running); }
    });

    langListeners.push(() => render(false));
    render(false);

    return {
      select,
      getSelected: () => state.selected,
      getCurrency: () => state.cur,
      setCurrency: (nextCur) => {
        if (state.cur !== nextCur) {
          state.cur = nextCur;
          syncSpend();
        }
      },
      wakeAndSelect: (id) => {
        if (!SNAPSHOTS[id]) return;
        state.tab = "quota";
        state.running = true;
        state.paused.delete(id);
        state.selected = id;
        render(false);
      },
    };
  }

  /* ------------------------------------------------------------------ toast + download */
  const toastEl = $("#toast");
  let toastTimer;
  function toast(msg) {
    toastEl.textContent = msg;
    toastEl.classList.add("on");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toastEl.classList.remove("on"), 2600);
  }
  $$("[data-repo]").forEach((a) => {
    const cfg = window.AG_CONFIG || {};
    if (cfg.repoUrl) a.href = cfg.repoUrl;
  });
  $$("[data-download]").forEach((a) => {
    const cfg = window.AG_CONFIG || {};
    if (cfg.downloadUrl) {
      a.href = cfg.downloadUrl;
      if (cfg.fileName) a.setAttribute("download", cfg.fileName);
      return;
    }
    a.addEventListener("click", (e) => {
      if (a.closest("#download")) { e.preventDefault(); toast(t("toast.soon")); }
    });
  });

  /* ------------------------------------------------------------------ nav */
  const nav = $("#nav");
  function onScroll() { nav.classList.toggle("scrolled", window.scrollY > 12); }
  window.addEventListener("scroll", onScroll, { passive: true });

  /* ------------------------------------------------------------------ reveal */
  const io = new IntersectionObserver((entries) => {
    entries.forEach((e) => { if (e.isIntersecting) { e.target.classList.add("in"); io.unobserve(e.target); } });
  }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
  function observeReveals(root = document) {
    $$(".reveal:not(.in)", root).forEach((el) => {
      const sibs = $$(":scope > .reveal", el.parentElement);
      el.style.setProperty("--d", `${Math.min(sibs.indexOf(el), 6) * 0.08}s`);
      io.observe(el);
    });
  }
  function watchVisible(el, cb) {
    const o = new IntersectionObserver((es) => es.forEach((e) => cb(e.isIntersecting)), { threshold: 0.01 });
    o.observe(el);
  }

  /* ------------------------------------------------------------------ image loading */
  const imgCache = new Map();
  function loadImg(src) {
    if (!imgCache.has(src)) {
      imgCache.set(src, new Promise((res, rej) => { const i = new Image(); i.decoding = "async"; i.onload = () => res(i); i.onerror = rej; i.src = src; }));
    }
    return imgCache.get(src);
  }

  /* ================================================================== HERO STAGE */
  const stage = $("#stage");
  const inner = $("#stageInner");
  const pop = $("#pop");
  const isCompactStage = () => window.matchMedia("(max-width: 720px), (hover: none)").matches;
  const stageLogicalW = () => inner.offsetWidth || 1240;
  let stageScale = 1, activeDock = null, hideTipTimer = 0;
  function fitStage() {
    const lw = stageLogicalW();
    stageScale = (stage.clientWidth || lw) / lw;
    inner.style.transform = `scale(${stageScale})`;
    if (pop.classList.contains("open")) placePop();
    if (activeDock) positionDockOverlay(activeDock);
  }
  new ResizeObserver(fitStage).observe(stage);

  // Curated 10 classical paintings: shuffled random deck + smooth crossfade
  const wallEls = [$("#wallA"), $("#wallB")];
  const wallPlaque = $("#wallPlaque");
  const wallMeta = $("#wallMeta");
  let wallDeck = [], wallPos = 0, wallLayer = 0;

  function makeShuffledDeck(avoidFirst = -1) {
    const arr = WALLPAPERS.map((_, i) => i);
    for (let i = arr.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [arr[i], arr[j]] = [arr[j], arr[i]];
    }
    if (arr[0] === avoidFirst && arr.length > 1) [arr[0], arr[1]] = [arr[1], arr[0]];
    return arr;
  }
  wallDeck = makeShuffledDeck();
  let wallIdx = wallDeck[0];
  wallEls[0].src = WALLPAPERS[wallIdx].src;
  wallEls[1].src = WALLPAPERS[wallDeck[1 % wallDeck.length]].src;

  function syncWallMeta() {
    const w = WALLPAPERS[wallIdx];
    wallMeta.textContent = lang === "zh" ? w.zh : w.en;
  }
  async function nextRandomWallpaper(spinBtn = false) {
    wallPos++;
    if (wallPos >= wallDeck.length) {
      wallDeck = makeShuffledDeck(wallIdx);
      wallPos = 0;
    }
    const target = wallDeck[wallPos];
    if (spinBtn) {
      wallPlaque.classList.remove("spin");
      void wallPlaque.offsetWidth;
      wallPlaque.classList.add("spin");
    }
    try { await loadImg(WALLPAPERS[target].src); } catch (_) { return; }
    wallIdx = target;
    const nextLayer = 1 - wallLayer;
    wallEls[nextLayer].src = WALLPAPERS[wallIdx].src;
    wallEls[nextLayer].classList.add("on");
    wallEls[wallLayer].classList.remove("on");
    wallLayer = nextLayer;
    syncWallMeta();
  }
  wallPlaque.addEventListener("click", (e) => {
    e.stopPropagation();
    nextRandomWallpaper(true);
  });
  langListeners.push(syncWallMeta);

  // Menu bar labels + clock
  function renderMenubar() {
    $("#mbFinder").textContent = t("mb.finder");
    $("#mbMenus").innerHTML = t("mb.menus").map((m) => `<span>${m}</span>`).join("");
    const d = new Date();
    const hm = `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`;
    const wk = (() => {
      if (lang === "zh") return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][d.getDay()];
      try { return d.toLocaleDateString(LANG_TAGS[lang] || "en-US", { weekday: "short" }); }
      catch (_) { return d.toLocaleDateString("en-US", { weekday: "short" }); }
    })();
    $("#mbClock").textContent = `${wk} ${hm}`;
  }
  langListeners.push(renderMenubar);
  setInterval(renderMenubar, 30000);

  // Dock + live gliding HoverTooltipCard
  const DOCK = ["finder", "safari", "antigravity", "codex", "cursor", "grokbot", "claude", "workbuddy", "|", "settings"];
  const SYS_LABEL = { finder: ["Finder", "访达"], safari: ["Safari", "Safari 浏览器"], settings: ["System Settings", "系统设置"] };
  const dockEl = $("#dock");
  const liveTip = $("#liveTip");
  const labelEl = $("#dockLabel");
  const dockTiles = {};
  const dockItemEls = [];

  DOCK.forEach((id) => {
    if (id === "|") { const s = document.createElement("div"); s.className = "dock-sep"; dockEl.appendChild(s); return; }
    const item = document.createElement("div");
    item.className = "dock-item";
    item.dataset.id = id;
    if (!DEMO[id]) item.dataset.sys = "1";
    item.innerHTML = `<img src="${ICON(id)}" alt="" draggable="false" />`;
    if (DEMO[id]) {
      const c = document.createElement("canvas");
      c.width = c.height = 256;
      item.appendChild(c);
      dockTiles[id] = { item, canvas: c, ctx: c.getContext("2d"), motion: null };
    }
    dockEl.appendChild(item);
    dockItemEls.push(item);
  });

  const toStage = (el) => {
    const r = el.getBoundingClientRect(), s = inner.getBoundingClientRect();
    return { x: (r.left - s.left) / stageScale, y: (r.top - s.top) / stageScale, w: r.width / stageScale, h: r.height / stageScale };
  };

  function positionDockOverlay(id) {
    const item = dockEl.querySelector(`[data-id="${id}"]`);
    if (!item || !item.offsetWidth) {
      setDockActive(null);
      updateDockMagnification(null);
      return false;
    }
    const b = toStage(item);
    const cx = b.x + b.w / 2;
    labelEl.style.setProperty("--lx", `${cx}px`);
    if (SNAPSHOTS[id]) {
      const w = liveTip.offsetWidth || 320;
      const tx = Math.round(clamp(cx - w / 2, 10, stageLogicalW() - w - 10));
      liveTip.style.setProperty("--tx", `${tx}px`);
    }
    return true;
  }

  function setDockActive(id) {
    clearTimeout(hideTipTimer);
    if (activeDock === id) return;
    if (id) {
      const checkItem = dockEl.querySelector(`[data-id="${id}"]`);
      if (!checkItem || !checkItem.offsetWidth) id = null;
    }
    activeDock = id;
    Object.entries(dockTiles).forEach(([k, d]) => {
      if (d.motion) d.motion.target = k === id ? 1 : 0;
    });
    if (!id) {
      labelEl.classList.remove("on");
      hideTipTimer = setTimeout(() => {
        liveTip.classList.remove("on");
        liveTip.setAttribute("aria-hidden", "true");
      }, 80);
      ensureLoop();
      return;
    }
    const name = DEMO[id] ? DEMO[id].name : appName(SYS_LABEL[id] || id);
    labelEl.textContent = name;
    labelEl.classList.add("on");

    if (SNAPSHOTS[id]) {
      liveTip.innerHTML = renderHoverCardHTML(id);
      positionDockOverlay(id);
      liveTip.classList.add("on");
      liveTip.setAttribute("aria-hidden", "false");
      const d = dockTiles[id];
      if (d && d.motion) d.motion.kick((Math.random() > 0.5 ? 1 : -1) * 0.65);
    } else {
      positionDockOverlay(id);
      liveTip.classList.remove("on");
      liveTip.setAttribute("aria-hidden", "true");
    }
    ensureLoop();
  }
  langListeners.push(() => {
    if (activeDock) {
      const name = DEMO[activeDock] ? DEMO[activeDock].name : appName(SYS_LABEL[activeDock] || activeDock);
      labelEl.textContent = name;
      if (SNAPSHOTS[activeDock]) liveTip.innerHTML = renderHoverCardHTML(activeDock);
      positionDockOverlay(activeDock);
    }
  });

  function updateDockMagnification(stageX) {
    dockItemEls.forEach((item) => {
      if (!item.offsetWidth || stageX === null) {
        item.style.setProperty("--ms", "1");
        item.style.setProperty("--dy", "0px");
        return;
      }
      const b = toStage(item);
      const dist = Math.abs(stageX - (b.x + b.w / 2));
      const g = Math.exp(-(dist * dist) / (2 * 50 * 50));
      const scale = 1 + 0.18 * g;
      const dy = -11 * g;
      item.style.setProperty("--ms", scale.toFixed(3));
      item.style.setProperty("--dy", `${dy.toFixed(1)}px`);
    });
  }

  function focusDockItem(id) {
    const item = dockEl.querySelector(`[data-id="${id}"]`);
    if (!item || !item.offsetWidth) return;
    const b = toStage(item);
    updateDockMagnification(b.x + b.w / 2);
    setDockActive(id);
  }

  // Hero Stage Menu Bar Popover (seamless single-contour macOS NSPopover geometry)
  const popGlass = $("#popGlass");
  const popRimPath = $("#popRimPath");
  const gauge = $("#mbGauge");
  const ctxMenu = $("#ctxMenu");
  let mbSelectedIcon = "default";
  const MB_HERO_ICON_PX = 19.5;
  if (gauge) gauge.style.setProperty("--mb-ico-sz", `${MB_HERO_ICON_PX}px`);
  let ctxSubOpen = false;
  let lastTouch = -1e9;
  function userTouched() { lastTouch = performance.now(); }

  function setCtx(open) {
    if (!ctxMenu) return;
    if (open && pop.classList.contains("open")) setPop(false);
    if (!open) ctxSubOpen = false;
    ctxMenu.classList.toggle("open", open);
    ctxMenu.setAttribute("aria-hidden", String(!open));
    if (open) renderCtxMenu();
  }

  function applyMenuBarIcon(id) {
    if (id) mbSelectedIcon = id;
    if (gauge) {
      gauge.style.setProperty("--mb-ico-sz", `${MB_HERO_ICON_PX}px`);
      gauge.innerHTML = renderMbGlyph(mbSelectedIcon);
    }
    syncMbiSection();
    if (ctxMenu && ctxMenu.classList.contains("open")) renderCtxMenu();
  }

  let ctxRunning = true;

  function renderCtxMenu() {
    if (!ctxMenu) return;
    ctxMenu.innerHTML = `
      <div class="ctx-panel">
        <div class="ctx-head">
          <span class="ctx-brand"><b>Nous</b><em>v${window.AG_CONFIG.version}</em></span>
          <button type="button" class="ctx-status${ctxRunning ? " on" : ""}" data-ctx-run><i></i>${ctxRunning ? t("ui.running") : t("ui.paused")}</button>
        </div>
        <div class="ctx-sec-lbl"><span>${t("ui.quickIcons")}</span><span>6×2</span></div>
        <div class="ctx-qgrid">
          ${MB_QUICK_FAVS.map((id) => `<button type="button" class="ctx-tile${id === mbSelectedIcon ? " on" : ""}" data-ctx-ico="${id}" title="${bi(MB_ICONS.find((x) => x[0] === id)[1])}">${renderMbGlyph(id)}</button>`).join("")}
        </div>
        <button type="button" class="ctx-item${ctxSubOpen ? " on" : ""}" data-ctx-all>
          <span>${t("ui.all60Icons")}</span><span>▸</span>
        </button>
        <button type="button" class="ctx-item" data-ctx-jump-icons>
          <span>${t("ui.browseGallery")}</span><span>↗</span>
        </button>
      </div>
      <div class="ctx-sub${ctxSubOpen ? " open" : ""}">
        <div class="ctx-sec-lbl"><span>${t("ui.all61Live")}</span></div>
        <div class="ctx-fgrid">
          ${MB_ICONS.map(([id, nm]) => `<button type="button" class="ctx-tile${id === mbSelectedIcon ? " on" : ""}" data-ctx-ico="${id}" title="${bi(nm)}">${renderMbGlyph(id)}</button>`).join("")}
        </div>
      </div>`;
  }

  if (ctxMenu) {
    ctxMenu.addEventListener("click", (e) => {
      e.stopPropagation();
      userTouched();
      if (e.target.closest("[data-ctx-run]")) { ctxRunning = !ctxRunning; renderCtxMenu(); return; }
      const ico = e.target.closest("[data-ctx-ico]");
      if (ico) { applyMenuBarIcon(ico.dataset.ctxIco); return; }
      if (e.target.closest("[data-ctx-all]")) { ctxSubOpen = !ctxSubOpen; renderCtxMenu(); return; }
      if (e.target.closest("[data-ctx-jump-icons]")) {
        setCtx(false);
        const sec = $("#icons");
        if (sec) sec.scrollIntoView({ behavior: "smooth" });
      }
    });
  }

  function popoverContourPath(cx) {
    const c = clamp(Math.round(cx * 2) / 2, 38, 410);
    return `M 20 12 L ${(c - 15).toFixed(1)} 12 C ${(c - 9).toFixed(1)} 12 ${(c - 4.8).toFixed(1)} 1.5 ${c.toFixed(1)} 1.5 C ${(c + 4.8).toFixed(1)} 1.5 ${(c + 9).toFixed(1)} 12 ${(c + 15).toFixed(1)} 12 L 428 12 A 20 20 0 0 1 448 32 L 448 336 A 20 20 0 0 1 428 356 L 20 356 A 20 20 0 0 1 0 336 L 0 32 A 20 20 0 0 1 20 12 Z`;
  }

  function placePop() {
    const g = toStage(gauge);
    const left = clamp(g.x + g.w / 2 - 224, 8, stageLogicalW() - 448 - 8);
    const cx = g.x + g.w / 2 - left;
    pop.style.left = `${left}px`;
    pop.style.setProperty("--pop-ox", `${((cx / 448) * 100).toFixed(1)}%`);
    const d = popoverContourPath(cx);
    popGlass.style.clipPath = `path("${d}")`;
    popGlass.style.webkitClipPath = `path("${d}")`;
    popRimPath.setAttribute("d", d);
  }
  function setPop(open) {
    if (open && ctxMenu && ctxMenu.classList.contains("open")) setCtx(false);
    if (open && isCompactStage()) {
      setDockActive(null);
      updateDockMagnification(null);
    }
    placePop();
    pop.classList.toggle("open", open);
    gauge.classList.toggle("on", open);
    pop.setAttribute("aria-hidden", String(!open));
  }

  const stagePopover = mountPopover($("#stagePopMount"), {
    initial: "antigravity",
    onInteract: userTouched,
    onClose: () => setPop(false),
  });

  let gaugeHoverTimer = 0;
  gauge.addEventListener("pointerenter", (e) => {
    if (e.pointerType === "touch") return;
    if (ctxMenu && ctxMenu.classList.contains("open")) return;
    userTouched();
    clearTimeout(gaugeHoverTimer);
    if (!pop.classList.contains("open")) {
      gaugeHoverTimer = setTimeout(() => setPop(true), 110);
    }
  });
  gauge.addEventListener("pointerleave", () => clearTimeout(gaugeHoverTimer));
  gauge.addEventListener("click", (e) => {
    e.stopPropagation();
    userTouched();
    clearTimeout(gaugeHoverTimer);
    if (ctxMenu && ctxMenu.classList.contains("open")) { setCtx(false); return; }
    setPop(!pop.classList.contains("open"));
  });
  gauge.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    e.stopPropagation();
    userTouched();
    clearTimeout(gaugeHoverTimer);
    setCtx(!(ctxMenu && ctxMenu.classList.contains("open")));
  });

  // Clicking desktop wallpaper dismisses popover / context menu / active mobile Dock card
  inner.addEventListener("click", (e) => {
    if (e.target.closest("#pop, #ctxMenu, #mbGauge, #dock, #wallPlaque")) return;
    if (ctxMenu && ctxMenu.classList.contains("open")) {
      userTouched();
      setCtx(false);
    } else if (pop.classList.contains("open")) {
      userTouched();
      setPop(false);
    } else if (activeDock) {
      userTouched();
      updateDockMagnification(null);
      setDockActive(null);
    }
  });

  // Pointer & Touch → Dock
  let lastPX = null, lastDockTouch = false;
  function hitTestDock(stageX) {
    let closestId = null, bestDist = 46;
    dockItemEls.forEach((it) => {
      if (!it.offsetWidth) return;
      const b = toStage(it);
      const bonus = it.dataset.id === activeDock ? 5.5 : 0;
      const d = Math.abs(stageX - (b.x + b.w / 2)) - bonus;
      if (d < bestDist) { bestDist = d; closestId = it.dataset.id; }
    });
    return closestId;
  }

  dockEl.addEventListener("pointerdown", (e) => {
    lastDockTouch = e.pointerType === "touch";
    if (e.pointerType !== "touch") return;
    userTouched();
    if (pop.classList.contains("open")) setPop(false);
    const sRect = inner.getBoundingClientRect();
    const stageX = (e.clientX - sRect.left) / stageScale;
    const item = e.target.closest(".dock-item");
    const id = (item && item.offsetWidth ? item.dataset.id : null) || hitTestDock(stageX);
    if (id) {
      const targetEl = dockEl.querySelector(`[data-id="${id}"]`);
      const b = targetEl ? toStage(targetEl) : { x: stageX, w: 0 };
      updateDockMagnification(b.x + b.w / 2);
      const wasActive = activeDock === id;
      setDockActive(id);
      if (wasActive && dockTiles[id] && dockTiles[id].motion) {
        dockTiles[id].motion.kick((Math.random() > 0.5 ? 1 : -1) * 0.75);
        ensureLoop();
      }
    }
    lastPX = e.clientX;
  });

  dockEl.addEventListener("pointermove", (e) => {
    userTouched();
    if (e.pointerType === "touch" && pop.classList.contains("open")) setPop(false);
    const sRect = inner.getBoundingClientRect();
    const stageX = (e.clientX - sRect.left) / stageScale;
    updateDockMagnification(stageX);

    const closestId = hitTestDock(stageX);
    if (e.pointerType !== "touch" || closestId) setDockActive(closestId);

    if (lastPX !== null && activeDock && dockTiles[activeDock] && dockTiles[activeDock].motion) {
      dockTiles[activeDock].motion.kick(clamp((e.clientX - lastPX) * 0.014, -0.55, 0.55));
    }
    lastPX = e.clientX;
  });
  dockEl.addEventListener("pointerleave", (e) => {
    lastPX = null;
    if (e.pointerType === "touch") return;
    updateDockMagnification(null);
    setDockActive(null);
  });
  dockEl.addEventListener("pointercancel", () => { lastPX = null; });
  dockEl.addEventListener("click", (e) => {
    const item = e.target.closest(".dock-item");
    if (!item || !item.offsetWidth) return;
    userTouched();
    const id = item.dataset.id;
    if (dockTiles[id] && dockTiles[id].motion) dockTiles[id].motion.kick(0.95);
    if (lastDockTouch || isCompactStage()) {
      if (pop.classList.contains("open")) setPop(false);
      focusDockItem(id);
      if (POPOVER_ORDER.includes(id)) stagePopover.wakeAndSelect(id);
      ensureLoop();
      return;
    }
    if (POPOVER_ORDER.includes(id)) {
      stagePopover.wakeAndSelect(id);
      if (!pop.classList.contains("open")) setPop(true);
    } else if (id === "settings") {
      const sc = $("#settingsCard");
      if (sc) sc.scrollIntoView({ behavior: "smooth", block: "center" });
    }
  });

  // Gentle idle showcase (yields immediately when visitor interacts)
  const POP_TOUR = ["antigravity", "cursor", "workbuddy", "grokbot", "codex"];
  const DOCK_TOUR = ["codex", "antigravity", "cursor", "grokbot", "claude", "workbuddy"];
  let popI = 0, dockI = 0, stageVisible = false;
  setTimeout(() => {
    if (isCompactStage()) focusDockItem(DOCK_TOUR[0]);
    else setPop(true);
  }, reduceMotion ? 0 : 650);
  setInterval(() => {
    if (!stageVisible || reduceMotion || performance.now() - lastTouch < 8000) return;
    if (isCompactStage() && !pop.classList.contains("open")) {
      focusDockItem(DOCK_TOUR[++dockI % DOCK_TOUR.length]);
    } else if (pop.classList.contains("open")) {
      stagePopover.select(POP_TOUR[++popI % POP_TOUR.length], false);
    }
  }, 3400);
  setInterval(() => {
    if (!stageVisible || reduceMotion || document.hidden) return;
    nextRandomWallpaper(false);
  }, 15000);
  watchVisible(stage, (v) => { stageVisible = v; if (v) ensureLoop(); });

  /* ================================================================== BENTO INTERACTIVE CARDS */
  // Card 1: Interactive Hover Card + Mini Dock switcher
  const BENTO_HOVER_APPS = ["antigravity", "cursor", "codex", "grokbot", "claude"];
  const bentoTip = $("#bentoTip");
  const bentoMiniDock = $("#bentoMiniDock");
  let bentoHoverId = "antigravity";

  bentoMiniDock.innerHTML = `<span class="mini-dock-sel" id="bentoMiniSel"></span>` +
    BENTO_HOVER_APPS.map((id) => `<button type="button" data-bento-app="${id}" role="tab" aria-label="${SNAPSHOTS[id].title}"><img src="${ICON(id)}" alt="" draggable="false" /></button>`).join("");
  const bentoMiniSel = $("#bentoMiniSel");

  function syncBentoMiniSel() {
    const btn = $(`[data-bento-app="${bentoHoverId}"]`, bentoMiniDock);
    const idx = Math.max(0, BENTO_HOVER_APPS.indexOf(bentoHoverId));
    const x = btn && btn.offsetWidth ? (btn.offsetLeft - bentoMiniSel.offsetLeft) : idx * 50;
    bentoMiniSel.style.transform = `translate3d(${x}px, 0, 0)`;
  }

  function setBentoHover(id, anim = false) {
    if (!SNAPSHOTS[id]) return;
    const changed = bentoHoverId !== id;
    bentoHoverId = id;
    syncBentoMiniSel();
    bentoTip.innerHTML = renderHoverCardHTML(id);
    if (anim && changed && !reduceMotion) {
      bentoTip.classList.remove("swap");
      void bentoTip.offsetWidth;
      bentoTip.classList.add("swap");
    }
  }
  $$("[data-bento-app]", bentoMiniDock).forEach((btn) => {
    btn.addEventListener("pointerenter", (e) => { if (e.pointerType !== "touch") setBentoHover(btn.dataset.bentoApp, true); });
    btn.addEventListener("click", () => setBentoHover(btn.dataset.bentoApp, true));
  });
  new ResizeObserver(syncBentoMiniSel).observe(bentoMiniDock);
  langListeners.push(() => setBentoHover(bentoHoverId));
  setBentoHover("antigravity");

  // Card 2: Full interactive MenuBarPopoverView inside Bento (defaults to Multi-Account Spend tab!)
  const bentoPopover = mountPopover($("#bentoPopMount"), { staticSurface: true, initial: "codex", initialTab: "spend", initialGroup: "accounts" });
  const bentoPopArt = $("#bentoPopArt");
  const bentoPopScale = $("#bentoPopScale");
  function fitBentoPop() {
    const availW = (bentoPopArt.clientWidth || 520) - 16;
    const availH = (bentoPopArt.clientHeight || 400) - 16;
    const sc = Math.min(1, availW / 448, availH / 344);
    bentoPopScale.style.transform = `translate(-50%, -50%) scale(${sc.toFixed(3)})`;
  }
  new ResizeObserver(fitBentoPop).observe(bentoPopArt);

  // Card 2B: Interactive 1:1 TokenSpendDetailSheet (4 KPI tiles + 16-week Braun Quantile Heatmap + Multi-Account Grid + Audit)
  const ledgerMount = $("#bentoLedgerMount");
  const ledgerState = { span: "ytd", cur: "usd", clientFilter: null, accountFilter: null, hoveredCell: null };

  // 16 weeks × 7 days = 112 days (column-major: week 0..15, day 0..6) matching BraunHeatmapSection
  const HEAT_16W = [
    [0,1,1,0,2,1,0], [1,1,2,1,2,0,1], [0,2,1,2,3,1,1], [1,2,2,1,3,2,0],
    [1,2,3,2,2,1,1], [2,1,2,3,4,2,1], [1,3,2,2,3,2,2], [2,3,3,2,4,3,1],
    [1,2,3,4,3,2,2], [2,3,4,3,4,2,2], [2,2,3,4,3,3,2], [3,4,3,2,4,3,2],
    [2,3,4,4,3,3,2], [3,4,3,4,4,2,3], [3,4,4,3,4,3,3], [4,3,4,4,4,3,4],
  ];
  const heatDayMeta = (w, d) => {
    const daysAgo = (15 - w) * 7 + (6 - d);
    const dt = new Date(2026, 11, 12 - daysAgo);
    const ymd = `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, "0")}-${String(dt.getDate()).padStart(2, "0")}`;
    const lv = HEAT_16W[w][d];
    const cost = lv === 0 ? 0 : [0, 8.4, 21.6, 44.8, 76.2][lv] + ((w * 7 + d) % 5) * 1.3;
    const tok = Math.round(cost * 16_100_000);
    return { ymd, lv, cost, tok };
  };

  function renderBentoLedger() {
    if (!ledgerMount) return;
    const zh = lang === "zh";
    const v = computeSpendView(ledgerState.span, ledgerState.clientFilter, ledgerState.accountFilter);
    const spanDefs = [
      ["today", ["Today", "今日"]],
      ["7d", ["7d", "7天"]],
      ["30d", ["30d", "30天"]],
      ["ytd", ["Year", "今年"]],
      ["all", ["All", "All"]],
    ];
    const spanLbl = bi(v.base.label);
    const yi = zh ? fmtYi(v.tokens) : null;
    const tokSub = zh
      ? `${yi ? `${yi} · ` : ""}${v.events.toLocaleString("en-US")} 次去重请求`
      : `${v.events.toLocaleString("en-US")} deduped turns`;
    const accounts = v.base.accounts.filter(a => !ledgerState.clientFilter || a.client === ledgerState.clientFilter);
    const maxAccTok = Math.max(...accounts.map((a) => a.tokens), 1);

    const selectedDays = { today: 1, "7d": 7, "30d": 30 }[ledgerState.span] ?? 112;
    let heatRightHTML = "";
    if (ledgerState.hoveredCell) {
      const m = heatDayMeta(ledgerState.hoveredCell[0], ledgerState.hoveredCell[1]);
      heatRightHTML = `<span class="ldg-hread">${m.ymd} · ${fmtMoney(m.cost * v.ratio, ledgerState.cur)} · ${fmtCompactTok(Math.round(m.tok * v.ratio))}</span>`;
    } else {
      heatRightHTML = `
        <span class="ldg-hleg">
          <em>${zh ? "低" : "Low"}</em>
          <i class="l0"></i><i class="l1"></i><i class="l2"></i><i class="l3"></i><i class="l4"></i>
          <em>${zh ? "高" : "High"}</em>
        </span>`;
    }

    ledgerMount.innerHTML = `
      <div class="ldg-win">
        <div class="ldg-head">
          <div class="ldg-title-wrap">
            <span class="ldg-dots"><i></i><i></i><i></i></span>
            <div class="ldg-title-text">
              <b>${zh ? "本地 Token 花费与统计校验" : "Local Token Spend & Dedup Audit"}</b>
              <span>${zh ? "本机直读日志 · 按公开 API 牌价折算" : "100% local logs · public API list-price equivalent"}</span>
            </div>
          </div>
          <div class="ldg-ctrls">
            <div class="ldg-spans">
              ${spanDefs.map(([k, l]) => `<button type="button" data-ldg-span="${k}" class="${k === ledgerState.span ? "on" : ""}">${bi(l)}</button>`).join("")}
            </div>
            <button type="button" class="ldg-cur" data-ldg-cur>${ledgerState.cur.toUpperCase()}</button>
          </div>
        </div>

        ${v.activeClient ? `
          <div class="ldg-fbanner">
            <span class="ldg-fbl">${zh ? "已筛选视图：" : "Filtered:"}</span>
            <button type="button" class="ldg-fchip" data-ldg-clear>
              <i style="background:${SPEND_CLIENTS[v.activeClient].hex}"></i>
              <span>${v.accObj?.label ?? SPEND_CLIENTS[v.activeClient].short}</span><em>×</em>
            </button>
            <span class="ldg-fbtot">${zh ? `全部账号${spanLbl}总账：${fmtMoney(v.unfilteredUsd, ledgerState.cur)}（${fmtCompactTok(v.unfilteredTokens)}）` : `All-account ${spanLbl} total: ${fmtMoney(v.unfilteredUsd, ledgerState.cur)} (${fmtCompactTok(v.unfilteredTokens)})`}</span>
            <button type="button" class="ldg-fball" data-ldg-clear>${zh ? "查看全部" : "Show all"}</button>
          </div>` : ""}

        <div class="ldg-kpis">
          <div class="ldg-kpi">
            <span>${zh ? `折算花费（${spanLbl}）` : `Equiv. Spend (${spanLbl})`}</span>
            <b style="color:#7da6d6">${fmtMoney(v.usd, ledgerState.cur)}</b>
            <em>${zh ? `提示词 ${fmtMoney(v.promptUsd, ledgerState.cur, true)} · 输出 ${fmtMoney(v.outputUsd, ledgerState.cur, true)}` : `Prompt ${fmtMoney(v.promptUsd, ledgerState.cur, true)} · Out ${fmtMoney(v.outputUsd, ledgerState.cur, true)}`}</em>
          </div>
          <div class="ldg-kpi">
            <span>${zh ? "有效 Token" : "Effective Tokens"}</span>
            <b>${fmtCompactTok(v.tokens)}</b>
            <em>${tokSub}</em>
          </div>
          <div class="ldg-kpi">
            <span>${zh ? "Prompt 缓存" : "Prompt Cache"}</span>
            <b style="color:#5eb39f">${v.tokens > 0 ? `${v.base.cacheHit}%` : "—"}</b>
            <em>${v.saved >= 0.01 ? (zh ? `已省 ${fmtMoney(v.saved, ledgerState.cur, true)}` : `Saved ${fmtMoney(v.saved, ledgerState.cur, true)}`) : (zh ? "暂无消耗" : "No usage")}</em>
          </div>
          <div class="ldg-kpi">
            <span>${zh ? "活跃节奏" : "Active Cadence"}</span>
            <b style="color:#df926b">${v.base.activeDays} ${zh ? "天" : "d"}</b>
            <em>${zh ? `当前连续 ${v.base.streak} 天` : `${v.base.streak}d current streak`}</em>
          </div>
        </div>

        <div class="ldg-card">
          <div class="ldg-ch">
            <b>${zh ? "近 16 周消耗密度（Braun 分位点阵）" : "16-Week Spend Density (Braun Quantile Matrix)"}</b>
            <div data-ldg-hright>${heatRightHTML}</div>
          </div>
          <div class="ldg-heat16">
            ${HEAT_16W.map((week, w) => `
              <div class="ldg-hcol">
                ${week.map((lv, d) => `<i class="l${v.tokens > 0 ? lv : 0}${w * 7 + d < 112 - selectedDays ? " outside" : ""}" data-ldg-cell="${w},${d}"></i>`).join("")}
              </div>`).join("")}
          </div>
          <div class="ldg-haxis">
            <span>${zh ? "16 周前" : "16w ago"}</span>
            <span>${zh ? "8 周前" : "8w ago"}</span>
            <span>${zh ? "今天" : "Today"}</span>
          </div>
        </div>

        <div class="ldg-card">
          <div class="ldg-ch">
            <div class="ldg-ch-l">
              <b>${zh ? "多账号分类统计" : "Multi-Account Ledger"}</b>
              <span>${zh ? "同号去重 · 跨号累计 · 切换不丢" : "Per-account dedup · Preserved on switch"}</span>
            </div>
            <span class="ldg-ch-r">${zh ? `${accounts.length} 个账号` : `${accounts.length} accounts`}</span>
          </div>
          <div class="ldg-accts">
            ${accounts.slice(0, 4).map((acc) => {
              const meta = SPEND_CLIENTS[acc.client];
              const sel = ledgerState.accountFilter === acc.key;
              const shareW = acc.tokens > 0 ? Math.max(4, Math.round((acc.tokens / maxAccTok) * 100)) : 0;
              const yiTxt = zh ? fmtYi(acc.tokens) : null;
              return `
                <button type="button" class="ldg-acct${sel ? " on" : ""}" style="--acc-c:${meta.hex}" data-ldg-acc="${acc.key}">
                  <div class="ldg-acct-top">
                    <i class="ldg-adot" style="background:${meta.hex}"></i>
                    <span class="ldg-aclient">${meta.short}</span>
                    <span class="ldg-albl">${acc.label}</span>
                    ${acc.active ? `<span class="ldg-aact">${zh ? "当前" : "Active"}</span>` : ""}
                  </div>
                  <div class="ldg-acct-mid">
                    <div class="ldg-atok-wrap">
                      <b>${fmtCompactTok(acc.tokens)}</b>
                      ${yiTxt ? `<span>${yiTxt}</span>` : ""}
                      <em>${acc.plan}</em>
                    </div>
                    <span class="ldg-acost">${fmtMoney(acc.usd, ledgerState.cur)}</span>
                  </div>
                  <div class="ldg-abar"><i style="width:${shareW}%;background:${meta.hex}"></i></div>
                </button>`;
            }).join("")}
          </div>
        </div>

        <div class="ldg-card ldg-audit">
          <div class="ldg-ch">
            <div class="ldg-ch-l">
              <span class="ldg-seal">${ICON_SHIELD}</span>
              <b>${zh ? "统计校验与去重审计（全量历史扫描）" : "Accuracy & Deduplication Audit (All-Time Scan)"}</b>
            </div>
            <span class="ldg-ch-r">${zh ? "耗时 35ms · 0 未定价" : "35 ms warm · 0 unpriced"}</span>
          </div>
          <div class="ldg-atbl">
            <div class="ldg-arow ldg-ah">
              <span>${zh ? "数据源" : "Source"}</span>
              <span>${zh ? "文件" : "Files"}</span>
              <span>${zh ? "有效轮次" : "Turns"}</span>
              <span>${zh ? "已去重" : "Dedup"}</span>
              <span>Token</span>
              <span>${zh ? "全期折算" : "All-Time"}</span>
              <span>${zh ? "说明" : "Note"}</span>
            </div>
            ${SPEND_AUDIT_ROWS.map((r) => {
              const meta = SPEND_CLIENTS[r.client];
              return `
                <div class="ldg-arow">
                  <span class="ldg-asrc"><i style="background:${meta.hex}"></i>${meta.short}</span>
                  <span>${r.files}</span>
                  <span>${r.events.toLocaleString("en-US")}</span>
                  <span class="ldg-adrop">-${r.dropped.toLocaleString("en-US")}</span>
                  <span>${fmtCompactTok(r.tokens)}</span>
                  <span class="ldg-ac">${fmtMoney(r.usd, ledgerState.cur)}</span>
                  <span class="ldg-anote">${bi(r.note)}</span>
                </div>`;
            }).join("")}
          </div>
        </div>
      </div>`;
  }
  if (ledgerMount) {
    ledgerMount.addEventListener("click", (e) => {
      const sb = e.target.closest("[data-ldg-span]");
      if (sb) { ledgerState.span = sb.dataset.ldgSpan; renderBentoLedger(); return; }
      if (e.target.closest("[data-ldg-cur]")) { setGlobalCurrency(ledgerState.cur === "usd" ? "cny" : "usd"); return; }
      const ab = e.target.closest("[data-ldg-acc]");
      if (ab) {
        const key = ab.dataset.ldgAcc;
        ledgerState.accountFilter = ledgerState.accountFilter === key ? null : key;
        renderBentoLedger();
        return;
      }
      if (e.target.closest("[data-ldg-clear]")) {
        ledgerState.clientFilter = null;
        ledgerState.accountFilter = null;
        renderBentoLedger();
      }
    });
    ledgerMount.addEventListener("pointermove", (e) => {
      const cell = e.target.closest("[data-ldg-cell]");
      if (!cell) return;
      const [w, d] = cell.dataset.ldgCell.split(",").map(Number);
      if (ledgerState.hoveredCell && ledgerState.hoveredCell[0] === w && ledgerState.hoveredCell[1] === d) return;
      ledgerState.hoveredCell = [w, d];
      const hr = $("[data-ldg-hright]", ledgerMount);
      if (hr) {
        const v = computeSpendView(ledgerState.span, ledgerState.clientFilter, ledgerState.accountFilter);
        const m = heatDayMeta(w, d);
        hr.innerHTML = `<span class="ldg-hread">${m.ymd} · ${fmtMoney(m.cost * v.ratio, ledgerState.cur)} · ${fmtCompactTok(Math.round(m.tok * v.ratio))}</span>`;
      }
    });
    ledgerMount.addEventListener("pointerleave", () => {
      if (ledgerState.hoveredCell) {
        ledgerState.hoveredCell = null;
        renderBentoLedger();
      }
    });
  }
  langListeners.push(renderBentoLedger);

  // Card 2C: 44 Official Status Feeds & Scriptable --json CLI
  const opsMount = $("#bentoOpsMount");
  function renderBentoOps() {
    if (!opsMount) return;
    const zh = lang === "zh";
    const feeds = [
      ["Anthropic", false], ["OpenAI", false], ["Google AI", false],
      ["xAI / Grok", false], ["DeepSeek", false], ["Cursor", false],
      ["Windsurf", false], [zh ? "+37 官方源" : "+37 feeds", false],
    ];
    opsMount.innerHTML = `
      <div class="ops-feeds">
        ${feeds.map(([n, w]) => `<span class="ops-feed"><i class="${w ? "warn" : ""}"></i>${n}</span>`).join("")}
      </div>
      <div class="ops-alert">
        <div class="ops-alert-row">
          <img src="${ICON("claude")}" alt="" />
          <div>
            <b>${zh ? "耗尽速率预测 · Claude Opus 5.5" : "Burn-Rate Forecast · Claude Opus 5.5"}</b>
            <span>${zh ? "当前速率约 28%/h · 预计 1h 45m 触顶（2h 18m 后重置）" : "~28%/h burn · projected limit in 1h 45m (resets in 2h 18m)"}</span>
          </div>
        </div>
        <div class="ops-alert-row ok">
          <img src="${ICON("codex")}" alt="" />
          <div>
            <b>${zh ? "额度已满血恢复 · Codex (Pro Lite · 5x)" : "Quota Restored · Codex (Pro Lite · 5x)"}</b>
            <span>${zh ? "5 小时主窗口已重置至 100% · 本地静默提醒" : "5h primary window reset to 100% · opt-in local alert"}</span>
          </div>
        </div>
      </div>
      <div class="ops-cli">
        <div class="ops-cli-top"><span>$ Nous --json</span><span>0.4 ms · offline</span></div>
        <code>{ <span class="k">"claude"</span>: { <span class="k">"pct"</span>: <span class="n">83</span>, <span class="k">"tier"</span>: <span class="s">"Max 20x"</span>,
    <span class="k">"eta"</span>: <span class="s">"1h 45m"</span>, <span class="k">"status"</span>: <span class="s">"ok"</span> },
  <span class="k">"codex"</span>:  { <span class="k">"pct"</span>: <span class="n">82</span>, <span class="k">"reset"</span>: <span class="s">"3h 12m"</span> } }</code>
      </div>`;
  }
  langListeners.push(renderBentoOps);

  // Card 4: Settings & Studio interactive window focus
  const bentoWinArt = $("#bentoWinArt");
  const shotSettings = $(".shot-settings", bentoWinArt);
  const shotStudio = $(".shot-studio", bentoWinArt);
  shotSettings.addEventListener("pointerenter", () => { bentoWinArt.classList.add("focus-settings"); bentoWinArt.classList.remove("focus-studio"); });
  shotStudio.addEventListener("pointerenter", () => { bentoWinArt.classList.add("focus-studio"); bentoWinArt.classList.remove("focus-settings"); });
  bentoWinArt.addEventListener("pointerleave", () => { bentoWinArt.classList.remove("focus-settings", "focus-studio"); });
  shotSettings.addEventListener("click", () => { bentoWinArt.classList.toggle("focus-settings"); bentoWinArt.classList.remove("focus-studio"); });
  shotStudio.addEventListener("click", () => { bentoWinArt.classList.toggle("focus-studio"); bentoWinArt.classList.remove("focus-settings"); });

  /* ================================================================== LIQUID (1024px Lab + 512px Dock/Dodge) */
  let dockRenderer = null, labRenderer = null;
  const lab = {
    id: "grokbot", level: 69, target: 69, style: "split", motion: null, tween: null, visible: false,
    px: null, pdx: 0, lastAuto: 0, canvas: $("#labCanvas"),
  };
  const dodge = { canvas: $("#dodgeCanvas"), art: $("#dodgeArt"), visible: false, motion: null, t: 0, manualLevel: null };
  const dodgeCtx = dodge.canvas.getContext("2d");

  async function initLiquid() {
    try {
      await Promise.race([
        Promise.all([document.fonts.load('700 64px "Cabinet Grotesk"'), document.fonts.load('500 16px "Cabinet Grotesk"')]),
        new Promise((r) => setTimeout(r, 1500)),
      ]);
      const off = document.createElement("canvas");
      dockRenderer = new AGLiquid.LiquidRenderer(off, 512);
      const labSide = window.innerWidth <= 720 ? 512 : 1024;
      labRenderer = new AGLiquid.LiquidRenderer(lab.canvas, labSide);

      const ids = Object.keys(DEMO);
      const imgs = await Promise.all(ids.map((id) => loadImg(ICON(id))));
      ids.forEach((id, i) => { dockRenderer.addIcon(id, imgs[i]); labRenderer.addIcon(id, imgs[i]); });
      Object.entries(dockTiles).forEach(([id, d], i) => { d.motion = new AGLiquid.TileMotion(i * 1.3 + 0.4); });
      lab.motion = new AGLiquid.TileMotion(0.4);
      lab.motion.target = 1;
      dodge.motion = new AGLiquid.TileMotion(2.2);
      dodge.motion.target = 1;
      if (activeDock && dockTiles[activeDock]) dockTiles[activeDock].motion.target = 1;
      if (reduceMotion) {
        lab.motion.hover = 1; dodge.motion.hover = 1;
        drawLab(); drawDodge();
      }
      ensureLoop();
    } catch (err) {
      console.warn("[Nous] WebGL unavailable, falling back to static icons.", err);
      const fb = $("#labFallback");
      fb.src = ICON(lab.id); fb.hidden = false; lab.canvas.hidden = true;
    }
  }

  function drawDockTile(id, d) {
    const m = d.motion;
    const demo = DEMO[id];
    dockRenderer.render({ id, level: demo.level, label: demo.label, waveT: m.waveT, bubbleT: m.bubbleT, wake: m.hover, tilt: m.tiltScaled, ripple: m.ripple, tint: TINT[id], style: "split", scale: 1.55, working: demo.working, phase: (id.length * 0.37) % 6 });
    d.ctx.clearRect(0, 0, 256, 256);
    d.ctx.drawImage(dockRenderer.canvas, 0, 0, 256, 256);
  }
  function drawLab() {
    const m = lab.motion;
    const label = lab.id === "workbuddy" ? `${Math.round(6068 * lab.level / 100 / 100) / 10}k` : undefined;
    labRenderer.render({ id: lab.id, level: lab.level, label, waveT: m.waveT, bubbleT: m.bubbleT, wake: m.hover, tilt: m.tiltScaled, ripple: m.ripple, tint: TINT[lab.id], style: lab.style, scale: 1.55, working: DEMO[lab.id].working, phase: 0.7 });
  }
  function drawDodge() {
    const m = dodge.motion;
    const level = dodge.manualLevel !== null ? dodge.manualLevel : (reduceMotion ? 22 : 52 + 34 * Math.sin(dodge.t * 0.85));
    dockRenderer.render({ id: "antigravity", level, waveT: m.waveT, bubbleT: m.bubbleT, wake: m.hover, tilt: m.tiltScaled, ripple: m.ripple, tint: TINT.antigravity, style: "pill", scale: 1.5 });
    dodgeCtx.clearRect(0, 0, 512, 512);
    dodgeCtx.drawImage(dockRenderer.canvas, 0, 0, 512, 512);
    $("#dodgeVal").textContent = `${Math.round(level)}%`;
    $("#dodgeBar").style.width = `${level}%`;
  }

  // Interactive scrubbing on Card 3 (Low-water auto dodge)
  let dodgeTouchReset = 0;
  function scrubDodge(e) {
    clearTimeout(dodgeTouchReset);
    const r = dodge.art.getBoundingClientRect();
    const pct = clamp(Math.round(((e.clientX - r.left) / Math.max(1, r.width)) * 96 + 4), 4, 100);
    if (dodge.manualLevel !== null && Math.abs(pct - dodge.manualLevel) > 1 && dodge.motion) {
      dodge.motion.kick(clamp((pct - dodge.manualLevel) * 0.04, -0.5, 0.5));
    } else if (dodge.manualLevel === null && dodge.motion) {
      dodge.motion.kick(0.35);
    }
    dodge.manualLevel = pct;
    if (reduceMotion && dockRenderer) drawDodge();
    ensureLoop();
  }
  dodge.art.addEventListener("pointerdown", (e) => { if (e.pointerType === "touch") scrubDodge(e); });
  dodge.art.addEventListener("pointermove", scrubDodge);
  dodge.art.addEventListener("pointerleave", (e) => {
    if (e.pointerType === "touch") {
      clearTimeout(dodgeTouchReset);
      dodgeTouchReset = setTimeout(() => { dodge.manualLevel = null; ensureLoop(); }, 2600);
    } else {
      dodge.manualLevel = null;
    }
  });

  let rafId = 0, lastT = 0;
  function ensureLoop() {
    if (reduceMotion || rafId || !dockRenderer) return;
    lastT = performance.now();
    rafId = requestAnimationFrame(frame);
  }
  function frame(now) {
    rafId = 0;
    if (reduceMotion) return;
    const dt = Math.min(0.05, (now - lastT) / 1000);
    lastT = now;
    let busy = false;

    if (stageVisible) {
      for (const [id, d] of Object.entries(dockTiles)) {
        const m = d.motion;
        if (!m) continue;
        if (m.target === 0 && m.hover === 0) { d.item.classList.remove("awake"); continue; }
        m.step(dt);
        d.item.classList.add("awake");
        drawDockTile(id, d);
        busy = true;
      }
    }

    if (lab.visible && lab.motion) {
      if (lab.tween) {
        const p = clamp((now - lab.tween.t0) / lab.tween.dur, 0, 1);
        const e = p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2;
        lab.target = lab.tween.from + (lab.tween.to - lab.tween.from) * e;
        lab.level = lab.target;
        syncLevelUI();
        if (p >= 1) { lab.tween = null; syncDrainBtn(); }
        lab.motion.ripple = Math.max(lab.motion.ripple, 0.1);
      } else {
        lab.level += (lab.target - lab.level) * Math.min(1, dt * 7);
      }
      if (lab.pdx) { lab.motion.kick(clamp(lab.pdx * 7, -1.1, 1.1)); lab.pdx = 0; }
      if (now - lab.lastAuto > 3600 && now - lastTouch > 2500) { lab.lastAuto = now; lab.motion.kick((Math.random() > 0.5 ? 1 : -1) * 0.45); }
      lab.motion.step(dt);
      drawLab();
      busy = true;
    }

    if (dodge.visible && dodge.motion) {
      if (dodge.manualLevel === null) dodge.t += dt;
      dodge.motion.step(dt);
      drawDodge();
      busy = true;
    }

    if (busy) rafId = requestAnimationFrame(frame);
  }

  /* ---------------- Lab controls */
  const labApps = $("#labApps");
  labApps.innerHTML = LAB_APPS.map((id) => `<button type="button" class="chip${id === lab.id ? " on" : ""}" data-app="${id}" role="radio" aria-checked="${id === lab.id}"><img src="${ICON(id)}" alt="" />${DEMO[id].name}</button>`).join("");
  const levelInput = $("#labLevel");
  const levelOut = $("#labLevelOut");

  function syncLabTint() {
    const c = TINT[lab.id];
    levelInput.style.setProperty("--tint", c);
    document.getElementById("lab").style.setProperty("--tint", c);
  }
  labApps.addEventListener("click", (e) => {
    const b = e.target.closest("[data-app]");
    if (!b) return;
    lab.id = b.dataset.app;
    $$(".chip", labApps).forEach((c) => { c.classList.toggle("on", c === b); c.setAttribute("aria-checked", String(c === b)); });
    lab.target = DEMO[lab.id].level; lab.tween = null;
    if (lab.motion) { lab.motion.hover = 0.35; lab.motion.kick(0.9); }
    syncLevelUI(true); syncLabTint(); syncDrainBtn();
    if (reduceMotion && labRenderer) { lab.level = lab.target; drawLab(); }
    const fb = $("#labFallback"); if (!fb.hidden) fb.src = ICON(lab.id);
    ensureLoop();
  });

  function syncLevelUI(fromTarget) {
    const v = Math.round(fromTarget ? lab.target : lab.level);
    levelInput.value = v;
    levelInput.style.setProperty("--p", `${((v - 4) / 96) * 100}%`);
    levelOut.textContent = `${v}%`;
  }
  levelInput.addEventListener("input", () => {
    userTouched();
    lab.tween = null;
    lab.target = Number(levelInput.value);
    if (lab.motion) lab.motion.ripple = Math.max(lab.motion.ripple, 0.18);
    syncLevelUI(true); syncDrainBtn();
    if (reduceMotion && labRenderer) { lab.level = lab.target; drawLab(); }
    ensureLoop();
  });

  const drainBtn = $("#labDrain");
  function syncDrainBtn() { $("span", drainBtn).textContent = t(lab.target > 40 ? "lab.drain" : "lab.refill"); }
  drainBtn.addEventListener("click", () => {
    userTouched();
    const to = lab.level > 40 ? 12 : 100;
    if (reduceMotion) {
      lab.tween = null;
      lab.target = lab.level = to;
      syncDrainBtn();
      syncLevelUI();
      if (labRenderer && lab.motion) drawLab();
      return;
    }
    lab.tween = { from: lab.level, to, t0: performance.now(), dur: 3600 * Math.abs(to - lab.level) / 88 + 400 };
    lab.target = to;
    syncDrainBtn();
    if (lab.motion) lab.motion.kick(0.6);
    ensureLoop();
  });
  langListeners.push(syncDrainBtn);

  const seg = $("#labStyle");
  seg.addEventListener("click", (e) => {
    const b = e.target.closest("[data-style]");
    if (!b) return;
    lab.style = b.dataset.style;
    $$("[data-style]", seg).forEach((x, i) => { x.classList.toggle("on", x === b); if (x === b) seg.dataset.active = String(i); });
    if (lab.motion) lab.motion.kick(0.5);
    if (reduceMotion && labRenderer) drawLab();
    ensureLoop();
  });

  const labTile = $("#labTile");
  labTile.addEventListener("pointermove", (e) => {
    userTouched();
    const w = labTile.clientWidth || 1;
    if (lab.px !== null) lab.pdx += (e.clientX - lab.px) / w;
    lab.px = e.clientX;
  });
  labTile.addEventListener("pointerleave", () => { lab.px = null; });
  watchVisible(labTile, (v) => { lab.visible = v; if (v) ensureLoop(); });
  watchVisible(dodge.canvas, (v) => { dodge.visible = v; if (v) ensureLoop(); });

  /* ================================================================== MARQUEE (deferred after hero icons · top 30 iconic services) */
  const mq = $("#marquee");
  setTimeout(() => {
    const mqHtml = APPS.slice(0, 30).map((a) => `<img src="${ICON(a[0])}" alt="${appName(a[1])}" title="${appName(a[1])}" loading="lazy" decoding="async" width="52" height="52" />`).join("");
    mq.innerHTML = mqHtml + mqHtml;
  }, 120);

  /* ================================================================== IDLE VIZ */
  (function idlePath() {
    let d = "M0 70";
    for (let x = 0; x <= 300; x += 3) {
      const burst = (c, w, a) => Math.exp(-Math.pow((x - c) / w, 2)) * a * Math.abs(Math.sin(x * 0.9));
      const y = 70 - burst(120, 14, 46) - burst(210, 10, 30) - burst(268, 8, 22);
      d += ` L${x} ${y.toFixed(1)}`;
    }
    $("#idlePath").setAttribute("d", d);
  })();

  /* ================================================================== STYLES GRID */
  motionPreference.addEventListener("change", (event) => {
    reduceMotion = event.matches;
    if (reduceMotion) {
      if (lab.tween) lab.target = lab.tween.to;
      lab.tween = null;
      lab.level = lab.target;
      syncLevelUI();
      syncDrainBtn();
      if (lab.motion && dodge.motion) {
        lab.motion.hover = dodge.motion.hover = 1;
        drawLab();
        drawDodge();
      }
    } else {
      ensureLoop();
    }
    $$("#styleGrid video").forEach(updateStylePlayback);
  });

  function updateStylePlayback(video) {
    if (!reduceMotion && video.dataset.visible === "true") video.play().catch(() => {});
    else video.pause();
  }

  function renderStyles() {
    const labels = t("styles.labels");
    const grid = $("#styleGrid");
    if (!grid.children.length) {
      grid.innerHTML = labels.map((_, i) => {
        const n = String(i).padStart(2, "0");
        // Settings order. Clip 11 demonstrates low-water avoidance, not another style.
        const asset = String(i < 5 ? i + 12 : i - 5).padStart(2, "0");
        return `<figure class="style-cell reveal"><video src="assets/styles/style_${asset}.mp4?v=${ASSET_V}" muted loop playsinline webkit-playsinline preload="metadata" aria-hidden="true"></video><span class="n">${n}</span><span data-style-label="${i}"></span></figure>`;
      }).join("");
      $$("video", grid).forEach((v) => {
        v.defaultMuted = true;
        v.muted = true;
        v.playsInline = true;
        v.addEventListener("loadedmetadata", () => {
          if (v.paused && v.currentTime === 0) {
            try { v.currentTime = 0.01; } catch (_) {}
          }
        }, { once: true });
        watchVisible(v, (vis) => {
          v.dataset.visible = String(vis);
          updateStylePlayback(v);
        });
      });
      observeReveals(grid);
    }
    $$("[data-style-label]", grid).forEach((s) => (s.textContent = labels[Number(s.dataset.styleLabel)]));
  }
  langListeners.push(renderStyles);

  /* ================================================================== MENU BAR ICONS GALLERY (61 Vector Icons + Live Preview) */
  let mbiTheme = "dark";
  const mbiPreviewBar = $("#mbiPreviewBar");
  const mbiStatusGlyph = $("#mbiStatusGlyph");
  const mbiCurName = $("#mbiCurName");
  const mbiGridEl = $("#mbiGrid");
  const mbiThemeSeg = $("#mbiThemeSeg");

  function syncMbiSection() {
    if (!mbiGridEl) return;
    if (!mbiGridEl.children.length) {
      mbiGridEl.innerHTML = MB_ICONS.map(([id]) => `
        <button type="button" class="mbi-tile" data-mbi-id="${id}" role="option">
          <span class="mbi-tile-ico">${renderMbGlyph(id)}</span>
          <span class="mbi-tile-lbl"></span>
        </button>`).join("");
    }
    const curEntry = MB_ICONS.find((x) => x[0] === mbSelectedIcon) || MB_ICONS[0];
    if (mbiCurName) mbiCurName.textContent = bi(curEntry[1]);
    if (mbiStatusGlyph) {
      mbiStatusGlyph.innerHTML = renderMbGlyph(mbSelectedIcon);
    }
    if (mbiPreviewBar) mbiPreviewBar.dataset.theme = mbiTheme;
    if (mbiThemeSeg) {
      $$("[data-mbi-theme]", mbiThemeSeg).forEach((b) => b.classList.toggle("on", b.dataset.mbiTheme === mbiTheme));
    }
    $$(".mbi-tile", mbiGridEl).forEach((tile) => {
      const id = tile.dataset.mbiId;
      const entry = MB_ICONS.find((x) => x[0] === id);
      $(".mbi-tile-lbl", tile).textContent = bi(entry[1]);
      tile.classList.toggle("on", id === mbSelectedIcon);
      tile.setAttribute("aria-selected", String(id === mbSelectedIcon));
    });
  }
  if (mbiGridEl) {
    mbiGridEl.addEventListener("click", (e) => {
      const tile = e.target.closest("[data-mbi-id]");
      if (tile) applyMenuBarIcon(tile.dataset.mbiId);
    });
  }
  if (mbiThemeSeg) {
    mbiThemeSeg.addEventListener("click", (e) => {
      const b = e.target.closest("[data-mbi-theme]");
      if (!b) return;
      mbiTheme = b.dataset.mbiTheme;
      syncMbiSection();
    });
  }
  langListeners.push(syncMbiSection);

  /* ================================================================== APPS GRID (All 90 Services + 4 Categories + Instant Search) */
  let appFilter = "all";
  let appQuery = "";
  const appSearchEl = $("#appSearch");
  function renderApps() {
    const grid = $("#appGrid");
    if (!grid.children.length) {
      grid.innerHTML = APPS.map((a) => `<li data-cat="${a[2]}" data-id="${a[0]}"><img src="${ICON(a[0])}" alt="" loading="lazy" decoding="async" width="58" height="58" /><span data-app-name="${a[0]}"></span><i style="background:${a[3]}"></i></li>`).join("");
    }
    $$("[data-app-name]", grid).forEach((s) => { const a = APPS.find((x) => x[0] === s.dataset.appName); s.textContent = appName(a[1]); });
    const counts = { all: APPS.length, c: 0, a: 0, g: 0 };
    APPS.forEach((a) => counts[a[2]]++);
    const fs = [["all", "apps.all"], ["c", "apps.coding"], ["a", "apps.ai"], ["g", "apps.gw"]];
    $("#appFilters").innerHTML = fs.map(([k, key]) => `<button type="button" class="filter${k === appFilter ? " on" : ""}" data-f="${k}">${t(key)}<sup>${counts[k]}</sup></button>`).join("");
    const q = appQuery.trim().toLowerCase();
    $$("li", grid).forEach((li) => {
      const a = APPS.find((x) => x[0] === li.dataset.id);
      const catMatch = appFilter === "all" || li.dataset.cat === appFilter;
      const text = a ? `${a[0]} ${Array.isArray(a[1]) ? a[1].join(" ") : a[1]}`.toLowerCase() : "";
      const qMatch = !q || text.includes(q);
      if (q) {
        li.hidden = !(catMatch && qMatch);
        li.classList.remove("dim");
      } else {
        li.hidden = false;
        li.classList.toggle("dim", !catMatch);
      }
    });
  }
  $("#appFilters").addEventListener("click", (e) => {
    const b = e.target.closest("[data-f]");
    if (!b) return;
    appFilter = b.dataset.f;
    renderApps();
  });
  if (appSearchEl) {
    appSearchEl.addEventListener("input", () => {
      appQuery = appSearchEl.value || "";
      renderApps();
    });
  }
  langListeners.push(renderApps);

  /* ================================================================== CHANGELOG (Keep-a-Changelog + SemVer) */
  const CHANGELOG_ENTRIES = [
    {
      ver: "v3.1.2", id: "v3-1-2", date: "2026-12-28", latest: true,
      title: ["Account switching and Token Spend", "切换账号与 Token 花费统计"],
      summary: [
        "Codex history stays with each account. Today’s usage rolls over at local midnight, and Pi refreshes faster as logs grow.",
        "切换 Codex 账号后，各账号的历史记录会保留。「今天」按本地午夜更新，Pi 日志追加后的刷新也更快。"
      ],
      groups: [
        ["fixed", [
          ["Switching filters clears the previous account’s total. Startup reports must match the current account and date.", "筛选账号时清除上一账号的合计。启动时只恢复当天且与当前账号匹配的花费快照。"],
          ["Renamed copies of a Codex session count once. Empty logs no longer block recovery, and recovered tokens add up exactly across days and models.", "同一 Codex 会话改名归档后只统计一次。空日志不再阻止历史回补，按天和模型分摊的 Token 之和与总数一致。"],
          ["Antigravity estimates now cover Gemini 4 Helium and Carbon Ultra A. In the absence of a separate price, Nous uses Helium and Carbon rates respectively.", "补齐 Antigravity 中 Gemini 4 Helium 和 Carbon Ultra A 的花费估算。没有单独报价时，分别按 Helium 和 Carbon 单价估算。"],
          ["Concurrent saves preserve newer records. Late browser callbacks no longer overwrite a new sign-in.", "修复并发保存时旧账本覆盖新记录的问题。取消或重新登录后，旧的浏览器回调不会再覆盖当前状态。"]
        ]],
        ["changed", [
          ["Refreshes share one scan. Codex reuses each account’s cutoff, and Pi verifies existing log contents before parsing just the new records.", "同时刷新时共用一次扫描。Codex 按账号预先计算对账截止日，Pi 核对已有日志后只解析新增记录。"]
        ]]
      ],
    },
    {
      ver: "v3.1.1", id: "v3-1-1", date: "2026-12-23", latest: false,
      title: ["10 languages & Country Language Menu", "10 国语言与微缩景深切换器"],
      summary: [
        "Both the macOS app and website now support 10 languages with an animated Country Language Menu, 2-second country dioramas, and letter-by-letter turning typography.",
        "客户端与官网同步支持 10 种语言，新增同款微缩景深语言切换卡片、原位展开滚轴与逐字翻转动画。"
      ],
      groups: [
        ["added", [
          ["Full 10-language localization (Simplified Chinese, English, Japanese, German, Spanish, French, Portuguese, Turkish, Arabic with RTL prose, and Hindi) across Settings, Menu Bar popover, status bar menu, macOS main menu, and the official website.", "客户端与官网同步适配简体中文、English、日本語、Deutsch、Español、Français、Português、Türkçe、العربية、हिन्दी 共 10 种语言。"],
          ["Animated Country Language Menu in the Settings footer pill, General → Language, and the website top bar: in-place expanding 7-row reel, 360° meridian globe, 10 layered country dioramas rising for 2 seconds, and turning letters across the menu and navigation bar.", "新增同款语言切换卡片（设置底栏、「通用 → 语言」与官网顶栏右上角），内置原位展开滚轴胶囊、360° 经线地球仪、10 国 2 秒微缩景深画卷与逐字翻转动画。"]
        ]]
      ],
    },
    {
      ver: "v3.0.2", id: "v3-0-2", date: "2026-12-22", latest: false,
      title: ["Nous in the Dock and Finder", "Dock 与访达统一显示 Nous"],
      summary: [
        "The app now uses its new name after an upgrade from AgentGauge. Your accounts, usage history, balances and icon choice stay in place.",
        "修复部分老用户升级后仍看到 AgentGauge 的问题。账号、用量记录、余额和图标选择均会保留。"
      ],
      groups: [
        ["fixed", [
          ["When idle, the old app in Applications renames itself to Nous and reopens. It leaves custom locations and existing apps named Nous untouched.", "位于「应用程序」的旧版会在空闲时自动改名并重新打开。自定义安装位置保持不变，已有同名应用时不会覆盖。"],
          ["Copy Command uses the current app location, including paths with spaces or quotes. Copy it again if your script still uses the old path.", "「监控预警」里的「复制命令」会使用实际安装位置，支持空格和引号。外部脚本如果写死了旧路径，请在改名后重新复制。"]
        ]]
      ],
    },
    {
      ver: "v3.0.1", id: "v3-0-1", date: "2026-12-22", latest: false,
      title: ["Dock icons and email privacy", "Dock 图标与邮箱隐私"],
      summary: [
        "Your Dock icon returns after an update. Plan badges have more room, and email addresses stay visible until Nous detects a screenshot.",
        "更新后 Dock 会恢复你选的图标，悬浮看板完整显示套餐名和倍数。平时能直接看到邮箱，检测到系统截图时才临时打码。"
      ],
      groups: [
        ["fixed", [
          ["The Dock restores your choice when Settings, Token Spend or a sign-in window opens. Selecting the same design refreshes it.", "打开设置、Token 花费或登录窗口时，Dock 会恢复你选的图标。再点一次同一款也能刷新，无需来回切换。"]
        ]],
        ["added", [
          ["Email addresses stay visible during normal use. When Nous detects a system screenshot, it temporarily shows changing codes in the menu bar, Dock cards, Settings and Token Spend. Addresses return when you finish or cancel. Instant screenshots and some third-party tools may capture the screen before masking takes effect. Check the image before sharing.", "平时直接显示邮箱。检测到系统截图时，菜单栏、Dock 看板、设置和花费明细会临时显示动态编号，截图结束或取消后恢复。即时截屏和部分第三方工具可能来不及触发打码，分享前请检查截图。"],
          ["Find three new Christmas designs together with the original under General → Dock Icon.", "「通用 → Dock 图标」新增星铃、暖绒和冰晶，与圣诞款排在同一行。"]
        ]]
      ],
    },
    {
      ver: "v3.0.0", id: "v3-0-0", date: "2026-12-21", latest: false,
      title: ["Meet Nous", "你好，Nous"],
      summary: [
        "AgentGauge is now Nous. Look for the lyre on your Mac. Upgrade in place to keep your accounts, monitored apps, usage, balances and preferences.",
        "AgentGauge 现在叫 Nous。你会在 Mac 上看到一枚新的竖琴标志。升级后，原来的账号、监控应用、用量、余额和偏好都会保留。"
      ],
      groups: [
        ["added", [
          ["Click the Dock icon name in General to choose from 23 designs. This release defaults to the Christmas edition. Your own selection stays in place across updates.", "在「通用」点开 Dock 图标名称，可以从 23 款图标中挑选。本版默认使用圣诞款，自己选过的图标会一直保留。"],
          ["With automatic checks enabled, Overview can remind you about an available release after three days, at most once a week per version.", "开启自动检查后，发现新版满三天仍未安装时，设置概览会显示一张可关闭的提醒卡。同一版本每周最多提醒一次。"]
        ]],
        ["improved", [
          ["Settings defaults to five tabs across the top. Choose the sidebar in General or keep your existing layout.", "设置默认使用顶部导航，依次为概览、外观、Token 花费、监控预警和通用。在「通用 → 设置导航」可以换回侧边栏，已有选择会保留。"],
          ["Click the menu bar icon to open or close the panel. Quota, spend and date ranges transition in place.", "点菜单栏图标，面板从下方展开，再点一次收起。切换额度、花费和统计时段时，数字随内容过渡。"]
        ]],
        ["fixed", [
          ["Plan badges line up in Overview. Long email addresses in the menu bar leave room for tiers and multipliers.", "概览里的套餐名牌纵向对齐。菜单栏给应用名留出独立一行，长邮箱也不会挤掉套餐和倍率。"]
        ]]
      ],
    },
    {
      ver: "v2.2.1", id: "v2-2-1", date: "2026-12-12", latest: false,
      title: [
        "Multi-account switch preservation, official Codex reconciliation, 100% cost coverage & O(1) instant engine",
        "多账号切换无损保留、Codex 官方主页对齐、全模型 100% 计费覆盖与 O(1) 极速引擎",
      ],
      summary: [
        "Recognizes switched accounts in <0.05 ms (including unused accounts) while retaining every past account's spend & paid tier, reconciles Codex accounts against official daily usage buckets, achieves 100% model & historical cost coverage across all 16 clients with per-account spend readouts, and delivers 0.001 ms O(1) span switching + 35 ms pure POSIX readdir warm scans.",
        "毫秒级识别多账号切换（含尚未消耗的新账号）并永久保留累加旧账号花费与付费套餐等级，打通 Codex 官方个人主页每日/累计用量对齐，补齐 16 类客户端全模型与历史消耗折算并在按账号列表并列展示金额，同时实现启动零转圈秒开、0.001 ms 时间段切换与 35 ms 纯 POSIX 极速热扫。",
      ],
      groups: [
        ["added", [
          [
            "<b>Instant Multi-Account Switch Preservation &amp; Official Codex Reconciliation</b>: Detects account switches in <code>&lt; 0.05 ms</code> across ChatGPT / Codex, Antigravity, Claude Code, Gemini CLI, Grok, and WorkBuddy (showing newly switched 0-usage accounts immediately while preserving all previous accounts' cumulative totals &amp; paid tiers), and reconciles Codex history against official daily buckets with zero double-counting.",
            "<b>多账号切换实时识别与 Codex 官方主页用量对齐</b>：跨 ChatGPT / Codex、Antigravity、Claude Code、Gemini CLI、Grok 与 WorkBuddy 即刻识别新切入账号并永久保留旧号累计花费与套餐等级；单调对齐 Codex 官方个人主页每日/累计 Token，找回已轮转与跨端历史消耗且零重算。",
          ],
          [
            "<b>100% Model &amp; Historical Spend Pricing Coverage</b>: Prices historical Codex sessions using per-day <code>state_5.sqlite</code> model weights &amp; empirical cache splits, recovers Hermes <code>cache_read_tokens</code>, prices Grok turn totals &amp; Kimi <code>config.toml</code> default models, adds all Antigravity internal aliases &amp; 2026 model rates, and shows both tokens and spend side-by-side in <code>By Account</code>.",
            "<b>全量 16 类客户端模型与历史消耗 100% 计费覆盖</b>：按本机每日真实模型分布与缓存比例折算 Codex 历史回补消耗，完整找回 Hermes 缓存读并补齐 Grok、Kimi <code>config.toml</code>、Antigravity 内部模型别名及 MiMo / 混元等全部牌价，菜单栏「按账号」同步并列显示用量与金额。",
          ],
        ]],
        ["fixed", [
          [
            "<b><code>0.001 ms</code> O(1) Span Switching, <code>35 ms</code> POSIX <code>readdir</code> Scan &amp; Zero-Alloc Mouse Monitor</b>: Pre-hydrates startup snapshots off-main-thread (zero loading spinner), pre-builds all 5 spans in the background, replaces <code>FileManager.enumerator</code> with a symlink-safe POSIX <code>opendir/readdir</code> walker, eliminates backup-DB cache write amplification &amp; mouse-move heap allocations, and enforces <code>0600</code> permissions across all ledgers.",
            "<b><code>0.001 ms</code> 瞬时切换、<code>35 ms</code> 纯 POSIX 热扫与零分配监听</b>：启动后台预热快照实现「花费」零转圈秒开，子线程预构建五档时间跨度；改用纯 POSIX <code>opendir/readdir</code> 目录扫描器并消除备份库重复写盘与全局鼠标移动堆分配，本地账本统一收紧为 <code>0600</code> 权限。",
          ],
        ]],
      ],
    },
    {
      ver: "v2.2.0", id: "v2-2-0", date: "2026-12-11", latest: false,
      title: [
        "60 curated vector menu bar icons, side-expanding AppKit switcher, zero-lag rendering & unmistakable updates",
        "60 款精选矢量菜单栏图标、纯 AppKit 侧边快选、零延迟切换与全位置醒目更新提示",
      ],
      summary: [
        "Adds 60 curated lightweight SVG menu bar icons + custom icon import + Small/Standard/Large scaling, a pure AppKit right-click visual switcher with side-expanding 8×8 submenu & trailing Settings popover, native top-left macOS App menu + vivid update badges/banners, and zero-lag post-mutation icon switching with @2x dirty-rect CGImage blitting.",
        "上线 60 款精选轻量矢量菜单栏图标 + 自定义导入与小/标准/大三档比例，纯 AppKit 右键 6×2 快选与侧边 8×8 零滚动子菜单、设置页侧边锚定弹窗、左上角原生 macOS 应用菜单与全入口醒目更新提醒，并彻底根治点击不换与悬停卡顿。",
      ],
      groups: [
        ["added", [
          [
            "<b>60 Curated Lightweight Vector Menu Bar Icons + Custom Import &amp; Scaling</b>: Ships 60 crisp monochrome SVG template icons (including the custom steaming coffee carafe) alongside the Default Liquid Vessel, arbitrary custom image import, and live <code>Small 16pt / Standard 18pt / Large 20pt</code> proportions.",
            "<b>60 款精选轻量矢量图标 + 自定义导入与三档比例</b>：内置 60 款单色矢量 SVG 模板图标（含专属冒热气咖啡壶）与默认液态量规，支持任意导入本地图片并实时切换「小 / 标准 / 大」三档比例。",
          ],
          [
            "<b>Pure AppKit Right-Click Switcher &amp; Unified Side-Expansion Grammar</b>: Right-click the status bar icon for a 6×2 quick-pick grid, live scale toggle, and side-expanding <code>All 60 Icons ▸</code> 8×8 submenu (single-click live preview, double-click to close); Settings opens a unified trailing popover instead of a center sheet.",
            "<b>纯 AppKit 右键视觉面板与统一侧边展开交互</b>：右键顶部图标即现 6×2 常用快选、比例调节与侧边展开 <code>全部 60 款图标 ▸</code> 8×8 零滚动矩阵（单击实时预览、双击关闭）；设置页同步统一为侧边弹窗。",
          ],
          [
            "<b>Unmistakable Update Discovery &amp; Native macOS App Menu</b>: Adds the native top-left <code>AgentGauge</code> menu (<code>About</code>, dynamic <code>Check for Updates…</code>, <code>Settings…</code>, <code>Menu Bar Icons…</code>, <code>Local Token Spend…</code>), clickable version pill, prominent update banners in Settings &amp; Popover, and a coral-red update dot on the status bar icon.",
            "<b>全入口醒目更新提示与原生左上角应用菜单</b>：补齐左上角 <code>AgentGauge</code> 原生菜单（关于、检查更新、设置、图标、花费），版本号旁新增交互胶囊、设置与菜单栏新增高亮更新横幅、顶部图标新增珊瑚红未读提示点。",
          ],
        ]],
        ["fixed", [
          [
            "<b>Instant Zero-Lag Switching &amp; 3× Faster <code>@2x</code> Dirty-Rect Rendering</b>: Replaces <code>@Published</code> <code>willSet</code> observers with synchronous post-mutation <code>didChange</code> + <code>CATransaction.flush()</code> repaints, background <code>@2x</code> pre-rasterized <code>CGImage</code> blits, and 2-tile dirty-rect hover invalidation (<code>&lt; 0.1ms</code> hover, 3.1× faster full redraw).",
            "<b>彻底消除点击不换 / 慢半拍与悬停卡顿</b>：改为赋值后同步 <code>didChange</code> + <code>CATransaction.flush()</code> 零延迟刷新顶部图标，配合后台 <code>@2x</code> 预着色 <code>CGImage</code> 直绘与 2 格脏矩形局部重绘（悬停 <code>&lt; 0.1ms</code>，全量提速 3.1 倍）。",
          ],
        ]],
      ],
    },
    {
      ver: "v2.1.0", id: "v2-1-0", date: "2026-12-11", latest: false,
      title: [
        "Multi-account persistent spend ledger, 90/90 model icons, Cmd+V paste fix & 20-50x faster scanning",
        "多账号持久化计费账本、90/90 全量模型图标、⌘V 粘贴修复与全链路 20–50 倍提速",
      ],
      summary: [
        "Major accuracy, icon, paste & performance upgrade: recovers rotated Codex SQLite history (zero double-counting), adds WorkBuddy & Grok readers (16 client families), tracks and classifies multiple accounts permanently across account switches, completes all 90/90 brand icons, fixes macOS Cmd+V paste everywhere, and accelerates DeepSeek recognition & UI rendering.",
        "计费准确性、图标完整度、粘贴与性能全面升级：按 thread_id 零重算回补 Codex 历史数据库，新增 WorkBuddy 与 Grok 解析（16 类客户端），上线永不遗忘的多账号分类账本，补齐全部 90/90 高清品牌图标，彻底修复 ⌘V 粘贴与 DeepSeek 秒级直连识别。",
      ],
      groups: [
        ["added", [
          [
            "<b>Multi-Account Persistent Spend Ledger &amp; YTD Span</b>: Remembers every observed account across Codex, Antigravity, Claude Code, Gemini CLI, Grok, and WorkBuddy with zero history loss on log rotation or account switch, strict per-session deduplication, clickable per-account filtering, and a new <code>This Year (今年)</code> span.",
            "<b>多账号持久化账本与「今年」统计</b>：跨 Codex、Antigravity、Claude Code、Gemini CLI、Grok 与 WorkBuddy 自动记录并分类多账号消耗，日志轮转或切换账号历史不丢、同号严格去重，支持菜单栏与详表一键按账号筛选。",
          ],
          [
            "<b>Codex DB Historical Recovery + WorkBuddy &amp; Grok Readers + All 90/90 Icons</b>: Recovers pruned Codex threads from <code>state_5.sqlite</code> &amp; backups, adds WorkBuddy &amp; Grok CLI/Build readers (16 client families), and ships all 60 previously missing 256×256 macOS squircle brand icons.",
            "<b>Codex 历史库回补 + WorkBuddy / Grok 解析 + 90/90 全量图标</b>：无重复回补 Codex <code>state_5.sqlite</code> 与备份库历史会话，新增 WorkBuddy 与 Grok 用量解析（共 16 类客户端），补齐缺失的 60 枚高清品牌图标。",
          ],
        ]],
        ["improved", [
          [
            "<b>20–50× Faster Parallel Scanning, 2026 Pricing &amp; Smooth 120Hz UI</b>: Parallelizes Antigravity/Claude/WorkBuddy/Grok scanning, updates 2026 flagship model pricing, speeds up DeepSeek direct API recognition, and optimizes 90-model catalog &amp; 60Hz Dock overlay loops.",
            "<b>全链路并行提速、2026 模型牌价与界面丝滑重构</b>：Antigravity / Claude / WorkBuddy / Grok 多核并行扫描提速 20–50 倍，补齐 2026 主力模型牌价，优化 DeepSeek 直连识别与 90 模型弹窗/Dock 60Hz 热路径。",
          ],
        ]],
        ["fixed", [
          [
            "<b>macOS <code>⌘V</code> Paste Everywhere &amp; One-Click Key Paste</b>: Installs native App/Edit/Window menus, activates focus on popover open, sanitizes pasted keys (<code>Bearer </code>/quotes/whitespace), and adds inline one-click Paste &amp; Show/Hide buttons.",
            "<b>彻底修复全局 <code>⌘V</code> 粘贴并新增一键粘贴</b>：注入原生编辑菜单并自动激活焦点，粘贴自动清洗多余引号与 <code>Bearer </code> 前缀，设置与菜单栏浮窗均提供一键粘贴与明文核对。",
          ],
          [
            "<b>Antigravity WAL SQLite Recovery, Grok Build v3.33+ Auth, Native Gemini Usage &amp; Codex CLI Recovery</b>: Recovers all closed WAL-mode Antigravity SQLite DBs via read-only <code>immutable=1</code> URI, decrypts <code>cursor-safe-storage:v1:</code> tokens, reads native <code>Gemini.app</code> Usage limits, and recovers if a stale <code>codex</code> symlink vanishes before launch.",
            "<b>修复 Antigravity WAL 数据库漏读、Grok Build 加密凭据、Gemini 原生用量与 Codex 软链自愈</b>：补齐只读 <code>immutable=1</code> 打开全部关闭态 Antigravity WAL 数据库，支持 Grok Build <code>cursor-safe-storage:v1:</code> 解密、Gemini.app 用量面板直读与 Codex 失效软链自动恢复。",
          ],
        ]],
      ],
    },
    {
      ver: "v2.0.0", id: "v2-0-0", date: "2026-12-04", latest: false,
      title: [
        "Local Token Spend engine (14 clients), 90 AI services & gateways, 44 status feeds, burn-rate & --json CLI",
        "本地 Token 花费统计引擎（14 类客户端）、90 款 AI 服务与网关、44 官方状态源、耗尽预测与 --json CLI",
      ],
      summary: [
        "Major v2.0 milestone: introduces a 100% local Token Spend engine with Menu Bar 花费 tab, 今日/7天/30天/All spans, standalone frosted Detail & Audit window, and incremental binary cache; expands quota monitoring to 90 AI services & self-hosted gateways with 44 status feeds, burn-rate forecasting, opt-in alerts, and --json CLI; and streamlines Settings with permanently animated waves.",
        "v2.0 里程碑大版本：上线 100% 本地 Token 花费统计引擎（菜单栏「额度 | 花费」切换、今日/7天/30天/All、独立毛玻璃明细与审计窗及增量二进制缓存秒开）；全面扩展至 90 款 AI 服务与自建网关、44 个官方状态源、耗尽速率预测、按需通知与 --json CLI；同步精简设置面板并默认固定灵动水波。",
      ],
      groups: [
        ["added", [
          [
            "<b>Local Token Spend Engine &amp; Frosted Detail/Audit Window (14 Client Families)</b>: Scans local logs for <code>Claude Code</code>, <code>Codex</code>, <code>Antigravity</code>, <code>Antigravity CLI</code>, <code>Gemini CLI</code>, <code>OpenCode</code>, <code>Kimi Code</code>, <code>Hermes</code>, <code>Pi Agent</code>, <code>Cline / Roo</code>, <code>Qwen Code</code>, <code>Factory Droid</code>, <code>Amp</code>, and <code>OpenClaw</code> with tiered &amp; cache pricing, USD/CNY display, Menu Bar <code>Quota | Spend</code> switcher (<code>Today · 7d · 30d · All</code>), 90-day heatmap, and per-source accuracy audit.",
            "<b>本地 Token 花费统计引擎与透明审计详情窗（14 类客户端）</b>：零云端本地扫描 <code>Claude Code</code>、<code>Codex</code>、<code>Antigravity</code>、<code>Antigravity CLI</code>、<code>Gemini CLI</code>、<code>OpenCode</code>、<code>Kimi Code</code>、<code>Hermes</code>、<code>Pi Agent</code>、<code>Cline / Roo</code>、<code>Qwen Code</code>、<code>Factory Droid</code>、<code>Amp</code> 与 <code>OpenClaw</code>，内置阶梯/缓存计费、USD/CNY 切换、菜单栏 <code>额度 | 花费</code>（<code>今日 · 7天 · 30天 · All</code>）、90 天热力图与逐源口径审计。",
          ],
          [
            "<b>90 AI Services &amp; Self-Hosted Gateways + 44 Official Status Feeds</b>: Expands coverage to 37 coding agents &amp; IDEs, 34 foundation models, and 19 API balance &amp; gateway providers (<code>sub2api</code>, <code>New API</code>, <code>LiteLLM</code>, <code>Bifrost</code>, <code>LLM Proxy</code>, <code>OpenAI Platform</code>, <code>xAI API</code>, <code>Vercel AI Gateway</code>, <code>SiliconFlow</code>, etc.), paired with 44 official status feeds, burn-rate ETA forecasting, opt-in local alerts, <code>0600</code> credential vault, redacted diagnostics, and <code>--json</code> CLI output.",
            "<b>90 款 AI 服务与自建网关 + 44 官方状态源 + 耗尽预测与 <code>--json</code> CLI</b>：覆盖 37 款编程智能体/IDE、34 款大模型订阅与 19 款 API 余额/自建网关（<code>sub2api</code>、<code>New API</code>、<code>LiteLLM</code>、<code>Bifrost</code>、<code>LLM Proxy</code> 等），内置 44 个官方服务状态页聚合、耗尽速率预测、默认关闭的本地预警通知、<code>0600</code> 凭据保险箱、一键脱敏诊断与 <code>--json</code> CLI。",
          ],
        ]],
        ["improved", [
          [
            "<b>Incremental Binary File Cache (<code>TokenSpendFileCache</code>) &amp; Streamlined Settings</b>: Caches unchanged session logs by <code>(dev, ino, size, mtime)</code> with startup warmup for ~325 ms warm rescans and <code>0 ms</code> tab clicks across 15+ GB of logs; removes the redundant static wave toggle so Dock waves stay permanently animated (while respecting macOS Reduce Motion) with a tighter <code>556pt</code> Settings window.",
            "<b>增量二进制缓存秒开与设置面板精简</b>：按 <code>(dev, ino, size, mtime)</code> 持久化解析摘要并启动静默预热，十余 GB 日志温刷约 325 ms、菜单栏点击 <code>0 ms</code> 秒开；移除冗余的「水波动态」静止选项，默认固定灵动水波（继续尊重系统减弱动态效果）并收紧设置窗高度至 <code>556pt</code>。",
          ],
        ]],
        ["fixed", [
          [
            "<b>14 Token Spend Accuracy &amp; Concurrency Audit Fixes</b>: Uses per-thread <code>FileManager()</code> in concurrent enumerators, hardens Claude streaming &amp; Codex fork/running-total deduplication + <code>.zst</code> decompression, and aligns calendar timezone bucketing.",
            "<b>Token 花费统计 14 项准确性与并发安全修复</b>：并发目录枚举改用线程独立 <code>FileManager()</code> 消除竞态，加固 Claude 流式与 Codex 分叉/累计去重及 <code>.zst</code> 解压，校准本地日历时区分桶与异常日志容错。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.4.3", id: "v1-4-3", date: "2026-12-03",
      title: ["Kimi Code Desktop Bundle ID fix for live Dock water levels", "修复 Kimi Code 桌面端 Bundle ID 缺失导致 Dock 无水位"],
      summary: ["Adds the official Kimi Code macOS desktop Bundle ID (com.kimi.code.desktop) as the primary identifier for AgentID.kimicode so /Applications/Kimi Code.app renders live Dock water levels immediately.", "将真实桌面端 Bundle ID（com.kimi.code.desktop）补全为 Kimi Code 首位主 ID，修复 /Applications/Kimi Code.app 在 Dock 上无法识别与渲染实时水位的问题。"],
      groups: [
        ["fixed", [
          ["Prepends com.kimi.code.desktop to AgentID.kimicode.bundleIdentifiers so Dock tile discovery, hover cards, live Metal water rendering, and running-state detection work seamlessly with /Applications/Kimi Code.app while keeping consumer Kimi strictly isolated.", "将 com.kimi.code.desktop 设为 AgentID.kimicode 首位主 Bundle ID，打通 /Applications/Kimi Code.app 的 Dock 磁贴识别、悬停卡片、实时水位渲染与运行态检测，并与消费端 Kimi 保持严格域隔离。"],
        ]],
      ],
    },
    {
      ver: "v1.4.2", id: "v1-4-2", date: "2026-12-02",
      title: ["Kimi Code /me profile & Allegretto tier lookup + adaptive Grok Build (Cursor) support", "补全 Kimi Code 账号昵称与 Allegretto 套餐识别，同步适配 Grok Build (Cursor)"],
      summary: ["Enriches local Kimi Code OAuth/API quotas with cached /coding/v1/me profile & musical tier badges (including domestic CN nickname accounts) and upgrades the Cursor slot with smart adaptive Grok Build (Cursor) naming & local Sand quota sync.", "本地 Kimi Code OAuth/API 路径新增带缓存的 /coding/v1/me 账号昵称与套餐等级（Allegretto 等）识别；同步升级 Cursor 槽位为智能自适应 Grok Build (Cursor)，支持 Grok Build.app 本地缓存额度与独立 Grok Bot 双图标并存。"],
      groups: [
        ["changed", [
          ["Upgrades the Cursor slot to smart adaptive Grok Build (Cursor): automatically displays Grok Build when Grok Build.app is installed (or Cursor on legacy Cursor.app), reads Grok Build v3.32+ local sand-client-persistence quotas, and coexists cleanly alongside standalone Grok Bot.", "原 Cursor 槽位智能自适应升级为 Grok Build (Cursor)：按本机安装版本自动显示「Grok Build」或「Cursor」，原生打通 Grok Build v3.32+ 本地缓存额度读取，并与独立 Grok Bot 双图标同时并存。"],
        ]],
        ["fixed", [
          ["Calls cached GET /coding/v1/me alongside /coding/v1/usages to display email or domestic CN nickname + user_level_name (Allegretto, Moderato, Vivace), and hides the primary Login & Sync prompt once live quota is active.", "在 /coding/v1/usages 旁路并发缓存读取 /coding/v1/me（支持邮箱与国内区手机号 nickname 及 Allegretto 等级），消除已拉取额度却显示「未识别 / 未登录」与「登录同步」按钮的问题。"],
        ]],
      ],
    },
    {
      ver: "v1.4.1", id: "v1-4-1", date: "2026-12-02",
      title: ["Default-browser login sync, macOS permission auto-resume & environment isolation", "默认浏览器直连登录同步、macOS 权限自动接续与进程环境净化"],
      summary: ["Syncs signed-in sessions directly from your default browser (Chrome, Safari, Firefox, Arc, Edge, Brave), guides macOS Full Disk Access with automatic post-restart sync, and sanitizes inherited terminal proxy environments.", "支持直接从系统默认浏览器（Chrome、Safari、Firefox、Arc 等）无感同步已登录额度，提供 macOS 完全磁盘访问权限一键引导与重启自动接续，并净化终端遗留代理环境。"],
      groups: [
        ["changed", [
          ["One-click Login & Sync reads active default-browser sessions in an isolated ephemeral store, opens the browser only when signed out, and keeps a permission-free in-app login fallback in the overflow menu.", "「登录同步」在默认浏览器已登录时直接拉取额度，仅在未登录时打开浏览器原生登录，并在 ⋯ 菜单保留免磁盘权限内置登录入口。"],
        ]],
        ["fixed", [
          ["Strips dead sandbox loopback proxies and missing temporary CA bundle paths for Antigravity and Codex CLI probes, preserves existing WorkBuddy sessions, and hardens Gemini /usage redirect hydration.", "自动剥离失效本地代理与临时证书路径以保障 Antigravity 和 Codex 稳定探测，保留 WorkBuddy 既有会话并加固 Gemini 用量页重定向水合解析。"],
        ]],
      ],
    },
    {
      ver: "v1.4.0", id: "v1-4-0", date: "2026-12-01",
      title: ["Kimi Code support, compact Braun-tick list UI & native macOS 26 Liquid Glass controls", "新增 Kimi Code 独立适配、通栏博朗刻度列表与原生 macOS 26 液态玻璃控件"],
      summary: ["Adds first-class Kimi Code quota monitoring (OAuth, Coding API key & Console sync) and refines Settings with an inset-grouped Braun-tick list and native macOS 26 Tahoe Liquid Glass switches and sliders.", "新增 Kimi Code 三通道真实额度监测（本地 OAuth、Coding API Key 与控制台同步），并将设置界面升级为柔圆通栏博朗刻度列表与原生 macOS 26 液态玻璃开关及滑块。"],
      groups: [
        ["added", [
          ["First-class Kimi Code coding-agent provider supporting local OAuth with locked token refresh, Coding API keys, and Console sync, strictly isolated from Moonshot Open Platform balances.", "新增 Kimi Code 编程智能体独立支持，覆盖本地 OAuth（含跨进程锁续期）、Coding API Key 与控制台同步，与 Moonshot 开放平台余额严格隔离并执行 5h/周限额短板定律。"],
        ]],
        ["changed", [
          ["Refined 436pt Settings window with inset-grouped rows, 10-cell Braun quota ticks, color-wheel swatches, Liquid Glass sliding segments, native macOS 26 switches/sliders, and a smooth Running Logs drawer.", "重构 436pt 紧凑设置窗口：采用通栏单列列表、10 格博朗刻度、色环微标、Liquid Glass 滑动分段器、苹果原生开关与滑块及丝滑运行日志抽屉。"],
        ]],
      ],
    },
    {
      ver: "v1.3.7", id: "v1-3-7", date: "2026-11-30",
      title: ["Bundled Codex CLI, custom icons and Accessibility", "Codex 内置 CLI、自选图标与辅助功能授权"],
      summary: ["Codex-only desktop installs can report quota. Dock icons and hover monitoring follow your settings.", "仅安装桌面应用也能读取 Codex 额度。图标和悬停监测会随设置更新。"],
      groups: [["fixed", [
        ["AgentGauge can read Codex quota through the CLI bundled inside recent ChatGPT.app and Codex.app installations.", "仅安装新版 ChatGPT.app 或 Codex.app 时，AgentGauge 也能通过应用内置的 CLI 读取 Codex 额度。"],
        ["The Dock overlay, hover card, menu bar and Settings follow the Codex icon selected for the installed app.", "Dock 水位图标、悬停卡片、菜单栏和设置会跟随已安装应用选用的 Codex 图标。"],
        ["Dock monitoring starts after you grant Accessibility and stops when you revoke it. Granting access again resumes monitoring without restarting AgentGauge.", "授予辅助功能权限后，Dock 悬停监测会自动开启；撤销时停止，再次授权即可恢复，无需重启 AgentGauge。"],
      ]]],
    },
    {
      ver: "v1.3.6", id: "v1-3-6", date: "2026-11-30",
      title: ["Codex and Antigravity quota detection", "修复 Codex 与 Antigravity 额度探测"],
      summary: ["Quota probes now use the terminal environment and report failures in Settings.", "额度探测支持终端配置的安装路径，设置卡片会显示具体失败原因。"],
      groups: [
        ["fixed", [
          ["AgentGauge now finds Codex and agy installed through a shell or version manager and starts them with the terminal runtime. Codex uses the same account directory for quota and plan information.", "在终端通过版本管理器安装的 Codex 和 agy 现在可以在 AgentGauge 中读取额度。Codex 的额度和套餐信息使用同一个账号目录。"],
          ["Settings shows the reason when a probe fails, including a missing CLI or a required Codex login. Antigravity reads the last quota written before the CLI exits.", "设置卡片在探测失败后显示具体原因，例如找不到可执行文件或需要登录 Codex。Antigravity 会读取 CLI 退出前写入的最后一份额度。"],
        ]],
      ],
    },
    {
      ver: "v1.3.5", id: "v1-3-5", date: "2026-11-25",
      title: [
        "Restored full-contrast mineral plan nameplate in Menu Bar popover",
        "修复菜单栏套餐矿石铭牌透明发虚问题（保留完整深底与一键菜单）",
      ],
      summary: [
        "Replaces SwiftUI borderless Menu wrapping on the Menu Bar plan badge with a full-fidelity plain button + native NSMenu popup so plan multiplier nameplates stay crisp on macOS 26 Tahoe.",
        "移除 macOS 26 Tahoe 上会剥离胶囊底色的无边框 Menu 包装，改用原生高对比矿石铭牌按钮配合 NSMenu 弹出菜单，视觉与悬停卡片 100% 统一。",
      ],
      groups: [
        ["fixed", [
          [
            "<b>Crisp Anodized Mineral Plan Nameplate (<code>InteractivePlanBadgeButton</code>)</b>: Fixed <code>Pro Lite · 5x</code> / <code>AI Ultra · 20x</code> badges appearing transparent inside the Menu Bar popover on macOS 26 Tahoe while preserving 1-click multiplier switching.",
            "<b>菜单栏套餐铭牌满血高对比渲染</b>：彻底解决 <code>Pro Lite · 5x</code> / <code>AI Ultra · 20x</code> 徽章背景变透明看不清的问题，同时保持点击原地弹出原生菜单一键切换倍率。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.3.4", id: "v1-3-4", date: "2026-11-25",
      title: [
        "End-to-end Ed25519 OTA & atomic rollback, off-main-thread Mach IPC & strict account isolation",
        "全链路 Ed25519 验签与内核原子回滚、离主线程 Dock IPC 与严格多账号隔离加固",
      ],
      summary: [
        "Fixes all 18 findings from a full cross-model codebase security & reliability audit: enforces Ed25519 verification on every update path, upgrades installs to kernel-atomic renamex_np swap with auto-rollback, fixes WebUsageFetcher concurrency & Mach bootstrap port leaks, and hardens account/pool/product isolation.",
        "针对全仓深度代码审查一次性修复 18 项安全与稳定性隐患：全链路强制 Ed25519 验签与内核级原子替换回滚、修复网页刷新队列竞态与 Mach 端口泄漏、彻底加固多账号/多池/跨产品隔离与发布门禁。",
      ],
      groups: [
        ["fixed", [
          [
            "<b>End-to-End Ed25519 Verification &amp; Kernel-Atomic <code>renamex_np</code> Rollback</b>: GitHub fallback and <code>install.sh</code> now strictly require Ed25519-signed <code>latest.json</code> + SHA-256 + bundle version/signature verification; OTA, terminal, and DMG upgraders perform same-volume atomic swaps and roll back automatically if launch fails.",
            "<b>全链路 Ed25519 强制验签与内核原子回滚</b>：GitHub 回退源与 <code>install.sh</code> 统一执行 Ed25519 + SHA-256 + 解包元数据校验；OTA、终端安装器与 DMG 助手统一采用同卷 <code>renamex_np</code> 原子交换并在启动异常时自动回滚。",
          ],
          [
            "<b>Zero-Stall <code>WebUsageFetcher</code> Queue, Off-Main-Thread Dock IPC &amp; Port Leak Fix</b>: Eliminated FIFO handoff races &amp; stale JS callbacks in <code>WebUsageFetcher</code>, fixed <code>TASK_BOOTSTRAP_PORT</code> send-right leak in <code>NativeDockTile.c</code>, moved Dock Mach IPC to a dedicated serial queue with <code>pendingReleases</code> compensation, and added a <code>2.5s</code> timeout on Claude Keychain probes.",
            "<b>网页队列防卡死、离主线程 Dock IPC 与端口泄漏修复</b>：消除 <code>WebUsageFetcher</code> 续体丢失与旧回调串台；修复 <code>NativeDockTile.c</code> bootstrap 端口泄漏并将 Dock IPC 迁出主线程配合失败补偿释放；为 Claude Keychain 探针增加 <code>2.5s</code> 硬超时。",
          ],
          [
            "<b>Strict Account, Pool &amp; Cross-Product Isolation</b>: Unified <code>Cursor</code> ↔ <code>Grok Bot</code> sharing checks (exact slot/email + both valid reset epochs within <code>&le;300s</code>), identity-keyed caches &amp; transient-error guards, fixed Antigravity single-pool fallback &amp; Gemini CLI cache tagging, unified <code>1970</code> reset-date sanitization, and guarded website <code>localStorage</code> access.",
            "<b>严格多账号、模型池与跨产品隔离</b>：<code>Cursor</code> ↔ <code>Grok Bot</code> 共享强制要求精确槽位/邮箱且双有效重置时间差 <code>&le;300s</code>；缓存与报错保留严格按账号隔离；修复 Antigravity 缺池借用与 Gemini CLI 缓存越界；全量过滤 <code>1970</code> 哨兵时间，并修复官网无痕模式存储异常。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.3.3", id: "v1-3-3", date: "2026-11-25",
      title: [
        "Unified 3x/5x/20x plan multipliers, zero-IPC Dock hover optimization & automated release gates",
        "全平台 3x / 5x / 20x 套餐倍率引擎、零阻塞 Dock 悬停优化与自动化测试门禁",
      ],
      summary: [
        "Unifies 3x/5x/20x plan multipliers and per-account memory across Antigravity, Gemini, ChatGPT/Codex, Claude, Cursor and Grok Bot, eliminates 60Hz/30Hz main-thread Dock IPC stalls, cuts idle CLI spawns by ~65%, and introduces fast offline swift test guardrails.",
        "全面统一 Antigravity / Gemini、ChatGPT / Codex、Claude、Cursor 与 Grok Bot 的 3x / 5x / 20x 倍率识别与按邮箱记忆，消除 60Hz/30Hz Dock 主线程高频 IPC 阻塞并将闲置期 CLI 唤醒降低约 65%，同时沉淀 AGENTS.md 规范与离线单元测试发布门禁。",
      ],
      groups: [
        ["fixed", [
          [
            "<b>Unified Cross-Platform <code>3x / 5x / 20x</code> Multiplier Engine &amp; 1-Click Menu Bar Switcher</b>: Automatically detects and preserves <code>AI Ultra · 5x / 20x</code>, <code>Pro Lite · 5x</code> / <code>Pro · 20x</code>, <code>Max · 5x / 20x</code>, <code>Pro+ · 3x</code> / <code>Ultra · 20x</code>, and <code>Heavy · 20x</code> without truncation; clicking the plan pill in the Menu Bar or Settings switches multipliers in <code>&lt;1ms</code> and remembers each <code>(app, email)</code> independently.",
            "<b>全平台统一 <code>3x / 5x / 20x</code> 倍率引擎与菜单栏一键切换</b>：自动识别并无截断展示 <code>AI Ultra · 5x / 20x</code>、<code>Pro Lite · 5x</code> / <code>Pro · 20x</code>、<code>Max · 5x / 20x</code>、<code>Pro+ · 3x</code> / <code>Ultra · 20x</code>、<code>Heavy · 20x</code>；点击菜单栏套餐徽章即可 <code>&lt;1ms</code> 切换倍率并按「应用 + 邮箱」独立记忆。",
          ],
          [
            "<b><code>agy 1.5.16</code> Delayed <code>plan_tier</code> Sync &amp; <code>tick()</code> Multi-Variant Lock</b>: Continuously reads <code>agy</code> status output until <code>plan_tier</code> populates (~1s after quota), isolates cached tiers by email, and passes <code>preferredBundleID</code> on every 30fps Dock redraw.",
            "<b><code>agy 1.5.16</code> 套餐异步补读与 <code>tick()</code> 多变体锁定</b>：持续等待 <code>plan_tier</code> 字段就绪并将缓存按邮箱严格隔离，同时补齐 30fps 渲染循环中的 <code>preferredBundleID</code> 传递。",
          ],
        ]],
        ["improved", [
          [
            "<b>Zero-IPC 60Hz/30Hz Dock Loop &amp; Activity-Aware CLI Caching</b>: Caches <code>DockLocator.currentOrientation()</code> (<code>3s</code>) and the <code>com.apple.dock.server</code> Mach send right, reuses active tiles via <code>&lt;1µs</code> <code>kill(pid, 0)</code>, lowers <code>mach_msg</code> send timeout from <code>100ms</code> to <code>16ms</code>, and extends idle CLI TTL when local DB/history mtimes are unchanged (<code>~65%</code> fewer idle spawns).",
            "<b>零阻塞 60Hz/30Hz Dock 悬停渲染与活动感知 CLI 缓存</b>：缓存 Dock 方位与 <code>com.apple.dock.server</code> Mach 端口、通过 <code>kill(pid, 0)</code> 零开销复用活跃图块、将 <code>mach_msg</code> 超时压降至 <code>16ms</code>，并在本地会话无更新时拉长后台 CLI 缓存（闲置期唤醒降低约 <code>65%</code>）。",
          ],
          [
            "<b><code>AGENTS.md</code> Invariants, Single <code>VERSION</code> Source &amp; <code>swift test</code> Release Gate</b>: Adds a 12-case offline <code>AgentGaugeCoreTests</code> suite, <code>Scripts/sync_version.sh</code>, and <code>Scripts/verify_release.sh</code> guarding every future release.",
            "<b><code>AGENTS.md</code> 工程红线、单一 <code>VERSION</code> 源与 <code>swift test</code> 发布门禁</b>：沉淀 12 项核心回归离线单元测试、一键版本同步脚本与全自动发布前校验门禁。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.3.2", id: "v1-3-2", date: "2026-11-24",
      title: [
        "WYSIWYG Dock water color, real Claude / GPT model labels & AI Ultra 5x/20x tiers",
        "Dock 水色所见即所得、Antigravity Claude / GPT 真实模型名与 AI Ultra 5x/20x 档位",
      ],
      summary: [
        "Keeps Dock liquid water 100% faithful to your selected custom or brand color at all quota levels, labels Antigravity's third-party model pool accurately as Claude / GPT, adds Google AI Ultra 5x / 20x badges, and fixes 1970 sentinel reset timestamps.",
        "Dock 图标水波不再因低水位强制变黄/变红，所选颜色 100% 所见即所得；Antigravity 第三方池更正为实际模型名 Claude / GPT，补齐 Google AI Ultra 5x / 20x 档位徽章，并修复未消耗池的 1970 哨兵时间戳误报。",
      ],
      groups: [
        ["fixed", [
          [
            "<b>100% WYSIWYG Dock Water Color</b>: Removed hardcoded <code>&le;30%</code> amber and <code>&le;15%</code> red tint overrides inside <code>NativeIconRenderer</code> so Dock water and badges always preserve your chosen color, while keeping low-quota amber/red bars cleanly inside hover cards, menu bar rows, and Settings cards.",
            "<b>Dock 水色 100% 所见即所得</b>：移除 <code>NativeIconRenderer</code> 在 <code>&le;30%</code> / <code>&le;15%</code> 下强制覆盖水体和徽标颜色的逻辑，无论余量多少均忠实呈现所选颜色/主题色，低额度变橙/红提醒统一保留在悬停与面板进度条上。",
          ],
          [
            "<b><code>Claude / GPT</code> Model Pool Naming, <code>AI Ultra · 5x / 20x</code> Badges &amp; Epoch Sentinel Fix</b>: Replaced vendor label <code>Anthropic</code> with actual model family <code>Claude / GPT</code> across Antigravity windows and switchers, added <code>AI Ultra · 5x</code> / <code>20x</code> pill &amp; subtitle support, and filtered Unix epoch <code>1970-01-01</code> sentinels on untouched <code>100%</code> pools so they honestly show <code>未消耗</code>.",
            "<b>Antigravity <code>Claude / GPT</code> 真实模型命名、<code>AI Ultra · 5x / 20x</code> 档位与哨兵时间修复</b>：将第三方池由厂商名「Anthropic」更正为实际模型名 <code>Claude / GPT</code>，新增 <code>AI Ultra · 5x / 20x</code> 徽章与一键标注，并过滤未消耗池返回的 <code>1970-01-01</code> 哨兵时间。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.3.1", id: "v1-3-1", date: "2026-11-23",
      title: [
        "Cross-product quota boundary isolation (Gemini.app vs Antigravity, Grok.app vs Grok Bot) & anti-noise scraping",
        "全目录跨产品独立额度池硬隔离（Gemini.app / Antigravity、Grok.app / Grok Bot）与防误采校准",
      ],
      summary: [
        "Decouples standalone consumer apps from developer coding-agent quota pools even under the same subscription account, eliminates conversational false positives during web scraping, and locks multi-variant Dock tiles strictly to the hovered bundle ID.",
        "即便登录同一订阅账号，消费级对话客户端与开发者编程智能体亦拥有独立计费桶与重置时间：彻底解耦 Gemini.app 与 Antigravity、Grok.app 与 Grok Bot，剥离聊天文本防误采，并锁定多变体 Dock 图标精准投递。",
      ],
      groups: [
        ["fixed", [
          [
            "<b>Strict Product-Boundary Quota Isolation (<code>Gemini.app</code> vs <code>Antigravity</code>, <code>Grok.app</code> vs <code>Grok Bot</code>)</b>: Standalone <code>Gemini.app</code> (<code>com.google.GeminiMacOS</code>) never borrows <code>Antigravity</code> developer buckets and instead parses <code>gemini.google.com/usage</code> (<code>Current usage</code> + <code>Weekly limit</code>) directly; consumer <code>Grok.app</code> (<code>com.grokapp.desktop</code>) never borrows <code>Grok Bot</code> coding quota; and <code>Cursor</code> ↔ <code>Grok Bot</code> additionally checks <code>&le;300s</code> reset-epoch agreement.",
            "<b>跨产品线独立额度池硬隔离（<code>Gemini.app</code> vs <code>Antigravity</code>、<code>Grok.app</code> vs <code>Grok Bot</code>）</b>：独立版 <code>Gemini.app</code> 不再借用 <code>Antigravity</code> 开发者池，改为专属解析 <code>gemini.google.com/usage</code>「当前用量 + 每周限额」；消费级 <code>Grok.app</code> 不再借用 <code>Grok Bot</code> 编程周额度；<code>Cursor</code> ↔ <code>Grok Bot</code> 额外校验重置时间偏差（<code>&le;5 分钟</code>）防串池。",
          ],
          [
            "<b>Anti-Noise DOM Quota Extraction, Console Billing URLs &amp; Multi-Variant Dock Targeting</b>: <code>GenericWebUsageProvider</code> strips chat messages, <code>&lt;pre&gt;</code>/<code>&lt;code&gt;</code> blocks, and markdown bodies before quota matching, adds trailing currency parsing (<code>CNY</code>/<code>RMB</code>/<code>USD</code>/<code>元</code>) and <code>360s</code> caching, updates <code>Qwen</code> &amp; <code>MiniMax</code> console billing URLs, and locks <code>NativeTileChannel</code> to the exact hovered <code>bundleID</code> when variants (<code>Zed</code> / <code>Zed Preview</code>, <code>WorkBuddy</code> / <code>CodeBuddy</code>) coexist.",
            "<b>网页会话防误采、控制台账单直达与多变体 Dock 精准投递</b>：网页采集自动剥离聊天气泡与代码块，新增后置币种单位（<code>CNY</code>/<code>RMB</code>/<code>USD</code>/<code>元</code>）识别与快照缓存，校准千问百炼与 MiniMax 余额页入口，并确保多变体应用并存时仅点亮鼠标当前悬停的精确图标。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.3.0", id: "v1-3-0", date: "2026-11-22",
      title: [
        "Ed25519 signed remote push auto-updater & Gemini vs Anthropic dual-pool engine",
        "Ed25519 签名远程推送热更新系统与第一性原理双算力池引擎",
      ],
      summary: [
        "Introduces native one-click remote push OTA updates (Ed25519 + SHA-256 verified, atomic overwrite & restart without Gatekeeper prompts), separates Antigravity's Gemini and Anthropic quota pools, and enforces min(5h, 7d weekly) bottleneck dominance.",
        "新增菜单栏与设置页一键远程推送热更新（Ed25519 签名 + SHA-256 校验、原子覆盖并自动重启、自动清理旧版驻留进程），分离 Antigravity 内 Gemini 与 Anthropic 双算力池，并统一执行多窗口木桶串联定律。",
      ],
      groups: [
        ["added", [
          [
            "<b>Cryptographically Signed Remote Push Auto-Updater (<code>UpdateManager</code>)</b>: Menu bar indicator dot, one-click popover banner, and Settings inspector backed by <code>CryptoKit</code> Ed25519 signatures + SHA-256 verification over <code>usage.komorebi.date/updates/latest.json</code> (with GitHub Releases fallback), atomic <code>/Applications/AgentGauge.app</code> replacement, automatic cleanup of older <code>v1.1–v1.2.1</code> memory processes, and <code>curl -fsSL https://usage.komorebi.date/install.sh | bash</code>.",
            "<b>Ed25519 数字签名远程推送热更新系统（<code>UpdateManager</code>）</b>：支持菜单栏角标、弹窗横幅与设置顶部一键静默下载、原子覆盖 <code>/Applications/AgentGauge.app</code> 并自动重启（免重复触发 Gatekeeper 弹窗），自动接管清理旧版后台进程，并提供终端一行覆盖升级脚本。",
          ],
        ]],
        ["fixed", [
          [
            "<b>Antigravity <code>Gemini</code> vs <code>Anthropic</code> Dual-Pool Isolation</b>: <code>AntigravityProvider</code> now separates <code>gemini-5h</code> / <code>gemini-weekly</code> from <code>3p-5h</code> / <code>3p-weekly</code>, detects the active Desktop conversation model in <code>&lt;0.5ms</code> on Dock hover / Menu Bar wake, labels untouched rolling <code>5h</code> windows as unconsumed, and provides a 4-mode pool selector (<code>Auto</code>, <code>Min Bottleneck</code>, <code>Gemini</code>, <code>Anthropic</code>).",
            "<b>Antigravity 内 <code>Gemini</code> 与 <code>Anthropic</code> 双独立算力池隔离</b>：彻底解决依赖 CLI 默认模型而掩盖 Anthropic 池见底的问题；现支持在靠近 Dock 或打开菜单栏时以 <code>&lt;0.5ms</code> 识别桌面端当前模型池，未消耗的 5h 滚动窗如实标为 <code>未消耗</code>，并提供四档主读数池一键切换。",
          ],
          [
            "<b>Anthropic <code>0..100</code> Utilization Scaling &amp; Series-Gate Bottleneck Law</b>: Fixed <code>ClaudeProvider</code> misreading <code>0.5%–1.0%</code> used as <code>50%–100%</code> used, and enforced <code>min(5h, 7d weekly)</code> across <code>Claude</code> and <code>Codex</code> so an exhausted weekly cap is never masked as <code>100%</code> after a 5-hour session reset.",
            "<b>修复 Claude 低消耗比例跳变与多窗口木桶串联定律</b>：修复 <code>ClaudeProvider</code> 在 <code>&le;1.0%</code> 用量区间的 100 倍缩放错误，并在 <code>Claude</code> 与 <code>Codex</code> 中统一取 <code>min(5h 会话窗口, 7d 周总额度)</code> 作为真实瓶颈余量。",
          ],
        ]],
        ["improved", [
          [
            "<b><code>Dual-Track HUD</code> (#09), Account Isolation &amp; True Manual Refresh</b>: Upgraded <code>Dual-Track HUD</code> to render <code>Gemini + Anthropic</code> pools (or <code>5h + Weekly</code>) with low-quota alert colors, added strict account-slot matching &amp; single-flight deduplication between <code>Cursor</code> and <code>Grok Bot</code>, restored the progress bar in <code>.primaryOnly</code> tooltip mode, and made Manual Refresh invalidate all in-memory caches immediately.",
            "<b>升级双轨微仪表、账号槽位隔离与手动刷新穿透</b>：<code>双轨微仪表</code> 现独立渲染双池或 <code>5h + 周限</code> 双轨并支持低水位变红预警；<code>Cursor</code> 与 <code>Grok Bot</code> 增加严格账号槽位校验与并发合并；补齐「仅主额度」悬停进度条，且手动点击刷新立即穿透全部缓存。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.2.1", id: "v1-2-1", date: "2026-11-22",
      title: [
        "Zero-flicker Schmitt-trigger Dock seam handoff & official Changelog",
        "Dock 图标缝隙零闪烁施密特触发器、多样式混搭片头与官方更新日志",
      ],
      summary: [
        "Eliminates hover boundary oscillation between adjacent Dock icons when macOS Dock Magnification is active, upgrades the 62s film opening to showcase 6 liquid styles side-by-side, and introduces the versioned product Changelog.",
        "彻底解决开启 macOS Dock 放大时鼠标停在相邻图标交界或空隙处来回闪烁切换的问题，重制多样式同屏混搭宣传片头，并上线双语版本更新日志。",
      ],
      groups: [
        ["fixed", [
          [
            "<b>No more Dock boundary or inter-icon seam flickering (<code>A ↔ B</code> / <code>On ↔ Off</code>)</b>: <code>OverlayManager</code> previously blended 30Hz live magnified <code>AXFrame</code> coordinates with 60Hz unmagnified baseline <code>cachedDockTiles</code>, letting the two coordinate frames disagree along icon edges. <code>DockLocator</code> now classifies all five <code>AXUIElementCopyElementAtPosition</code> states (<code>.matched</code>, <code>.dockGap</code>, <code>.untrackedItem</code>, <code>.outsideDock</code>, <code>.openMenu</code>) under a single-authority 60Hz state machine with a <code>3.8–5.5pt</code> Schmitt-trigger penetration threshold (<code>~17pt</code> bidirectional deadband) and inter-icon seam hold.",
            "<b>消除 Dock 相邻图标交界与中间缝隙处的来回闪烁跳变</b>：此前 <code>OverlayManager</code> 同时混用了 30Hz 实时放大态 <code>AXFrame</code> 与 60Hz 未放大基线缓存 <code>cachedDockTiles</code>，导致两套坐标系在边缘竞争。现重构 <code>DockLocator</code> 五态分类状态机，由单一 60Hz 权威状态机配合 <code>3.8–5.5pt</code> 施密特触发器（双向约 <code>17pt</code> 迟滞死区）与空隙保持带，在任意停留点实现零闪烁锁定。",
          ],
        ]],
        ["added", [
          [
            "<b>Interactive Website Changelog &amp; Repository <code>CHANGELOG.md</code></b>: Bilingual version timeline following Keep a Changelog &amp; Semantic Versioning with permanent per-release anchors.",
            "<b>上线官网双语更新日志板块与仓库 <code>CHANGELOG.md</code></b>：遵循 Keep a Changelog 与语义化版本规范，支持单版本锚点直链。",
          ],
        ]],
        ["improved", [
          [
            "<b>Multi-Style Film Opening &amp; <code>30+</code> Ecosystem Matrix</b>: Re-rendered the opening close-ups, 6-icon live Dock bar, and 2×2 draining quartet so <code>Top Timer Scrim</code>, <code>Pixel LED Matrix</code>, <code>Braun Arc Needle</code>, <code>Dual-Track HUD</code>, <code>Dynamic Split</code> and <code>Concentric R-Corner</code> appear side-by-side right from the start.",
            "<b>宣传片开场多样式同屏混搭与 <code>30+</code> 持续扩展矩阵</b>：重制开场高清特写、实景 Dock 6 图标混搭与 2×2 四宫格同步放水画面，开篇即呈现 6 款代表性液态样式的自由组合。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.2.0", id: "v1-2-0", date: "2026-11-22",
      title: [
        "11 curated optical-water styles, pure metered providers & API currency balances",
        "11 款纯图标精选光学水波样式、真实计费厂商提纯与 API 余额直连",
      ],
      summary: [
        "Unifies 11 precision-crafted pure-icon indicators onto the signature refracting bubble-water Metal shader, adds first-class API currency balance pools, and hardens sleep/IPC reliability.",
        "将 11 款纯图标精密余量样式统一至招牌微泡折射液态着色器，新增官方 API 货币余额池一等公民展示，并完成系统休眠与底层 IPC 自愈加固。",
      ],
      groups: [
        ["added", [
          [
            "<b>11 Curated Pure-Icon Liquid Styles</b>: Replaced experimental geometric semicircles with <code>Top Timer Scrim</code>, <code>Dynamic Split</code>, <code>Micro-Halo Text</code>, <code>Concentric R-Corner Dodge</code>, <code>Aperture Sweep</code>, <code>Pixel LED Matrix</code>, <code>Dual-Track HUD</code>, <code>Braun Arc Needle</code>, <code>5-Cell Prism Bar</code>, <code>Dynamic Micro-Island</code> and <code>Top Energy Brow</code> — all running over unified 16-bit optical bubble water.",
            "<b>11 款纯图标精选光学水波样式</b>：移除实验性半圆与外白圈边框，定制截图顶栏时间、动态反相字、微晶描边字、同心 R 角避让、光圈扇叶扫描、像素 LED 点阵、双轨微仪表、博朗圆弧指针、底部 5 格晶块、顶部灵动微岛与顶部弧形光眉，全系共享双层折射微泡水体。",
          ],
          [
            "<b>First-Class API Currency Balances &amp; New Native Providers</b>: Added <code>balanceDisplay</code> / <code>dockBalanceShort</code> for <code>DeepSeek</code> and <code>Kimi</code> currency balance pools (e.g. <code>¥28.50</code> in card, <code>¥29</code> on Dock icon), <code>VS Code (Copilot)</code> via <code>gh api</code>, <code>Windsurf</code> local Protobuf state parsing, <code>MiniMax</code> Coding Plan support, and full offline <code>256×256</code> squircle icons.",
            "<b>官方 API 货币余额池与多家原生 Provider</b>：支持 DeepSeek / Kimi 货币余额展示（悬停卡片显示 <code>¥28.50</code>、Dock 图标显示 <code>¥29</code>），新增 VS Code (Copilot) 本地配额、Windsurf 本地状态解析、MiniMax 接入及全量 <code>256×256</code> 离线兜底图标。",
          ],
        ]],
        ["improved", [
          [
            "<b>First-Principles Metering Purification (Zero Fake <code>100%</code>)</b>: Purged non-metered local browsers, orchestrators and BYOK shells; unauthenticated providers strictly return <code>nil</code> rather than fabricating <code>100%</code>.",
            "<b>第一性原理计费目录提纯与「零假 100%」铁律</b>：剔除本地浏览器与无独立计费的空壳客户端；未认证状态严格返回空值，绝不伪造 <code>100%</code>。",
          ],
          [
            "<b>Gravity-Stabilized Wave Physics &amp; Low-Water Contrast</b>: Locked horizontal equilibrium (<code>targetTilt = 0</code>) with near-critical spring damping (<code>20 / 8.4</code>), and boosted scrim contrast on white icons (<code>ChatGPT</code>, <code>Antigravity</code>) at <code>14%–24%</code> low water.",
            "<b>重力稳态液面物理与浅色图标低水位增强</b>：移除异步倾角写冲突，升级近临界阻尼弹簧，并为纯白/浅色图标在 <code>14%–24%</code> 低水位区间自适应加深底衬对比度。",
          ],
          [
            "<b>Zero-Power Sleep &amp; Self-Healing Mach IPC</b>: Added <code>NSWorkspace</code> sleep/wake suspension, a 5s <code>NativeTileChannel</code> circuit breaker, strict DNS-boundary cookie matching, and deterministic subprocess reaping.",
            "<b>合盖休眠零功耗与 Mach 断路自愈</b>：新增睡眠/锁屏自动挂起、Dock 图块 Mach 通道 5 秒熔断自愈、严格域名边界 Cookie 匹配与子进程确定性回收。",
          ],
        ]],
        ["fixed", [
          [
            "<b>Restored Antigravity &amp; Gemini <code>AI Ultra</code> Plan Badge</b>: Replaced raw <code>openpty</code> with unbuffered <code>/usr/bin/script -q -F</code> + <code>/credits</code> redraw, scalar ANSI stripping, <code>AntigravityCLISingleFlight</code> deduplication, and 24h per-account caching.",
            "<b>修复 Antigravity 与 Gemini <code>AI Ultra</code> 套餐等级识别</b>：采用无缓冲伪终端重绘与纯 Swift 标量状态机剥离 ANSI 序列，配合单飞并发合并与 24 小时账号级缓存。",
          ],
          [
            "<b>Eliminated ChatGPT White-Squircle Seam</b>: Fixed a horizontal optical break across bright white app icons in <code>NativeIconRenderer</code>.",
            "<b>修复 ChatGPT 纯白图标断层伪影</b>：消除高亮度白色图标在水线过渡处的光学断层。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.1.2", id: "v1-1-2", date: "2026-11-21", older: true,
      title: [
        "120Hz horizontal hover rail, per-app anchor lock & open-source release",
        "120Hz 悬停卡片水平导轨锁定、单应用放大防抖与开源双语文档",
      ],
      summary: [
        "Locks hover cards to a constant horizontal rail across the Dock while eliminating magnification wobble, and opens the repository under the MIT License.",
        "锁定跨应用左右切换时的卡片水平导轨，消除 Dock 放大微呼吸导致的水平晃动，并以 MIT 协议开放双语源码仓库。",
      ],
      groups: [
        ["improved", [
          [
            "<b>120Hz Horizontal Rail &amp; Per-App Anchor Lock</b>: Decoupled <code>NSHostingView</code> intrinsic sizing from <code>NSPanel</code> origin positioning so cards glide horizontally without vertical jumps between <code>Grok Bot</code> and <code>WorkBuddy</code>, locking <code>centerX</code> per app once AX-confirmed.",
            "<b>120Hz 水平导轨平移与单应用锚点锁定</b>：解耦自适应视图测量与窗口定位，左右切换不同高度卡片时底边严格对齐同一水平线，并在 AX 确认后锁定单图标中心防止放大呼吸抖动。",
          ],
          [
            "<b>Unified Navbar Utility Capsule &amp; Bilingual Docs</b>: Added the unified GitHub + Language capsule, asset cache-busting, showcase gallery and MIT license.",
            "<b>官网顶部胶囊整合与开源双语文档</b>：统一导航栏 GitHub 与中英切换胶囊，发布双语架构文档与 MIT 开源协议。",
          ],
        ]],
      ],
    },
    {
      ver: "v1.1.0", id: "v1-1-0", date: "2026-11-20", older: true,
      title: [
        "Initial macOS 26 Tahoe release, 16-bit Metal shader & interactive WebGL Lab",
        "macOS 26 Tahoe 原生首发：16-bit Metal 液态着色器、顶栏看板与在线实验室",
      ],
      summary: [
        "First public release bringing live 16-bit half-float Metal liquid gauges to the macOS Dock, paired with a unified menu bar dashboard and browser WebGL shader port.",
        "首次公开发布：将 16-bit 半精度 Metal 实时液态水位带入 macOS Dock，配备一体成型菜单栏全局看板与浏览器实时 WebGL 液态实验室。",
      ],
      groups: [
        ["added", [
          [
            "<b>16-Bit Half-Float Metal Dock Renderer &amp; Watchdog</b>: Dual-wave optical water (<code>~1.7 ms</code>/frame), 24 refracting micro-bubbles, low-water auto-dodge, <code>0%</code> cost at rest, and crash-safe <code>AgentGaugeCleanup</code> restoration.",
            "<b>16-bit 半精度 Metal 渲染管线与守护还原</b>：单帧约 <code>1.7 ms</code> 双层波浪与微泡色散折射、低水位自动避让、闲置零占用，以及异常退出自动复原原生图标。",
          ],
          [
            "<b>Unified Menu Bar Popover, Studio &amp; Website</b>: Single-contour Liquid Glass menu bar dashboard, live badge customization studio, and interactive WebGL Liquid Lab on <code>usage.komorebi.date</code>.",
            "<b>菜单栏全局看板、样式工作台与交互官网</b>：无接缝液态玻璃菜单栏面板、实时水位样式工作台与产品官网。",
          ],
        ]],
      ],
    },
  ];

  const clFeed = $("#changelogFeed");
  const clToggleBtn = $("#clToggleOlder");
  let clShowOlder = /^#v1-1-/.test(location.hash);

  function renderChangelog() {
    if (!clFeed) return;
    clFeed.innerHTML = CHANGELOG_ENTRIES.map((e) => `
      <article class="cl-entry reveal in" id="${e.id}"${e.older && !clShowOlder ? " hidden" : ""}>
        <div class="cl-meta">
          <div class="cl-ver-row">
            <span class="cl-ver">${e.ver}</span>
            ${e.latest ? `<span class="cl-latest">${t("cl.latest")}</span>` : ""}
          </div>
          <time class="cl-date" datetime="${e.date}">${e.date}</time>
          <a class="cl-anchor" href="#${e.id}">#${e.ver}</a>
        </div>
        <div class="cl-body">
          <h3>${bi(e.title)}</h3>
          <p class="cl-summary">${bi(e.summary)}</p>
          <div class="cl-groups">
            ${e.groups.map(([kind, items]) => `
              <div class="cl-group">
                <span class="cl-tag ${kind}">${t(`cl.${kind}`)}</span>
                <ul class="cl-list">${items.map((it) => `<li>${bi(it)}</li>`).join("")}</ul>
              </div>`).join("")}
          </div>
        </div>
      </article>`).join("");
    if (clToggleBtn) {
      $("[data-cl-toggle-lbl]", clToggleBtn).textContent = t(clShowOlder ? "cl.less" : "cl.more");
    }
  }
  if (clToggleBtn) {
    clToggleBtn.addEventListener("click", () => {
      clShowOlder = !clShowOlder;
      renderChangelog();
    });
  }
  window.addEventListener("hashchange", () => {
    if (/^#v1-1-/.test(location.hash) && !clShowOlder) {
      clShowOlder = true;
      renderChangelog();
      const target = document.getElementById(location.hash.slice(1));
      if (target) target.scrollIntoView({ behavior: "smooth" });
    }
  });
  langListeners.push(renderChangelog);

  /* ================================================================== FILM */
  const filmFrame = $(".film-frame");
  const filmVideo = $("#filmVideo");
  filmVideo.removeAttribute("controls");
  $("#filmPlay").addEventListener("click", () => {
    filmFrame.classList.add("playing");
    filmVideo.setAttribute("controls", "");
    filmVideo.play().catch(() => {});
  });
  filmVideo.addEventListener("play", () => { filmVideo.setAttribute("controls", ""); filmFrame.classList.add("playing"); });
  filmVideo.addEventListener("ended", () => filmFrame.classList.remove("playing"));
  const modal = $("#filmModal"), modalVideo = $("#modalVideo");
  $$("[data-film-open]").forEach((b) => b.addEventListener("click", () => { modal.hidden = false; modalVideo.currentTime = 0; modalVideo.play().catch(() => {}); }));
  function closeModal() { modalVideo.pause(); modal.hidden = true; }
  $$("[data-film-close]").forEach((b) => b.addEventListener("click", closeModal));
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      if (!modal.hidden) closeModal();
      else if (ctxMenu && ctxMenu.classList.contains("open")) setCtx(false);
      else if (pop.classList.contains("open")) setPop(false);
    }
  });

  function setGlobalCurrency(nextCur) {
    const c = nextCur === "cny" ? "cny" : "usd";
    ledgerState.cur = c;
    stagePopover.setCurrency(c);
    bentoPopover.setCurrency(c);
    renderBentoLedger();
    if (countryMenuCtrl) countryMenuCtrl.syncCurrency();
  }

  /* ================================================================== BOOT */
  const qa = new URLSearchParams(location.search).get("qa");
  if (new URLSearchParams(location.search).has("qa")) document.documentElement.classList.add("qa");
  if (qa && document.getElementById(qa)) {
    for (const s of $$("main > section")) { if (s.id === qa) break; s.style.display = "none"; }
  }
  const initialBootLang = pickLang();
  applyLang(initialBootLang, false);
  if (typeof window.initNousCountryMenu === "function") {
    countryMenuCtrl = window.initNousCountryMenu({
      initialLang: initialBootLang,
      t,
      onSelectLanguage: (nextCode, animate) => applyLang(nextCode, Boolean(animate)),
      getCurrency: () => ledgerState.cur,
      onSetCurrency: (nextCur) => setGlobalCurrency(nextCur),
    });
  }
  syncLabTint();
  syncLevelUI(true);
  observeReveals();
  onScroll();
  fitStage();
  fitBentoPop();
  initLiquid();
  window.addEventListener("resize", () => { if (pop.classList.contains("open")) placePop(); });
})();
