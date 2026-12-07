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
      titleEn: 'Unfocused Selection Sync & Proactive Interactive Cards',
      titleZh: '网页选区无缝同步 + 主动式原生交互卡片',
      descEn: 'Select any passage inside Safari without losing focus and talk naturally — SafaPi proactively renders native SwiftUI quizzes, checklists, and review cards powered by Google A2UI v1.0.',
      descZh: '在 Safari 里划选片段无需切焦点即同步进输入框；自然说出需求即可由 Agent 主动生成原生 SwiftUI 测验、清单与核对卡片。'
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
      navShowcase: 'Showcase',
      navA2UI: 'A2UI',
      navWhy: 'Why SafaPi',
      navFeatures: 'Workflows',
      navSitePacks: 'Site Packs',
      navBackends: 'Backends',
      navSecurity: 'Security',
      heroEyebrow: 'macOS 14+ Universal · Native Swift · Plugin-Free · MIT',
      heroTitle: "Keep Safari's native speed.<br>Give it a real AI platform.",
      heroSub: "Safari is Apple's fastest, lowest-memory browser with Keychain, Passkeys, and iCloud Tabs — yet its AI story barely moved. SafaPi docks beside Safari with zero extensions, connecting the local agent CLIs you already use.",
      heroDownload: 'Download macOS DMG (v0.10.0)',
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
      videoBarTitle: 'SafaPi v0.9.0 — 90s Launch Film (EN / 中文 Audio)',
      shotTabTranslate: 'Immersive Translate',
      shotTabSelection: 'Selection & A2UI',
      shotTabVideo: 'Video Chapters',
      shotTabForm: 'Safe Form Draft',
      shotTabSitepacks: 'Site Packs & Settings',
      expandBtn: 'Inspect Full-Res',
      a2uiKicker: '01 / PROACTIVE NATIVE UI (GOOGLE A2UI v1.0)',
      a2uiTitle: 'Agents proactively build native SwiftUI cards — zero jargon required.',
      a2uiSub: "Everyday users shouldn't have to know protocol names to get rich interactions. SafaPi bakes proactive triggers into system prompts, MCP contracts, and all 8 Site Packs so clicking replaces walls of text automatically.",
      a2uiShotCaption: 'Interactive Study Quiz rendered natively inside SwiftUI from a Safari selection.',
      a2uiStep1Title: 'Just talk naturally — the agent senses when UI beats text',
      a2uiStep1Desc: 'Never type technical keywords like "A2UI". Highlight text and say "Quiz me", "Draft a reply", or "Compare these options" — SafaPi detects interactive intent and spawns native pickers, checklists, or review cards on its own.',
      a2uiStep2Title: 'One-click starter cards via built-in Site Packs',
      a2uiStep2Desc: 'Open an arXiv paper or LeetCode problem and tap quick actions like "Study Card" or "Coach Card" above the composer to configure focus areas, highlights, or spoiler-free hint levels in one click.',
      a2uiStep3Title: 'Powered by Google A2UI v1.0 in SwiftUI — zero HTML/JS',
      a2uiStep3Desc: 'Every radio option, checkbox, slider, and editable draft field renders in native AppKit/SwiftUI views under the open A2UI v1.0 spec; clicking sends structured JSON straight into the next turn without HTML or script injection.',
      whyKicker: '02 / DESIGN THESIS',
      whyTitle: 'Why SafaPi exists.',
      whySub: "You shouldn't have to trade Apple's best-engineered browser for a multi-gigabyte Chromium shell just to get serious AI workflows.",
      p1Title: "Keep Safari's native RAM, Passkeys & iCloud Tabs",
      p1Desc: 'Safari already gives Mac users unmatched battery life, hardware-backed Keychain & Passkeys, Private Relay, and seamless iCloud Tab handoff. SafaPi lets all of that stay untouched.',
      p2Title: "Give Apple's browser real agent intelligence today",
      p2Desc: "Apple's native AI presence in Safari has barely moved. SafaPi pairs WebKit speed with live multi-turn agents that read the exact page, cite paragraphs, translate in place, and draft forms safely.",
      p3Title: 'A plugin-free, customizable native platform',
      p3Desc: 'No .appex Safari extension bundles, no App Group containers, and no store approval lock-in. Driven directly by native SwiftUI, Accessibility, Apple Events, and bounded DOM contracts.',
      featKicker: '03 / WORKFLOWS IN ACTION',
      featTitle: 'Translate, annotate, watch, draft & customize — visually verified.',
      featSub: 'Every major workflow in SafaPi v0.9.0 pairs native macOS ergonomics with direct Agent CLI execution. Click any preview to inspect full resolution.',
      w1Tag: 'Pure Agent CLI Immersive Translate',
      w1Title: 'Viewport-first bilingual & replacement translation with zero extra API keys',
      w1Desc: 'Translates what you are reading first through a 3-worker warm ACP session pool powered directly by your local Agent CLI — zero DeepL or Google Translate accounts needed. Follows your active chat model by default, with one-click Auto (Fastest/Cheapest) or per-model overrides.',
      w1Howto: 'How to use: Open the Translate menu in the sidebar header -> pick Bilingual Translate or Replace Original Text (or click Restore Original anytime).',
      w2Tag: 'Unfocused Selection & Context Isolation',
      w2Title: 'Instant quote sync, isolated history recovery & inline thinking state',
      w2Desc: 'Highlight text in Safari without moving window focus and see it staged right away. Opening history entries or closed tabs reopens the exact source URL cleanly without mixing previous page chats, while "Thinking…" appears beneath your prompt and vanishes when reply text streams.',
      w2Howto: 'How to use: Select text in Safari (or click π Add to SafaPi), press Enter, and click any saved conversation in History to restore its exact tab.',
      w3Tag: 'YouTube & Bilibili Video Companion',
      w3Title: 'Clickable video chapters, caption inspection & local AI danmaku',
      w3Desc: 'Recognizes active lecture playback automatically to build timestamped chapters you can seek with one click, inspect original subtitles, and overlay spoiler-free local Shadow DOM danmaku comments — never posts to any website.',
      w3Howto: 'How to use: Play a YouTube or Bilibili video, then click Chapter Breakdown or ask about any timestamp.',
      w4Tag: 'Safe Structured Form Drafting',
      w4Title: 'Inspects visible fields & fills drafts for human review',
      w4Desc: 'Reads visible labels and input values first via safari_inspect_tab, fills only non-sensitive text boxes matching verified old values, and blocks passwords, OTPs, payments, and submit buttons by design.',
      w4Howto: 'How to use: Paste rough bullet notes and ask SafaPi to draft them into the form on screen before you review and submit manually.',
      w5Tag: 'Native Speed, KaTeX & 120Hz Highlights',
      w5Title: 'Zero click lag, offline SHA-256 KaTeX & CSS Highlights',
      w5Desc: 'Optimistic UI updates keep controls snappy on click. Offline WKWebView renders marked + KaTeX + 20 local WOFF2 fonts with cross-turn selection, paired with CSS Custom Highlight API gutter notes that keep Safari scrolling at 120Hz.',
      w5Howto: 'How to use: Switch permission modes (Ask Only / Browser Control) below the composer, click Highlight Page anytime, or press ⌥⇧P.',
      spKicker: '04 / DECLARATIVE SITE PACKS',
      spTitle: 'Teach Safari how to read any domain with pure JSON.',
      spDesc: 'Instead of shipping brittle community JavaScript extensions, SafaPi uses schema-validated Declarative JSON Site Packs. Bundle custom extractors, exclude noise selectors, define bilingual proactive analysis rules, and attach one-click A2UI quick actions.',
      spPoint1: '<strong>8 built-in packs active out of the box</strong> — GitHub, arXiv & PDF papers, LeetCode, YouTube, Bilibili, Technical Docs, Developer Forums, and Longform News.',
      spPoint2: '<strong>Hot-load your own JSON packs</strong> under <code>~/Library/Application Support/SafariPi/SitePacks/</code> — zero arbitrary JS execution.',
      spPoint3: '<strong>Bilingual A2UI triggers</strong> — pair each site with native English & Chinese SwiftUI card layouts automatically.',
      beKicker: '05 / BYO LOCAL AGENT CLIS',
      beTitle: 'One native frontend. Five local CLI backends.',
      beSub: 'Bring the terminal agent and credentials you already pay for. Every backend supports Shared Read-Only or Fully Isolated config profiles and managed npm --prefix installs.',
      thBackend: 'Backend',
      thProtocol: 'Transport & Isolation',
      thCommand: 'Executable',
      thPermission: 'Permission Model',
      defaultBadge: 'Default',
      permAcp: 'Fail-closed session/request_permission (mcp_safapi_* only)',
      permPi: 'No global extensions, skills, shell, or arbitrary FS write',
      secKicker: '06 / PERMISSION MODES & FAIL-CLOSED SECURITY',
      secTitle: 'Two clear permission modes, enforced fail-closed in host code.',
      secSub: 'Switch between Ask Only and Browser Control right in the composer — payments, deletions, passwords, and submits remain hard-blocked.',
      allowTitle: 'Explicitly Allowed (Mode-Gated)',
      allow1: 'Read visible active-tab metadata, text snapshots, billing/console tables, and verifiable paragraph citations.',
      allow2: 'Attach read-only CSS Custom Highlights via the persistent Highlight Page chip and isolated Shadow DOM notes.',
      allow3: 'Stream viewport-first Immersive Translation overlays cleanly reversible per tab.',
      allow4: 'In Browser Control mode, safely navigate public URLs, scroll SPA containers, fill non-sensitive drafts, and click safe console menus, filters, or pagination.',
      allow5: 'Run completely offline UI rendering using SHA-256 pinned JS/CSS/font bundles.',
      denyTitle: 'Explicitly Refused',
      deny1: 'Zero local filesystem or shell access in unbound chats; bound workspace deletes and commands always require inline confirmation, with no arbitrary JavaScript injection.',
      deny2: 'Never passes --dangerously-skip-permissions or auto-approves unknown ACP tool names.',
      deny3: 'Never clicks payment, purchase, delete, or terminate buttons, never submits non-search forms, and never writes to password/OTP/card fields.',
      deny4: 'Never modifies your global ~/.pi/agent/settings.json, auth.json, or system npm -g packages.',
      deny5: 'Public v0.10.0 DMG ships strictly ad-hoc signed, plugin-free, and free of any bundled API keys or telemetry.',
      footerLicense: 'MIT Licensed Open Source macOS App',
      footerReleases: 'Releases',
      footerChangelog: 'Changelog',
      footerSecurity: 'Security',
      footerCredits: 'Acknowledgments',
      footerIssues: 'Issues'
    },
    zh: {
      navShowcase: '实录演示',
      navA2UI: 'A2UI 卡片',
      navWhy: '设计理念',
      navFeatures: '功能实操',
      navSitePacks: '站点包',
      navBackends: '多后端',
      navSecurity: '安全边界',
      heroEyebrow: 'macOS 14+ 通用二进制 · 原生 SwiftUI · 默认零插件 · MIT 开源',
      heroTitle: '保留 Safari 的原生流畅，<br>补齐真正的 AI 平台能力。',
      heroSub: 'Safari 拥有 Mac 上极低的内存占用、续航表现、钥匙串通行密钥与 iCloud 标签页同步，唯独 AI 能力长期原地踏步。SafaPi 零扩展直接吸附在 Safari 身旁，自由接入你终端里已有的本机 Agent CLI。',
      heroDownload: '下载 macOS DMG (v0.10.0)',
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
      videoBarTitle: 'SafaPi v0.9.0 — 90 秒核心演示（中英双音轨）',
      shotTabTranslate: '沉浸式翻译',
      shotTabSelection: '选区与 A2UI',
      shotTabVideo: '视频章节',
      shotTabForm: '安全填表草稿',
      shotTabSitepacks: '站点包与设置',
      expandBtn: '查看大图',
      a2uiKicker: '01 / 主动式原生交互卡片（GOOGLE A2UI v1.0）',
      a2uiTitle: '不用背术语，Agent 自己判断何时生成原生 SwiftUI 卡片。',
      a2uiSub: '普通用户根本不需要知道什么叫 A2UI。SafaPi 将主动触发策略写进系统提示词、工具契约与 8 套内置站点包——只要点选比打字更省心，交互卡片就会自己出现。',
      a2uiShotCaption: '在 Safari 里划选论文段落并发问后，侧栏直接生成原生 SwiftUI 互动测验卡。',
      a2uiStep1Title: '像平时聊天一样提需求，Agent 主动出卡',
      a2uiStep1Desc: '完全不用对助手说“A2UI”。拖选内容后自然说“考考我”“帮我回这封邮件”“对比这几个方案”，Agent 会识别意图并主动生成单选测验、立场确认或对比卡片。',
      a2uiStep2Title: '内置站点包快捷入口一键直达',
      a2uiStep2Desc: '浏览 arXiv 论文或 LeetCode 题目时，点击输入区上方的“精读笔记卡 / 刷题教练卡”即可一键打开可点选的精读与防剧透提示界面。',
      a2uiStep3Title: 'Google A2UI v1.0 原生引擎驱动，零网页脚本',
      a2uiStep3Desc: '底层基于 Google 开放的声明式 A2UI v1.0 协议，由 AppKit / SwiftUI 渲染真实单选、复选、滑块与输入控件；点击提交自动回传结构化 JSON，零 HTML 与脚本注入。',
      whyKicker: '02 / 为什么做 SAFAPI',
      whyTitle: '为什么我们需要 SafaPi。',
      whySub: '你不应该为了用上靠谱的网页 AI 工作流，就被迫换成一个动辄占用几个 G 内存的 Chromium / Electron 套壳浏览器。',
      p1Title: '守住 Safari 的内存、通行密钥与 iCloud 生态',
      p1Desc: 'Safari 天生拥有极低内存占用、优秀续航、硬件级 Keychain 与 Passkeys 通行密钥、iCloud 标签页与跨设备接力。用 SafaPi，所有原生习惯丝毫不用妥协。',
      p2Title: '今天就把完整多轮 Agent 带进 Safari',
      p2Desc: '苹果在 Safari 上的 AI 进展依然缓慢。SafaPi 直接打通页面语义读取、逐段溯源引用、原位双语翻译与表单草稿，让 Safari 立刻具备现代化 AI 能力。',
      p3Title: '零插件、可深度定制的开源原生平台',
      p3Desc: '不需要安装任何 .appex 扩展、不需要 App Group 容器、不受商店审核掣肘。完全基于 SwiftUI、Apple Events、辅助功能与受控 DOM 契约驱动。',
      featKicker: '03 / 五大实景功能展示与用法',
      featTitle: '翻译、划词、看视频、填草稿、定站点——全都图景可见。',
      featSub: 'SafaPi v0.9.0 将每个高频工作流都落到实机画面与顺滑的原生操作上，点击任意实机截图即可放大查细节。',
      w1Tag: '纯 Agent CLI 沉浸式翻译',
      w1Title: '首屏可视区域优先、零第三方 API 密钥的原位双语 / 替换翻译',
      w1Desc: '通过 3 路预热 ACP 会话池并发翻译你当前盯着的段落，全程直接使用本机 Agent CLI——不需要额外购买 DeepL 或 Google Translate Key。默认跟随当前对话模型，也可在翻译菜单与设置里一键切为 Auto（最快/最省）或独立指定模型。',
      w1Howto: '怎么用：点击侧栏右上角“翻译”菜单 -> 选择“双语对照翻译”或“直接替换原文”（随时可一键“还原原文”）。',
      w2Tag: '无焦点划词同步 & 历史隔离',
      w2Title: '划词免切焦点即同步、历史重开复原原页、思考提示贴身跟随',
      w2Desc: '在 Safari 里划选文字无需点回侧栏即刻进入提问栏；在历史列表或标签页弹窗点击已关闭的旧页面会自动打开原网页，并按标签页 / 标签页组严格隔离上下文。思考状态紧贴在你的消息气泡下方，正文流式输出立即消失。',
      w2Howto: '怎么用：直接在 Safari 拖选段落（或点击“π 加入 SafaPi”浮钮）回车发问；历史列表点击即可无缝回到原网页。',
      w3Tag: 'YouTube & B 站视频伴侣',
      w3Title: '可点击时间轴章节、原文字幕查阅与纯本地 AI 弹幕',
      w3Desc: '自动识别正在播放的教学视频，生成点击即可跳转对应时间点的时间轴章节、检查原文字幕，并在播放器上方叠加仅本机可见的 Shadow DOM 弹幕——绝不向网站发送真实弹幕。',
      w3Howto: '怎么用：播放 YouTube 或 B 站学习视频后，点击时间轴拆解或直接询问任意时间点的内容。',
      w4Tag: '结构化安全填表草稿',
      w4Title: '先探查可见输入框再预填草稿，敏感项与提交按钮全拦截',
      w4Desc: '调用 safari_inspect_tab 读取当前表单标签与旧值，仅向匹配的普通输入栏填入草稿供人工核对，绝不触碰密码、验证码、银行卡以及提交/发送/支付按钮。',
      w4Howto: '怎么用：把零散要点贴进侧栏，让 SafaPi 按当前表单结构预填草稿，你核对无误后再手动提交。',
      w5Tag: '原生极速响应、离线公式与 120Hz 高亮',
      w5Title: '点击零卡顿、离线 SHA-256 数学渲染与 CSS 高亮批注',
      w5Desc: '按钮点击与后端切换全面乐观响应，消除主线程卡顿。对话流内置经 SHA-256 校验的离线 marked + KaTeX + 20 套字体，配合 CSS Custom Highlight API 边栏批注稳跑 120Hz 滚动。',
      w5Howto: '怎么用：输入框左下角随时切换「只读问答 / 浏览操控」权限，适用网页常驻一键“网页标重点 / 清除高亮”，或按 ⌥⇧P 贴边/隐藏。',
      spKicker: '04 / 声明式 JSON 站点包',
      spTitle: '用纯 JSON 教 Safari 读懂任何网站。',
      spDesc: '无需安装不可控的第三方 JS 脚本插件。SafaPi 通过严格 Schema 校验的声明式 JSON Site Packs 定制提取规则、排除噪声区域、注入中英分析策略与 A2UI 快捷按钮。',
      spPoint1: '<strong>开箱内置 8 套高频站点包</strong> — 覆盖 GitHub、arXiv 与 PDF 论文、LeetCode、YouTube、Bilibili、技术文档、开发论坛与深度长文。',
      spPoint2: '<strong>热加载自定义站点包</strong> — 放入 <code>~/Library/Application Support/SafariPi/SitePacks/</code> 即刻生效，绝不执行任意外部 JS。',
      spPoint3: '<strong>中英双语 A2UI 卡片联动</strong> — 为不同语言模式自动匹配最合手的交互式卡片界面。',
      beKicker: '05 / 自带本机 AGENT CLI',
      beTitle: '一个原生前端，自由切换五大本机 CLI。',
      beSub: '直接复用你终端里已有的订阅或模型服务。每个后端都支持独立托管 npm --prefix 安装与只读复用 / 彻底隔离双模式配置。',
      thBackend: '后端',
      thProtocol: '通信与隔离机制',
      thCommand: '可执行命令',
      thPermission: '安全权限边界',
      defaultBadge: '默认',
      permAcp: 'Fail-Closed 权限闸门（仅放行 mcp_safapi_*）',
      permPi: '屏蔽全局扩展、skills、shell 与任意写盘工具',
      secKicker: '06 / 双档权限管理 & FAIL-CLOSED 安全边界',
      secTitle: '双档权限由你随时切换，高风险动作由宿主硬拦截。',
      secSub: '可在「只读问答」与「浏览操控」间一键切换；涉及付款、删号、密码与非搜索提交时一律由宿主层硬拦截。',
      allowTitle: '用户可控的双档能力边界',
      allow1: '按需读取当前标签页正文、控制台与费用账单表格行及可点击溯源段落引用。',
      allow2: '通过输入框上方常驻的「网页标重点 / 清除高亮」快速为当前页叠加只读重点高亮与批注。',
      allow3: '在当前视口优先流式叠加可随时还原的双语 / 替换翻译文本。',
      allow4: '开启「浏览操控」模式后，可执行高亮/翻译、非敏感表单草稿预填、安全跳转网页、滚动内部列表容器与点击控制台菜单/筛选分页。',
      allow5: '全部对话流渲染依托 SHA-256 固化的本地离线包完成，无第三方 CDN 请求。',
      denyTitle: '明确禁止的行为',
      deny1: '未绑定工作区时本地文件与命令权限为零；绑定后删除文件与执行命令始终需内联确认，且绝不注入任意 JS。',
      deny2: '绝不使用 --dangerously-skip-permissions，绝不放行未登记的未知 ACP 工具。',
      deny3: '绝不点击付款/购买/删除/销毁按钮、绝不提交非搜索表单，也绝不向密码/验证码/银行卡输入框填值。',
      deny4: '绝不改写你的全局 ~/.pi/agent/settings.json、auth.json 或系统级 npm -g 环境。',
      deny5: 'v0.10.0 公开 DMG 严格采用 ad-hoc 签名与无插件打包，不含任何内置 API Key、个人凭证或遥测。',
      footerLicense: 'MIT 开源协议 · macOS 原生应用',
      footerReleases: '版本发布',
      footerChangelog: '更新日志',
      footerSecurity: '安全说明',
      footerCredits: '参考与致谢',
      footerIssues: '问题反馈'
    }
  };

  var state = {
    theme: document.documentElement.getAttribute('data-theme') || 'dark',
    lang: 'en',
    cmdMode: 'xattr',
    shotIndex: 0,
    voice: 'en',
    voiceManual: false
  };

  function el(id) {
    return document.getElementById(id);
  }

  function setSvgHidden(node, hide) {
    if (!node) return;
    node.classList.toggle('is-hidden', Boolean(hide));
    if (hide) {
      node.setAttribute('hidden', '');
    } else {
      node.removeAttribute('hidden');
    }
  }

  function applyTheme(theme) {
    state.theme = theme === 'light' ? 'light' : 'dark';
    document.documentElement.setAttribute('data-theme', state.theme);
    try {
      localStorage.setItem(STORAGE_THEME, state.theme);
    } catch (e) {}

    var sun = el('theme-icon-sun');
    var moon = el('theme-icon-moon');
    setSvgHidden(sun, state.theme === 'light');
    setSvgHidden(moon, state.theme === 'dark');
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
    if (!state.voiceManual) {
      applyVideoVoice(state.lang === 'zh' ? 'zh' : 'en', false);
    }
  }

  function hasNativeDualAudioTracks(video) {
    return Boolean(video && video.audioTracks && video.audioTracks.length >= 2);
  }

  function applyVideoVoice(voice, isManual) {
    var targetVoice = voice === 'zh' ? 'zh' : 'en';
    state.voice = targetVoice;
    if (isManual) {
      state.voiceManual = true;
    }

    document.querySelectorAll('.voice-btn[data-voice]').forEach(function (btn) {
      var active = btn.getAttribute('data-voice') === targetVoice;
      btn.classList.toggle('active', active);
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    });

    var video = el('launch-video');
    var zhAudio = el('launch-voice-zh');
    if (!video) return;

    if (video.textTracks && video.textTracks.length > 0) {
      for (var tIdx = 0; tIdx < video.textTracks.length; tIdx += 1) {
        var track = video.textTracks[tIdx];
        var trackLang = (track.language || '').toLowerCase();
        track.mode = trackLang.indexOf(targetVoice) === 0 ? 'showing' : 'disabled';
      }
    }

    if (hasNativeDualAudioTracks(video)) {
      if (zhAudio && !zhAudio.paused) {
        zhAudio.pause();
      }
      video.muted = false;
      var matchedIndex = -1;
      for (var i = 0; i < video.audioTracks.length; i += 1) {
        var langCode = (video.audioTracks[i].language || '').toLowerCase();
        var isZhTrack = langCode.indexOf('zh') === 0 || langCode.indexOf('cmn') === 0;
        var isEnTrack = langCode.indexOf('en') === 0;
        if ((targetVoice === 'zh' && isZhTrack) || (targetVoice === 'en' && isEnTrack)) {
          matchedIndex = i;
          break;
        }
      }
      if (matchedIndex === -1) {
        matchedIndex = targetVoice === 'zh' ? Math.min(1, video.audioTracks.length - 1) : 0;
      }
      for (var j = 0; j < video.audioTracks.length; j += 1) {
        video.audioTracks[j].enabled = j === matchedIndex;
      }
      return;
    }

    if (!zhAudio) return;
    if (targetVoice === 'zh') {
      video.muted = true;
      zhAudio.volume = video.volume;
      zhAudio.playbackRate = video.playbackRate;
      try {
        if (Math.abs((zhAudio.currentTime || 0) - video.currentTime) > 0.18) {
          zhAudio.currentTime = video.currentTime;
        }
      } catch (e) {}
      if (!video.paused && !video.ended) {
        zhAudio.play().catch(function () {});
      }
    } else {
      zhAudio.pause();
      video.muted = false;
    }
  }

  function setupVideoAudioSync() {
    var video = el('launch-video');
    var zhAudio = el('launch-voice-zh');
    if (!video) return;

    function usingFallbackZh() {
      return Boolean(zhAudio && state.voice === 'zh' && !hasNativeDualAudioTracks(video));
    }

    function syncTimeIfReady() {
      if (!zhAudio) return;
      try {
        if (Math.abs((zhAudio.currentTime || 0) - video.currentTime) > 0.18) {
          zhAudio.currentTime = video.currentTime;
        }
      } catch (e) {}
    }

    video.addEventListener('loadedmetadata', function () {
      applyVideoVoice(state.voice, false);
    });

    video.addEventListener('play', function () {
      if (!usingFallbackZh()) return;
      zhAudio.playbackRate = video.playbackRate;
      zhAudio.volume = video.volume;
      syncTimeIfReady();
      zhAudio.play().catch(function () {});
    });

    video.addEventListener('playing', function () {
      if (!usingFallbackZh()) return;
      zhAudio.playbackRate = video.playbackRate;
      syncTimeIfReady();
      if (zhAudio.paused) {
        zhAudio.play().catch(function () {});
      }
    });

    video.addEventListener('pause', function () {
      if (zhAudio && !zhAudio.paused) zhAudio.pause();
    });

    video.addEventListener('waiting', function () {
      if (zhAudio && !zhAudio.paused) zhAudio.pause();
    });

    video.addEventListener('ended', function () {
      if (zhAudio && !zhAudio.paused) zhAudio.pause();
    });

    video.addEventListener('seeking', function () {
      if (!usingFallbackZh()) return;
      syncTimeIfReady();
    });

    video.addEventListener('seeked', function () {
      if (!usingFallbackZh()) return;
      syncTimeIfReady();
      if (!video.paused && zhAudio.paused) {
        zhAudio.play().catch(function () {});
      }
    });

    video.addEventListener('ratechange', function () {
      if (!usingFallbackZh()) return;
      zhAudio.playbackRate = video.playbackRate;
    });

    video.addEventListener('volumechange', function () {
      if (!usingFallbackZh()) return;
      zhAudio.volume = video.volume;
    });

    video.addEventListener('timeupdate', function () {
      if (!usingFallbackZh() || video.paused || zhAudio.paused) return;
      if (Math.abs((zhAudio.currentTime || 0) - video.currentTime) > 0.25) {
        try {
          zhAudio.currentTime = video.currentTime;
        } catch (e) {}
      }
    });

    document.querySelectorAll('.voice-btn[data-voice]').forEach(function (btn) {
      btn.addEventListener('click', function () {
        applyVideoVoice(btn.getAttribute('data-voice'), true);
      });
    });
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

  function openLightbox(optIndex) {
    if (typeof optIndex === 'number' && !Number.isNaN(optIndex)) {
      renderShot(optIndex);
    }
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
    setupVideoAudioSync();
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
        setSvgHidden(clipIcon, true);
        setSvgHidden(doneIcon, false);
        if (label) label.textContent = I18N[state.lang].copiedCmd;
        window.setTimeout(function () {
          setSvgHidden(clipIcon, false);
          setSvgHidden(doneIcon, true);
          if (label) label.textContent = I18N[state.lang].copyCmd;
        }, 1600);
      });
    }

    document.querySelectorAll('.shot-tab').forEach(function (tab, idx) {
      tab.addEventListener('click', function () {
        renderShot(idx);
      });
    });

    document.querySelectorAll('.open-shot-btn').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var idx = parseInt(btn.getAttribute('data-shot-index') || '0', 10);
        openLightbox(idx);
      });
    });

    var shotTrigger = el('shot-trigger');
    var expandBtn = el('expand-shot');
    if (shotTrigger) shotTrigger.addEventListener('click', function () { openLightbox(); });
    if (expandBtn) expandBtn.addEventListener('click', function () { openLightbox(); });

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
