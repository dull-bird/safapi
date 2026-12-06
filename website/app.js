(function () {
  'use strict';

  var STORAGE_THEME = 'safapi-theme';
  var STORAGE_LANG = 'safapi-lang';

  var COMMANDS = {
    xattr: {
      cmd: 'xattr -cr /Applications/SafaPi.app',
      noteKey: 'cmdNoteXattr'
    },
    source: {
      cmd: 'git clone https://github.com/dull-bird/safapi.git && cd safapi && ./scripts/build-app.sh',
      noteKey: 'cmdNoteSource'
    }
  };

  var SHOTS = [
    {
      id: 'translate',
      src: 'media/shot-immersive-translate.jpg',
      altEn: 'SafaPi Immersive Translate running beside Safari on an arXiv paper',
      altZh: 'Safari 旁侧的 SafaPi 纯 Agent 沉浸式双语翻译演示',
      titleEn: 'Viewport-First Agent CLI Immersive Translate',
      titleZh: '可视区域优先 · 纯 Agent CLI 沉浸式双语翻译',
      descEn: 'Streams bilingual paragraphs directly inside Safari using your local Agent CLI, following your active chat model by default or switching to a fast override.',
      descZh: '直接调用本机 Agent CLI 分流并发翻译当前视口段落（零外部翻译 Key），默认跟随当前对话模型，也可一键切换快速/省钱模型。'
    },
    {
      id: 'selection',
      src: 'media/shot-selection-a2ui.jpg',
      altEn: 'Instant unfocused Safari selection sync paired with a native Google A2UI Study Quiz card',
      altZh: '无需切焦点同步网页选区，并在侧栏生成原生 Google A2UI 交互精读卡',
      titleEn: 'Unfocused Selection Sync & Google A2UI v1.0 Cards',
      titleZh: '网页选区无缝同步 + 原生 Google A2UI 交互卡片',
      descEn: 'Select any passage inside Safari without losing focus and watch it stage immediately, paired with native SwiftUI quizzes, checklists, and study cards.',
      descZh: '在 Safari 里划选片段无需切焦点即可秒级同步进输入框，配合原生 SwiftUI 渲染的 A2UI 学习卡片与互动测验。'
    },
    {
      id: 'video',
      src: 'media/shot-youtube-chapters.jpg',
      altEn: 'SafaPi Video Companion showing clickable timestamps and explanations on YouTube',
      altZh: 'SafaPi 视频伴侣侧栏：YouTube 时间轴章节要点与本机只读 AI 弹幕',
      titleEn: 'Timestamped Video Chapters & Local AI Danmaku',
      titleZh: '视频时间轴章节要点与纯本地 AI 弹幕',
      descEn: 'Detects YouTube and Bilibili lectures automatically for timestamped takeaways, one-click player seeking, original caption inspection, and spoiler-free danmaku.',
      descZh: '自动识别 YouTube 与 B 站学习视频，输出可点击跳转的时间轴章节要点、原文字幕对照与无剧透纯本地弹幕。'
    },
    {
      id: 'form',
      src: 'media/shot-form-draft.jpg',
      altEn: 'SafaPi drafting structured fields safely on a web form without submitting',
      altZh: 'SafaPi 表单草稿填写：预填非敏感字段，绝不自动提交',
      titleEn: 'Safe Structured Form Drafting (Never Auto-Submits)',
      titleZh: '结构化表单安全填草稿（绝不自动提交）',
      descEn: 'Inspects visible inputs first, drafts structured text into non-sensitive fields clearly marked for review, and hard-blocks passwords, OTPs, payments, and submit buttons.',
      descZh: '先探测可见字段结构再填入草稿供你核对；遇到密码、验证码、银行卡或提交/发送/支付按钮自动拒绝。'
    },
    {
      id: 'sitepacks',
      src: 'media/shot-site-packs.jpg',
      altEn: 'Declarative JSON Site Packs with 8/8 active bundled packs alongside GitHub companion',
      altZh: '声明式 JSON 站点包（8/8 生效）与 GitHub 仓库原生阅读伴侣',
      titleEn: 'Declarative Site Packs & Isolated Per-Backend Settings',
      titleZh: '声明式 JSON 站点包与后端双层隔离配置',
      descEn: '8 bundled JSON Site Packs active immediately alongside runtime isolation, config profile sandboxing, and live EN/ZH interface switching.',
      descZh: '内置 8 套声明式 JSON 站点包开箱即用，配合按后端独立管理的运行源、配置隔离与中英双语实时切换。'
    }
  ];

  var I18N = {
    en: {
      navWhy: 'Why SafaPi',
      navShowcase: 'Showcase',
      navFeatures: 'Features',
      navSitePacks: 'Site Packs',
      navBackends: 'Backends',
      navSecurity: 'Security',
      heroEyebrow: 'macOS 14+ Universal · Native Swift · Plugin-Free · MIT',
      heroTitle: "Keep Safari's native speed.<br>Give it a real AI platform.",
      heroSub: "Safari is Apple's fastest, lowest-memory browser with Keychain, Passkeys, and iCloud Tabs — yet its AI story barely moved. SafaPi docks beside Safari with zero extensions, connecting the local agent CLIs you already use.",
      heroDownload: 'Download macOS DMG (v0.9.0)',
      heroWatch: 'Watch 90s Launch Film',
      heroGithub: 'View on GitHub',
      cmdTabXattr: 'First-Launch DMG Unlock',
      cmdTabSource: 'Build from Source',
      copyCmd: 'Copy',
      copiedCmd: 'Copied',
      cmdNoteXattr: 'Unsigned ad-hoc open-source DMG — run once after dragging SafaPi.app into Applications.',
      cmdNoteSource: 'Requires Xcode / Swift 6 toolchain and Node.js 20+ (22 LTS recommended).',
      meta1: 'Universal Binary (Apple Silicon + Intel)',
      meta2: 'Zero .appex Extensions',
      meta3: '5 Local Agent CLIs',
      meta4: 'Fail-Closed MCP Gates',
      showcaseKicker: '00 / LIVE PRODUCT SHOWCASE',
      showcaseTitle: 'Real Safari split-screen footage & Retina captures.',
      showcaseSub: 'Every clip and screenshot below was recorded from SafaPi v0.9.0 running natively beside Apple Safari on macOS.',
      videoBarTitle: 'SafaPi v0.9.0 — 90s Launch Film (720p H.264)',
      shotTabTranslate: 'Immersive Translate',
      shotTabSelection: 'Selection & A2UI',
      shotTabVideo: 'Video Chapters',
      shotTabForm: 'Safe Form Draft',
      shotTabSitepacks: 'Site Packs & Settings',
      expandBtn: 'Inspect Full-Res',
      whyKicker: '01 / DESIGN THESIS',
      whyTitle: 'Why SafaPi exists.',
      whySub: "You shouldn't have to trade Apple's best-engineered browser for a multi-gigabyte Chromium shell just to get serious AI workflows.",
      p1Title: "Keep Safari's native RAM, Passkeys & iCloud Tabs",
      p1Desc: 'Safari already gives Mac users unmatched battery life, hardware-backed Keychain & Passkeys, Private Relay, and seamless iCloud Tab handoff. SafaPi lets all of that stay untouched.',
      p2Title: "Give Apple's browser real agent intelligence today",
      p2Desc: "Apple's native AI presence in Safari has barely moved. SafaPi pairs WebKit speed with live multi-turn agents that read the exact page, cite paragraphs, translate in place, and draft forms safely.",
      p3Title: 'A 100% plugin-free, customizable native platform',
      p3Desc: 'No .appex Safari extension bundles, no App Group containers, and no store approval lock-in. Driven directly by native SwiftUI, Accessibility, Apple Events, and bounded DOM contracts.',
      featKicker: '02 / CORE CAPABILITIES',
      featTitle: 'Engineered in v0.9.0 for speed, clarity & context hygiene.',
      featSub: 'Every interaction from translation concurrency to inline thinking indicators is tuned so the sidebar feels like part of macOS itself.',
      f1Tag: 'Immersive Translate',
      f1Title: 'Pure Agent CLI Bilingual Translation',
      f1Desc: 'Translates visible viewport paragraphs first with a 3-worker warm ACP session pool — zero external DeepL or Google Translate API keys required. Matches your active chat model by default, with instant Auto (Fastest/Cheapest) or per-model overrides.',
      f2Tag: 'Google A2UI v1.0',
      f2Title: 'Native SwiftUI Interactive Cards',
      f2Desc: 'Agents render structured study plans, comprehension quizzes, checklists, and algorithm coaches directly as native SwiftUI controls — zero sandboxed HTML forms or flaky overlays.',
      f3Tag: 'Focus & Context',
      f3Title: 'Unfocused Selection Sync & Isolated History',
      f3Desc: "Highlight text in Safari without clicking into the sidebar and it stages instantly. Opening history entries or closed tabs reopens the exact source URL cleanly without ever leaking a previous page's context, while the thinking indicator sits right under your message and vanishes once reply text streams.",
      f4Tag: 'Native Performance',
      f4Title: '120Hz Highlights, Offline KaTeX & Zero Click Lag',
      f4Desc: 'Optimistic non-blocking UI controls respond immediately on click. Transcripts render offline via SHA-256 verified marked + KaTeX + 20 bundled WOFF2 fonts, alongside CSS Custom Highlight API gutter notes that keep Safari scrolling at 120Hz.',
      spKicker: '03 / DECLARATIVE SITE PACKS',
      spTitle: 'Teach Safari how to read any domain with pure JSON.',
      spDesc: 'Instead of shipping brittle community JavaScript extensions, SafaPi uses schema-validated Declarative JSON Site Packs. Bundle custom extractors, exclude noise selectors, define bilingual proactive analysis rules, and attach one-click A2UI quick actions.',
      spPoint1: '<strong>8 built-in packs active out of the box</strong> — GitHub, arXiv & PDF papers, LeetCode, YouTube, Bilibili, Technical Docs, Developer Forums, and Longform News.',
      spPoint2: '<strong>Hot-load your own JSON packs</strong> under <code>~/Library/Application Support/SafariPi/SitePacks/</code> — zero arbitrary JS execution.',
      spPoint3: '<strong>Bilingual A2UI triggers</strong> — pair each site with native English & Chinese SwiftUI card layouts automatically.',
      beKicker: '04 / BYO LOCAL AGENT CLIS',
      beTitle: 'One native frontend. Five local CLI backends.',
      beSub: 'Bring the terminal agent and credentials you already pay for. Every backend supports Shared Read-Only or Fully Isolated config profiles and managed npm --prefix installs.',
      thBackend: 'Backend',
      thProtocol: 'Transport & Isolation',
      thCommand: 'Executable',
      thPermission: 'Permission Model',
      defaultBadge: 'Default',
      permAcp: 'Fail-closed session/request_permission (mcp_safapi_* only)',
      permPi: 'No global extensions, skills, shell, or arbitrary FS write',
      secKicker: '05 / FAIL-CLOSED SECURITY MANIFESTO',
      secTitle: 'Auditable capability boundaries, enforced before execution.',
      secSub: "No silent elevation, no bundled credentials, and no --dangerously-skip-permissions — every tool call passes SafaPi's deterministic whitelist.",
      allowTitle: 'Explicitly Allowed (mcp_safapi_*)',
      allow1: 'Read visible active-tab metadata, text snapshots, and verifiable paragraph citations tied to the active window ID.',
      allow2: 'Attach read-only CSS Custom Highlights and isolated Shadow DOM margin notes without mutating app state.',
      allow3: 'Stream viewport-first Immersive Translation overlays cleanly reversible per tab.',
      allow4: 'Preview and draft structured non-sensitive form fields only after inspecting target inputs.',
      allow5: 'Run completely offline UI rendering using SHA-256 pinned JS/CSS/font bundles.',
      denyTitle: 'Explicitly Refused',
      deny1: 'Never grants shell access, bash execution, arbitrary file writes, or arbitrary JavaScript injection.',
      deny2: 'Never passes --dangerously-skip-permissions or auto-approves unknown ACP tool names.',
      deny3: 'Never auto-submits forms, clicks Send on email/chat, triggers payments, or writes to password/OTP/card inputs.',
      deny4: 'Never modifies your global ~/.pi/agent/settings.json, auth.json, or system npm -g packages.',
      deny5: 'Public v0.9.0 DMG ships strictly ad-hoc signed, plugin-free, and free of any bundled API keys or telemetry.',
      footerLicense: 'MIT Licensed Open Source macOS App',
      footerReleases: 'Releases',
      footerChangelog: 'Changelog',
      footerSecurity: 'Security',
      footerIssues: 'Issues'
    },
    zh: {
      navWhy: '设计理念',
      navShowcase: '实录演示',
      navFeatures: '核心能力',
      navSitePacks: '站点包',
      navBackends: '多后端',
      navSecurity: '安全边界',
      heroEyebrow: 'macOS 14+ 通用二进制 · 原生 SwiftUI · 默认零插件 · MIT 开源',
      heroTitle: '保留 Safari 的原生流畅，<br>补齐真正的 AI 平台能力。',
      heroSub: 'Safari 拥有 Mac 上极低的内存占用、续航表现、钥匙串通行密钥与 iCloud 标签页同步，唯独 AI 能力长期原地踏步。SafaPi 零扩展直接吸附在 Safari 身旁，自由接入你终端里已有的本机 Agent CLI。',
      heroDownload: '下载 macOS DMG (v0.9.0)',
      heroWatch: '观看 90 秒发布演示',
      heroGithub: '访问 GitHub 仓库',
      cmdTabXattr: 'DMG 首次打开解锁',
      cmdTabSource: '源码本地构建',
      copyCmd: '复制',
      copiedCmd: '已复制',
      cmdNoteXattr: '开源版 DMG 采用 ad-hoc 签名，拖入“应用程序”后运行一次即可正常打开。',
      cmdNoteSource: '需要 Xcode / Swift 6 工具链及 Node.js 20+（推荐 22 LTS）。',
      meta1: 'Apple Silicon + Intel 通用包',
      meta2: '无任何 .appex 扩展容器',
      meta3: '支持 5 大本机 Agent CLI',
      meta4: 'Fail-Closed MCP 权限白名单',
      showcaseKicker: '00 / 实录演示',
      showcaseTitle: '真实 Safari 分屏录屏与 Retina 高清截图。',
      showcaseSub: '以下演示视频与五组截图均由 SafaPi v0.9.0 与苹果原生 Safari 实机并排运行录制。',
      videoBarTitle: 'SafaPi v0.9.0 — 90 秒官方发布短片 (720p H.264)',
      shotTabTranslate: '沉浸式翻译',
      shotTabSelection: '选区与 A2UI',
      shotTabVideo: '视频章节',
      shotTabForm: '安全填表草稿',
      shotTabSitepacks: '站点包与设置',
      expandBtn: '查看大图',
      whyKicker: '01 / 为什么做 SAFAPI',
      whyTitle: '为什么我们需要 SafaPi。',
      whySub: '你不应该为了用上靠谱的网页 AI 工作流，就被迫换成一个动辄占用几个 G 内存的 Chromium / Electron 套壳浏览器。',
      p1Title: '守住 Safari 的内存、通行密钥与 iCloud 生态',
      p1Desc: 'Safari 天生拥有最佳能耗、硬件级 Keychain 与 Passkeys 通行密钥、iCloud 标签页与跨设备接力。用 SafaPi，所有原生习惯丝毫不用妥协。',
      p2Title: '今天就把完整多轮 Agent 带进 Safari',
      p2Desc: '苹果在 Safari 上的 AI 进展依然缓慢。SafaPi 直接打通页面语义读取、逐段溯源引用、原位双语翻译与表单草稿，让 Safari 立刻具备现代化 AI 能力。',
      p3Title: '100% 无插件、可深度定制的原生平台',
      p3Desc: '不需要安装任何 .appex 扩展、不需要 App Group 容器、不受商店审核掣肘。完全基于 SwiftUI、Apple Events、辅助功能与受控 DOM 契约驱动。',
      featKicker: '02 / 核心能力升级',
      featTitle: '为 v0.9.0 全面打磨的响应速度、视觉层次与上下文洁净度。',
      featSub: '从并发翻译管道到思考状态的位置调整，每一处交互都在向原生 macOS 软件看齐。',
      f1Tag: '沉浸式翻译',
      f1Title: '纯 Agent CLI 双语对照 / 替换翻译',
      f1Desc: '首屏可视区域优先翻译，3 路预热 ACP 会话池并发提速，全程使用你自己的本机 Agent CLI，无需额外 DeepL 或 Google Translate Key。默认严格跟随当前对话模型，也支持独立切换“最省最快 (Auto)”或指定模型。',
      f2Tag: 'Google A2UI v1.0',
      f2Title: '原生 SwiftUI 交互卡片',
      f2Desc: 'Agent 可直接下发论文精读选项、互动小测验、清单和刷题指导卡，由原生 SwiftUI 控件直接渲染并回传动作，彻底告别脆性的内嵌网页浮窗。',
      f3Tag: '焦点与上下文',
      f3Title: '无焦点选区即同步 + 历史重开严格隔离',
      f3Desc: '在 Safari 里划选文字无需切焦点，立即同步到提问栏；点开历史会话或已关闭标签页时自动重开对应原网页并严格隔离上下文。“正在思考…”直接紧贴在你的消息下方，正文一出立刻消失。',
      f4Tag: '原生性能',
      f4Title: '120Hz 高亮渲染、离线公式与零延迟点击',
      f4Desc: '按钮点击采用乐观即时反馈，消除主线程卡顿。对话流内置经 SHA-256 校验的离线 marked + KaTeX + 20 套字体，配合 CSS Custom Highlight API 边栏批注稳跑 120Hz 滚动。',
      spKicker: '03 / 声明式 JSON 站点包',
      spTitle: '用纯 JSON 教 Safari 读懂任何网站。',
      spDesc: '无需安装不可控的第三方 JS 脚本插件。SafaPi 通过严格 Schema 校验的声明式 JSON Site Packs 定制提取规则、排除噪声区域、注入中英分析策略与 A2UI 快捷按钮。',
      spPoint1: '<strong>开箱内置 8 套高频站点包</strong> — 覆盖 GitHub、arXiv 与 PDF 论文、LeetCode、YouTube、Bilibili、技术文档、开发论坛与深度长文。',
      spPoint2: '<strong>热加载自定义站点包</strong> — 放入 <code>~/Library/Application Support/SafariPi/SitePacks/</code> 即刻生效，绝不执行任意外部 JS。',
      spPoint3: '<strong>中英双语 A2UI 卡片联动</strong> — 为不同语言模式自动匹配最合手的交互式卡片界面。',
      beKicker: '04 / 自带本机 AGENT CLI',
      beTitle: '一个原生前端，自由切换五大本机 CLI。',
      beSub: '直接复用你终端里已有的订阅或模型服务。每个后端都支持独立托管 npm --prefix 安装与只读复用 / 彻底隔离双模式配置。',
      thBackend: '后端',
      thProtocol: '通信与隔离机制',
      thCommand: '可执行命令',
      thPermission: '安全权限边界',
      defaultBadge: '默认',
      permAcp: 'Fail-Closed 权限闸门（仅放行 mcp_safapi_*）',
      permPi: '屏蔽全局扩展、skills、shell 与任意写盘工具',
      secKicker: '05 / FAIL-CLOSED 安全宣言',
      secTitle: '先审定权限边界，再让 Agent 触碰网页。',
      secSub: '绝不静默提权，绝不传递 --dangerously-skip-permissions；每一次工具调用都经过本地白名单严格放行。',
      allowTitle: '明确允许的能力（mcp_safapi_*）',
      allow1: '按需读取绑定窗口 ID 的当前标签页元数据、正文快照与可点击溯源段落引用。',
      allow2: '使用只读 CSS Custom Highlight 与 Shadow DOM 边栏小标画重点，不破坏页面状态。',
      allow3: '在当前视口优先流式叠加可随时还原的双语 / 替换翻译文本。',
      allow4: '仅在结构化探测之后，向非敏感表单字段填写草稿内容并供你审阅。',
      allow5: '全部对话流渲染依托 SHA-256 固化的本地离线包完成，无第三方 CDN 请求。',
      denyTitle: '明确禁止的行为',
      deny1: '绝不向模型暴露本机 shell、终端命令、任意路径写盘或任意 JS 注入能力。',
      deny2: '绝不使用 --dangerously-skip-permissions，绝不放行未登记的未知 ACP 工具。',
      deny3: '绝不自动提交表单、点击发送邮件、触发支付或向密码/验证码/银行卡输入框写入内容。',
      deny4: '绝不改写你的全局 ~/.pi/agent/settings.json、auth.json 或系统级 npm -g 环境。',
      deny5: 'v0.9.0 公开 DMG 严格采用 ad-hoc 签名与无插件打包，不含任何内置 API Key、个人凭证或遥测。',
      footerLicense: 'MIT 开源协议 · macOS 原生应用',
      footerReleases: '版本发布',
      footerChangelog: '更新日志',
      footerSecurity: '安全说明',
      footerIssues: '问题反馈'
    }
  };

  var state = {
    theme: document.documentElement.getAttribute('data-theme') || 'dark',
    lang: 'en',
    cmdMode: 'xattr',
    shotIndex: 0
  };

  function el(id) {
    return document.getElementById(id);
  }

  function applyTheme(theme) {
    state.theme = theme === 'light' ? 'light' : 'dark';
    document.documentElement.setAttribute('data-theme', state.theme);
    try {
      localStorage.setItem(STORAGE_THEME, state.theme);
    } catch (e) {}

    var sun = el('theme-icon-sun');
    var moon = el('theme-icon-moon');
    if (sun && moon) {
      sun.hidden = state.theme === 'light';
      moon.hidden = state.theme === 'dark';
    }
  }

  function applyLanguage(lang) {
    state.lang = lang === 'zh' ? 'zh' : 'en';
    document.documentElement.lang = state.lang === 'zh' ? 'zh-CN' : 'en';
    try {
      localStorage.setItem(STORAGE_LANG, state.lang);
    } catch (e) {}

    var dict = I18N[state.lang];
    document.querySelectorAll('[data-i18n]').forEach(function (node) {
      var key = node.getAttribute('data-i18n');
      if (!Object.prototype.hasOwnProperty.call(dict, key)) return;
      if (node.hasAttribute('data-i18n-html')) {
        node.innerHTML = dict[key];
      } else {
        node.textContent = dict[key];
      }
    });

    var langBtn = el('lang-toggle');
    if (langBtn) {
      langBtn.textContent = state.lang === 'en' ? '中文' : 'EN';
    }

    renderCommandMode(state.cmdMode);
    renderShot(state.shotIndex);
  }

  function renderCommandMode(mode) {
    state.cmdMode = mode === 'source' ? 'source' : 'xattr';
    var entry = COMMANDS[state.cmdMode];
    var dict = I18N[state.lang];

    document.querySelectorAll('.cmd-tab').forEach(function (tab) {
      var active = tab.getAttribute('data-cmd') === state.cmdMode;
      tab.classList.toggle('active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });

    var cmdNode = el('install-cmd');
    var noteNode = el('cmd-note');
    if (cmdNode) cmdNode.textContent = entry.cmd;
    if (noteNode) noteNode.textContent = dict[entry.noteKey];
  }

  function renderShot(index) {
    var safeIndex = ((index % SHOTS.length) + SHOTS.length) % SHOTS.length;
    state.shotIndex = safeIndex;
    var shot = SHOTS[safeIndex];
    var isZh = state.lang === 'zh';

    document.querySelectorAll('.shot-tab').forEach(function (tab, idx) {
      var active = idx === safeIndex;
      tab.classList.toggle('active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });

    var img = el('active-shot-img');
    var title = el('shot-caption-title');
    var desc = el('shot-caption-desc');
    var counter = el('shot-counter');

    if (img) {
      img.src = shot.src;
      img.alt = isZh ? shot.altZh : shot.altEn;
    }
    if (title) title.textContent = isZh ? shot.titleZh : shot.titleEn;
    if (desc) desc.textContent = isZh ? shot.descZh : shot.descEn;
    if (counter) counter.textContent = '0' + (safeIndex + 1) + ' / 0' + SHOTS.length;

    var lb = el('lightbox');
    if (lb && !lb.hidden) {
      syncLightboxContent();
    }
  }

  function syncLightboxContent() {
    var shot = SHOTS[state.shotIndex];
    var isZh = state.lang === 'zh';
    el('lightbox-img').src = shot.src;
    el('lightbox-img').alt = isZh ? shot.altZh : shot.altEn;
    el('lightbox-title').textContent = isZh ? shot.titleZh : shot.titleEn;
    el('lightbox-desc').textContent = isZh ? shot.descZh : shot.descEn;
    el('lightbox-count').textContent = (state.shotIndex + 1) + ' / ' + SHOTS.length;
  }

  function openLightbox() {
    var lb = el('lightbox');
    if (!lb) return;
    syncLightboxContent();
    lb.hidden = false;
    document.body.style.overflow = 'hidden';
  }

  function closeLightbox() {
    var lb = el('lightbox');
    if (!lb || lb.hidden) return;
    lb.hidden = true;
    document.body.style.overflow = '';
  }

  function init() {
    var savedTheme = null;
    var savedLang = null;
    try {
      savedTheme = localStorage.getItem(STORAGE_THEME);
      savedLang = localStorage.getItem(STORAGE_LANG);
    } catch (e) {}

    applyTheme(savedTheme || 'dark');
    applyLanguage(savedLang === 'zh' ? 'zh' : 'en');

    var themeBtn = el('theme-toggle');
    if (themeBtn) {
      themeBtn.addEventListener('click', function () {
        applyTheme(state.theme === 'dark' ? 'light' : 'dark');
      });
    }

    var langBtn = el('lang-toggle');
    if (langBtn) {
      langBtn.addEventListener('click', function () {
        applyLanguage(state.lang === 'en' ? 'zh' : 'en');
      });
    }

    document.querySelectorAll('.cmd-tab').forEach(function (tab) {
      tab.addEventListener('click', function () {
        renderCommandMode(tab.getAttribute('data-cmd'));
      });
    });

    var copyBtn = el('copy-install');
    if (copyBtn) {
      copyBtn.addEventListener('click', function () {
        var text = COMMANDS[state.cmdMode].cmd;
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(text).catch(function () {});
        }
        var clipIcon = el('copy-icon-clip');
        var doneIcon = el('copy-icon-done');
        var label = el('copy-btn-label');
        if (clipIcon) clipIcon.hidden = true;
        if (doneIcon) doneIcon.hidden = false;
        if (label) label.textContent = I18N[state.lang].copiedCmd;
        window.setTimeout(function () {
          if (clipIcon) clipIcon.hidden = false;
          if (doneIcon) doneIcon.hidden = true;
          if (label) label.textContent = I18N[state.lang].copyCmd;
        }, 1600);
      });
    }

    document.querySelectorAll('.shot-tab').forEach(function (tab, idx) {
      tab.addEventListener('click', function () {
        renderShot(idx);
      });
    });

    var shotTrigger = el('shot-trigger');
    var expandBtn = el('expand-shot');
    if (shotTrigger) shotTrigger.addEventListener('click', openLightbox);
    if (expandBtn) expandBtn.addEventListener('click', openLightbox);

    var closeBtn = el('lightbox-close');
    var prevBtn = el('lightbox-prev');
    var nextBtn = el('lightbox-next');
    if (closeBtn) closeBtn.addEventListener('click', closeLightbox);
    if (prevBtn) prevBtn.addEventListener('click', function () { renderShot(state.shotIndex - 1); });
    if (nextBtn) nextBtn.addEventListener('click', function () { renderShot(state.shotIndex + 1); });

    document.querySelectorAll('[data-close-lightbox]').forEach(function (backdrop) {
      backdrop.addEventListener('click', closeLightbox);
    });

    document.addEventListener('keydown', function (event) {
      var lb = el('lightbox');
      if (!lb || lb.hidden) return;
      if (event.key === 'Escape') {
        closeLightbox();
      } else if (event.key === 'ArrowLeft') {
        renderShot(state.shotIndex - 1);
      } else if (event.key === 'ArrowRight') {
        renderShot(state.shotIndex + 1);
      }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
