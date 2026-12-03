(function () {
  'use strict';

  const BACKENDS = {
    agy: { label: 'AGY · gemini-4-neon', model: 'gemini-4-neon', proto: 'ACP + Private MCP' },
    pi: { label: 'Pi', model: 'User Default', proto: 'Isolated Pi RPC' },
    claude: { label: 'Claude Code', model: 'claude-acp', proto: 'ACP + Private MCP' },
    codex: { label: 'Codex', model: 'codex-acp', proto: 'ACP + Private MCP' },
    kimi: { label: 'Kimi CLI', model: 'kimi-acp', proto: 'ACP + Private MCP' },
  };

  const I18N = {
    en: {
      navDemo: 'Interactive Demo',
      navFeatures: 'Capabilities',
      navBackends: 'Backends',
      navBoundaries: 'Safety',
      heroEyebrow: 'macOS 14+ · Native Swift · Plugin-Free by Default',
      heroTitle: 'The browser stays Safari.<br>The intelligence stays yours.',
      heroSub: 'SafaPi docks natively beside Safari without web extensions. Pick a backend you already run—AGY, Pi, Claude Code, Codex, or Kimi CLI—and read repos, papers, docs, and videos with real DOM highlights and verifiable citations.',
      copyCmd: 'Copy',
      copiedCmd: 'Copied',
      heroTryDemo: 'Try Interactive Split View',
      heroReadDocs: 'Security & Isolation',
      tabGithub: 'GitHub Repo',
      tabArxiv: 'arXiv Paper',
      tabVideo: 'Video Lecture',
      toggleHighlightsOn: '✨ Highlights: On',
      toggleHighlightsOff: 'Highlights: Off',
      triggerQuote: 'π Simulate Selection Pill',
      safariReady: 'documentId verified',
      cardReady: 'Snapshot ready',
      sendBtn: 'Send',
      inputPlaceholder: 'Ask about this page…',
      you: 'You',
      copy: 'Copy',
      copied: 'Copied',
      quote: 'Quote',
      collapse: 'Collapse',
      expand: 'Expand',
      userCollapsed: 'Message collapsed',
      assistantCollapsed: 'Response collapsed',
      featuresTitle: "Designed to stay out of the webpage's way.",
      featuresSub: 'Zero browser extensions injected into your sessions. Fast document-space overlays backed by verifiable DOM contracts.',
      b1Tag: 'Runtime & Isolation',
      b1Title: 'System CLI or Managed Isolated Runtime',
      b1Desc: 'Switch between AGY, Pi, Claude Code, Codex, and Kimi CLI from the top bar. Reuse your existing terminal CLI read-only, or one-click install an isolated copy into Application Support/SafariPi/runtimes/ with optional per-backend isolated config profiles.',
      b2Tag: 'Selection',
      b2Title: '120Hz Selection Pill',
      b2Desc: 'Positioned in document coordinates with drag-deferred pointer tracking and multi-line client rects. Scrolls natively with zero jitter and never blocks text underneath.',
      b3Tag: 'Highlights',
      b3Title: 'Read-Only Key Points',
      b3Desc: 'CSS Custom Highlight API + isolated Shadow DOM gutter markers and non-overlapping notes. Never mutates page forms or DOM state.',
      b4Tag: 'Tab Groups',
      b4Title: 'Native Tab Group Scopes',
      b4Desc: 'Detects active Safari Tab Groups via Accessibility. Every group shares an isolated conversation history that travels with you across restarts.',
      b5Tag: 'Transcript',
      b5Title: 'Offline WKWebView + KaTeX + Symmetric Controls',
      b5Desc: 'Local marked + KaTeX + 20 bundled WOFF2 fonts verified by SHA-256. Drag-select seamlessly across turns, jump via the right-edge turn rail, and copy, quote, or collapse both user prompts and assistant replies.',
      backendsTitle: 'Supported Agent CLIs',
      backendsSub: 'Runs locally over stdio/Unix sockets. Bring the subscriptions or API keys you already use in terminal.',
      thBackend: 'Backend',
      thProtocol: 'Protocol',
      thCommand: 'Auto-Detected Binary',
      thNotes: 'Permission Model',
      defaultBadge: 'Default',
      permAcp: 'Strict session/request_permission gate (mcp_safapi_* only)',
      permPi: 'No global extensions, skills, shell, or builtin tools',
      boundTitle: "What SafaPi Doesn't Do",
      boundSub: 'Explicit fail-closed boundaries inspired by minimal developer tools—auditable directly in code.',
      footerLicense: 'MIT Licensed Open Source macOS App',
      footerSecurity: 'Security',
      footerChangelog: 'Changelog',
      manifesto: [
        'NO --dangerously-skip-permissions     All ACP tool calls require explicit mcp_safapi_* authorization.',
        'NO Safari .appex by default             Works natively via Apple Events & Accessibility; zero container prompts.',
        'NO silent config mutation               Never edits ~/.pi/agent/settings.json or ~/.pi/agent/auth.json.',
        'NO shell, file writes, or arbitrary JS  Bound strictly to safari-profile.json allowlisted page operations.',
        'NO auto-submit or tab closing           Fills verified form fields as drafts only; safari_close_temp_tabs refuses.',
      ].join('\n'),
    },
    zh: {
      navDemo: '交互演示',
      navFeatures: '核心能力',
      navBackends: '多后端支持',
      navBoundaries: '安全边界',
      heroEyebrow: 'macOS 14+ · 原生 Swift · 默认无插件',
      heroTitle: '浏览器依然是 Safari。<br>智能大脑由你自由挑选。',
      heroSub: 'SafaPi 无需安装任何 Safari 扩展，原生吸附在浏览器侧边。一键接入你本机已有的 AGY、Pi、Claude Code、Codex 或 Kimi CLI，读仓库、论文、文档与视频，搭配零卡顿划词、只读高亮和可点击原文引用。',
      copyCmd: '复制',
      copiedCmd: '已复制',
      heroTryDemo: '体验分屏交互演示',
      heroReadDocs: '隔离与安全边界',
      tabGithub: 'GitHub 仓库',
      tabArxiv: 'arXiv 论文',
      tabVideo: '视频精读',
      toggleHighlightsOn: '✨ 画重点：已开启',
      toggleHighlightsOff: '画重点：已关闭',
      triggerQuote: 'π 模拟选中文字',
      safariReady: 'documentId 已校验',
      cardReady: '正文已就绪',
      sendBtn: '发送',
      inputPlaceholder: '针对当前页面继续提问…',
      you: '你',
      copy: '复制',
      copied: '已复制',
      quote: '引用',
      collapse: '折叠',
      expand: '展开',
      userCollapsed: '消息已折叠',
      assistantCollapsed: '回答已折叠',
      featuresTitle: '贴合原生阅读体验，绝不打扰网页本身。',
      featuresSub: '不注入扩展、不改写网页表单，用可验证的 DOM 协议提供低延迟高精度的阅读辅助。',
      b1Tag: '运行时与隔离',
      b1Title: '系统 CLI 复用或托管隔离安装，由你决定',
      b1Desc: '支持 AGY、Pi、Claude Code、Codex 与 Kimi CLI。可按后端自由选择复用终端已有 CLI（只读不改全局配置），或一键隔离安装到 SafaPi 私有 runtimes/ 目录，并支持独立凭据与配置目录。',
      b2Tag: '划词',
      b2Title: '120Hz 文档坐标选区浮钮',
      b2Desc: '拖拽结束后再定位，使用文档绝对坐标与多行 clientRects，原生随页面丝滑滚动，绝不遮挡正文文字，自适应深浅色。',
      b3Tag: '高亮',
      b3Title: '纯本地只读重点标注',
      b3Desc: '基于 CSS Custom Highlight API 与隔离 Shadow DOM，边栏编号小徽章 + 防重叠批注气泡，绝不污染原页 DOM 或表单状态。',
      b4Tag: '标签组',
      b4Title: '原生标签页组自动隔离会话',
      b4Desc: '通过辅助功能识别 Safari 原生标签页组，同一组自动共享对话上下文，切换分组或重启 App 无缝恢复对应历史。',
      b5Tag: '对话流',
      b5Title: '离线公式渲染与双向消息控制',
      b5Desc: '内置 marked + KaTeX 与 20 套本地 WOFF2 字体（SHA-256 校验），支持跨消息拖选、右侧轮次快速跳转，以及你我双方消息的复制、引用与折叠。',
      backendsTitle: '支持的后端 CLI',
      backendsSub: '纯本地 stdio / 私有 Unix socket 通信，直接复用你终端里配置好的订阅与模型凭据。',
      thBackend: '后端',
      thProtocol: '协议',
      thCommand: '自动探测命令',
      thNotes: '权限隔离模型',
      defaultBadge: '默认',
      permAcp: '严格 session/request_permission 白名单（仅放行 mcp_safapi_*）',
      permPi: '禁用全局扩展、Skills、Shell 与内置文件工具',
      boundTitle: 'SafaPi 明确不做的事',
      boundSub: '写进协议层的 fail-closed 边界——没有营销黑箱，代码直接可审计。',
      footerLicense: 'MIT 协议开源 macOS 应用',
      footerSecurity: '安全说明',
      footerChangelog: '更新日志',
      manifesto: [
        'NO --dangerously-skip-permissions     所有 ACP 工具调用强制经过 mcp_safapi_* 权限闸门。',
        'NO Safari .appex by default             默认无插件模式，依靠原生 Apple Events 与辅助功能运行。',
        'NO silent config mutation               绝不改写 ~/.pi/agent/settings.json 或 ~/.pi/agent/auth.json。',
        'NO shell, file writes, or arbitrary JS  严格锁定在 safari-profile.json 审计白名单工具内。',
        'NO auto-submit or tab closing           表单仅填草稿不发送；safari_close_temp_tabs 始终明确拒绝。',
      ].join('\n'),
    },
  };

  const PAGES = {
    github: {
      url: 'github.com/apple/swift-collections',
      siteType: { en: 'Code Repo', zh: '代码仓库' },
      title: 'apple/swift-collections',
      meta: { en: 'Swift · Data Structures · README loaded in 0ms', zh: 'Swift · 开源数据结构库 · 页面加载已完成' },
      blocks: [
        {
          text: {
            en: 'Swift Collections provides production-grade Deque, OrderedSet, and Heap implementations backed by contiguous ring buffers for predictable cache locality.',
            zh: 'Swift Collections 提供工业级的 Deque、OrderedSet 与 Heap 等数据结构实现，底层采用连续环形缓冲区以获得稳定的缓存局部性。',
          },
          hl: { en: 'contiguous ring buffers for predictable cache locality', zh: '连续环形缓冲区以获得稳定的缓存局部性' },
          note: { en: 'Key: O(1) amortized prepend/append without Array shift penalties.', zh: '📌 重点：头尾插入均摊 O(1)，避免 Array 左移全体元素。' },
        },
        {
          text: {
            en: 'Caution: OrderedSet preserves insertion order alongside hash lookup, so mutating an element hash invalidates internal bucket invariants.',
            zh: '注意：OrderedSet 同时维护插入顺序与哈希索引，切勿在插入后就地破坏元素的哈希等价性。',
          },
          hl: { en: 'mutating an element hash invalidates internal bucket invariants', zh: '切勿在插入后就地破坏元素的哈希等价性' },
          note: { en: '⚠️ Caution: treat stored keys as value semantics or immutable IDs.', zh: '⚠️ 避坑：存放自定义类型时请保证 Hashable 与 Equatable 一致且不可变。' },
        },
      ],
      quoteSample: { en: 'Deque implementations backed by contiguous ring buffers', zh: '底层采用连续环形缓冲区以获得稳定的缓存局部性' },
      quoteAnswer: {
        en: '🔍 Deque wraps around a single contiguous buffer with head/tail indices, giving random access AND O(1) push/pop on both ends.',
        zh: '🔍 `Deque` 通过头尾双索引在同一块连续内存里回绕读写，既保留近似 `Array` 的随机下标性能，又实现两端 O(1) 入队出队。',
      },
      intro: {
        en: '📌 `swift-collections` fills Swift stdlib gaps like `Deque`, `OrderedSet`, and `OrderedDictionary`. 🚀 Start with `Deque` if you hit O(n) latency from `Array.removeFirst()`.',
        zh: '📌 `swift-collections` 补齐了 Swift 标准库缺少的 `Deque`、`OrderedSet` 等高效容器。🚀 如果你正在用 `Array.removeFirst()` 遇到性能瓶颈，直接看 `Deque` 模块即可。',
      },
      actions: [
        { label: { en: 'Compare Deque vs Array', zh: '对比 Deque 与 Array' }, prompt: { en: 'When should I replace Array with Deque?', zh: '什么场景下值得把 Array 换成 Deque？' } },
        { label: { en: 'OrderedSet Gotchas', zh: '排查 OrderedSet 误区' }, prompt: { en: 'What are the memory overhead tradeoffs of OrderedSet?', zh: 'OrderedSet 相比普通 Set 的内存开销如何？' } },
      ],
    },
    arxiv: {
      url: 'arxiv.org/abs/2501.04210',
      siteType: { en: 'Paper', zh: '论文精读' },
      title: 'FineSplat: Fine Patches, Local Groups, Detailed Splats',
      meta: { en: 'cs.CV · 3D Gaussian Splatting · 2025', zh: 'cs.CV · 3D 高斯泼溅 · 2025' },
      blocks: [
        {
          text: {
            en: 'We replace isotropic global densification with local patch-level primitive grouping, preserving sharp geometric edges at 224×224 training resolution.',
            zh: '我们用局部 Patch 级基元分组替代全局各向同性加密策略，在 224×224 训练分辨率下依然能保留清晰的高频几何边缘。',
          },
          hl: { en: 'local patch-level primitive grouping', zh: '局部 Patch 级基元分组' },
          note: { en: '💡 Intuition: constrains splitting inside local surface patches.', zh: '💡 核心直觉：只在局部表面块内分组细化，减少浮雾与拖影。' },
        },
        {
          text: {
            en: 'During evaluation, eval_prune retains top-k Gaussians per viewpoint and cuts VRAM usage by 38% without degrading PSNR on DL3DV.',
            zh: '评估阶段通过 eval_prune 按视角保留 top-k 高斯基元，在 DL3DV 数据集上显存下降 38% 且 PSNR 几乎无损。',
          },
          hl: { en: 'eval_prune retains top-k Gaussians per viewpoint', zh: 'eval_prune 按视角保留 top-k 高斯基元' },
          note: { en: '✅ Takeaway: tunable runtime knob between speed and fidelity.', zh: '✅ 结论：eval_prune 是推理时平衡显存与清晰度的关键旋钮。' },
        },
      ],
      quoteSample: { en: 'eval_prune retains top-k Gaussians per viewpoint and cuts VRAM usage by 38%', zh: 'eval_prune 按视角保留 top-k 高斯基元，在 DL3DV 数据集上显存下降 38%' },
      quoteAnswer: {
        en: '💡 Keeping top-k Gaussians per frustum avoids shading low-contribution splats while preserving thin structures.',
        zh: '💡 按视锥视角筛选 top-k 能跳过低贡献高斯计算，在省下近四成显存的同时保住细小几何细节。',
      },
      intro: {
        en: '📄 FineSplat targets blurry edges in Gaussian Splatting by grouping primitives per local patch. 💡 Its `eval_prune` knob trims per-view top-k splats to save 38% VRAM.',
        zh: '📄 FineSplat 用局部 Patch 分组解决传统高斯泼溅边缘模糊问题。💡 评估时的 `eval_prune` 能按视角留 top-k，在 DL3DV 上省掉 38% 显存。',
      },
      actions: [
        { label: { en: 'Check Resolution Support', zh: '能改高分辨率吗' }, prompt: { en: 'Does it support higher resolution inference?', zh: '它支持改成更高分辨率推理吗？' } },
        { label: { en: 'Compare 3DGS Baselines', zh: '对比原版 3DGS' }, prompt: { en: 'How does patch grouping compare to vanilla 3DGS?', zh: '局部 Patch 分组和原版 3DGS 加密机制区别在哪？' } },
      ],
    },
    video: {
      url: 'www.bilibili.com/video/BV1xx411c7mD',
      siteType: { en: 'Video Lecture', zh: '视频伴读' },
      title: 'How Backpropagation Through Time Works Visually',
      meta: { en: '04:12 / 14:30 · Local AI Danmaku Active', zh: '04:12 / 14:30 · 本地 AI 弹幕已就绪' },
      blocks: [
        {
          text: {
            en: '[04:08 Subtitle] Unrolling an RNN across time steps turns shared weight reuse into a chain-rule product of Jacobians.',
            zh: '[04:08 字幕] 把 RNN 按时间步展开后，同一组权重矩阵的重复使用就会在反向传播里变成一连串雅可比矩阵连乘。',
          },
          hl: { en: 'chain-rule product of Jacobians', zh: '一连串雅可比矩阵连乘' },
          note: { en: '🔍 Danmaku @ 04:10: Repeated multiplication < 1 vanishes fast!', zh: '🔍 弹幕提示 @ 04:10：特征值小于 1 连续乘下去，梯度就会指数级消失。' },
        },
        {
          text: {
            en: '[04:22 Subtitle] Notice that gating paths add an additive gradient highway, which is why LSTM cells remember longer gaps.',
            zh: '[04:22 字幕] 门控结构引入了一跳加法通路，让梯度不必每次都硬乘权重矩阵，这就是 LSTM 记忆更长的根本原因。',
          },
          hl: { en: 'additive gradient highway', zh: '一跳加法通路' },
          note: { en: '💡 Key concept: addition distributes gradient cleanly (= 1).', zh: '💡 核心概念：加法在求导时导数为 1，直接绕开了连乘衰减。' },
        },
      ],
      quoteSample: { en: 'gating paths add an additive gradient highway', zh: '门控结构引入了一跳加法通路' },
      quoteAnswer: {
        en: '🎬 Think of an additive carry track: multiplying by 1 across steps lets gradient signals travel backwards cleanly without vanishing.',
        zh: '🎬 加法通路就像梯度“高速直通车”，细胞状态近似以系数 1 传递梯度，大幅缓解了远距离梯度消失。',
      },
      intro: {
        en: '🎬 Up to 04:12, the lecture derives why unrolling an RNN creates vanishing gradients via repeated matrix products — without spoiling upcoming gate tricks.',
        zh: '🎬 播到 04:12 为止，主讲人刚刚用时间步展开讲清楚梯度为什么会越乘越小；📌 后面门控加法通路很快会接上这个痛点。',
      },
      actions: [
        { label: { en: 'Replay Local Danmaku', zh: '解释刚才那句' }, prompt: { en: 'Why does chain-rule product shrink gradients?', zh: '为什么雅可比连乘会导致梯度消失？' } },
        { label: { en: 'Additive vs Multiply', zh: '对比加法与乘法' }, prompt: { en: 'Why is an additive path better than multiplicative recurrence?', zh: '加法通路相比纯乘法递推好在哪里？' } },
      ],
    },
  };

  let lang = localStorage.getItem('safapi.site.lang') || (navigator.language?.startsWith('zh') ? 'zh' : 'en');
  let theme = localStorage.getItem('safapi.site.theme') || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
  let currentPage = 'github';
  let currentBackend = 'agy';
  let highlightsOn = true;
  let stagedQuote = null;
  let chatHistory = [];

  const $ = id => document.getElementById(id);

  function applyTheme() {
    document.documentElement.setAttribute('data-theme', theme);
    $('theme-toggle').textContent = theme === 'dark' ? '☀' : '☾';
    localStorage.setItem('safapi.site.theme', theme);
  }

  function t(key) {
    return I18N[lang][key] || I18N.en[key] || key;
  }

  function applyStaticI18n() {
    document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en';
    document.querySelectorAll('[data-i18n]').forEach(el => {
      const key = el.getAttribute('data-i18n');
      if (key === 'heroTitle') el.innerHTML = t(key);
      else el.textContent = t(key);
    });
    $('lang-toggle').textContent = lang === 'zh' ? 'EN' : '中文';
    $('demo-input').placeholder = t('inputPlaceholder');
    $('manifesto-text').textContent = t('manifesto');
    const hlBtn = $('toggle-highlights');
    hlBtn.textContent = highlightsOn ? t('toggleHighlightsOn') : t('toggleHighlightsOff');
    hlBtn.classList.toggle('active', highlightsOn);
    localStorage.setItem('safapi.site.lang', lang);
  }

  function seedChatForPage(pageKey) {
    const p = PAGES[pageKey];
    chatHistory = [
      { id: 'm1', role: 'assistant', text: p.intro[lang], collapsed: false },
    ];
    stagedQuote = null;
    renderStagedQuote();
  }

  function renderSafariPage() {
    const p = PAGES[currentPage];
    $('safari-url').textContent = p.url;
    $('card-site-type').textContent = p.siteType[lang];
    $('card-page-title').textContent = p.title;
    $('card-status').textContent = t('cardReady');

    const body = $('safari-page-content');
    body.classList.toggle('highlights-on', highlightsOn);
    body.replaceChildren();

    const head = document.createElement('div');
    head.className = 'mock-page-header';
    const h3 = document.createElement('h3');
    h3.textContent = p.title;
    const meta = document.createElement('div');
    meta.className = 'mock-meta';
    meta.textContent = p.meta[lang];
    head.append(h3, meta);
    body.append(head);

    p.blocks.forEach((b, idx) => {
      const wrap = document.createElement('div');
      wrap.className = 'mock-block';

      const para = document.createElement('p');
      const full = b.text[lang];
      const hl = b.hl[lang];
      const pos = full.indexOf(hl);
      if (pos >= 0) {
        para.append(document.createTextNode(full.slice(0, pos)));
        const mark = document.createElement('span');
        mark.className = 'mock-hl';
        mark.textContent = hl;
        mark.title = lang === 'zh' ? '点击引用到 SafaPi' : 'Click to quote into SafaPi';
        mark.addEventListener('click', () => attachQuoteAndRespond(hl, idx === 0 ? p.quoteAnswer[lang] : b.note[lang]));
        para.append(mark);
        para.append(document.createTextNode(full.slice(pos + hl.length)));
      } else {
        para.textContent = full;
      }

      const note = document.createElement('div');
      note.className = 'mock-note';
      note.textContent = b.note[lang];

      wrap.append(para, note);
      body.append(wrap);
    });

    const pill = document.createElement('button');
    pill.type = 'button';
    pill.className = 'mock-selection-pill';
    pill.textContent = lang === 'zh' ? 'π 加入 SafaPi' : 'π Add to SafaPi';
    pill.addEventListener('click', () => {
      attachQuoteAndRespond(p.quoteSample[lang], p.quoteAnswer[lang]);
    });
    body.append(pill);
  }

  function renderQuickActions() {
    const p = PAGES[currentPage];
    const bar = $('quick-actions');
    bar.replaceChildren();
    p.actions.forEach(a => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'qa-pill';
      btn.textContent = a.label[lang];
      btn.addEventListener('click', () => submitUserMessage(a.prompt[lang]));
      bar.append(btn);
    });
  }

  function renderStagedQuote() {
    const wrap = $('staged-quote');
    if (!stagedQuote) {
      wrap.hidden = true;
      return;
    }
    wrap.hidden = false;
    $('staged-quote-text').textContent = (lang === 'zh' ? '选区：' : 'Quote: ') + stagedQuote;
  }

  function renderChat() {
    const b = BACKENDS[currentBackend];
    $('protocol-tag').textContent = b.proto;
    const scroller = $('chat-scroll');
    scroller.replaceChildren();

    chatHistory.forEach(entry => {
      const art = document.createElement('article');
      art.className = 'msg ' + entry.role;

      const head = document.createElement('div');
      head.className = 'msg-head';

      const author = document.createElement('span');
      author.className = 'msg-author';
      author.textContent = entry.role === 'user' ? t('you') : 'SafaPi';
      head.append(author);

      if (entry.role === 'assistant') {
        const model = document.createElement('span');
        model.className = 'msg-model';
        model.textContent = b.model;
        head.append(model);
      }

      const spacer = document.createElement('span');
      spacer.className = 'msg-spacer';
      head.append(spacer);

      const actions = document.createElement('div');
      actions.className = 'msg-actions';

      const copyBtn = document.createElement('button');
      copyBtn.type = 'button';
      copyBtn.className = 'msg-action-btn';
      copyBtn.textContent = t('copy');
      copyBtn.addEventListener('click', () => {
        navigator.clipboard?.writeText(entry.text).catch(() => {});
        copyBtn.textContent = t('copied');
        setTimeout(() => { copyBtn.textContent = t('copy'); }, 1200);
      });

      const quoteBtn = document.createElement('button');
      quoteBtn.type = 'button';
      quoteBtn.className = 'msg-action-btn';
      quoteBtn.textContent = t('quote');
      quoteBtn.addEventListener('click', () => {
        stagedQuote = entry.text.slice(0, 72);
        renderStagedQuote();
        $('demo-input').focus();
      });

      const colBtn = document.createElement('button');
      colBtn.type = 'button';
      colBtn.className = 'msg-action-btn';
      colBtn.textContent = entry.collapsed ? t('expand') : t('collapse');
      colBtn.addEventListener('click', () => {
        entry.collapsed = !entry.collapsed;
        renderChat();
      });

      actions.append(copyBtn, quoteBtn, colBtn);
      head.append(actions);
      art.append(head);

      if (entry.collapsed) {
        const note = document.createElement('div');
        note.className = 'msg-collapsed';
        note.textContent = entry.role === 'user' ? t('userCollapsed') : t('assistantCollapsed');
        art.append(note);
      } else {
        if (entry.quote) {
          const chip = document.createElement('div');
          chip.className = 'msg-quote-chip';
          chip.textContent = entry.quote;
          art.append(chip);
        }
        const body = document.createElement('div');
        body.textContent = entry.text;
        art.append(body);
      }
      scroller.append(art);
    });
    scroller.scrollTop = scroller.scrollHeight;
  }

  function attachQuoteAndRespond(quoteText, replyText) {
    stagedQuote = quoteText;
    renderStagedQuote();
    chatHistory.push({
      id: 'u-' + Date.now(),
      role: 'user',
      quote: quoteText,
      text: lang === 'zh' ? '展开解释一下这一段？' : 'Can you unpack this part?',
      collapsed: false,
    });
    stagedQuote = null;
    renderStagedQuote();
    chatHistory.push({
      id: 'a-' + Date.now(),
      role: 'assistant',
      text: replyText,
      collapsed: false,
    });
    renderChat();
  }

  function submitUserMessage(text) {
    const clean = text.trim();
    if (!clean) return;
    const p = PAGES[currentPage];
    const usedQuote = stagedQuote;
    stagedQuote = null;
    renderStagedQuote();
    chatHistory.push({ id: 'u-' + Date.now(), role: 'user', quote: usedQuote, text: clean, collapsed: false });
    const answer = usedQuote
      ? p.quoteAnswer[lang]
      : (lang === 'zh'
        ? `✅ 已结合 [${BACKENDS[currentBackend].label}] 核验当前 Safari 页面（documentId 有效）：${p.quoteAnswer.zh}`
        : `✅ Checked current Safari document via ${BACKENDS[currentBackend].label}: ${p.quoteAnswer.en}`);
    chatHistory.push({ id: 'a-' + Date.now(), role: 'assistant', text: answer, collapsed: false });
    renderChat();
  }

  // Event bindings
  $('theme-toggle').addEventListener('click', () => {
    theme = theme === 'dark' ? 'light' : 'dark';
    applyTheme();
  });

  $('lang-toggle').addEventListener('click', () => {
    lang = lang === 'zh' ? 'en' : 'zh';
    applyStaticI18n();
    seedChatForPage(currentPage);
    renderSafariPage();
    renderQuickActions();
    renderChat();
  });

  $('copy-install').addEventListener('click', () => {
    navigator.clipboard?.writeText($('install-cmd').textContent).catch(() => {});
    $('copy-install').textContent = t('copiedCmd');
    setTimeout(() => { $('copy-install').textContent = t('copyCmd'); }, 1400);
  });

  document.querySelectorAll('.seg-btn[data-page]').forEach(btn => {
    btn.addEventListener('click', () => {
      document.querySelectorAll('.seg-btn[data-page]').forEach(b => b.classList.remove('active'));
      btn.classList.add('active');
      currentPage = btn.getAttribute('data-page');
      seedChatForPage(currentPage);
      renderSafariPage();
      renderQuickActions();
      renderChat();
    });
  });

  $('toggle-highlights').addEventListener('click', () => {
    highlightsOn = !highlightsOn;
    applyStaticI18n();
    renderSafariPage();
  });

  $('trigger-selection').addEventListener('click', () => {
    const p = PAGES[currentPage];
    attachQuoteAndRespond(p.quoteSample[lang], p.quoteAnswer[lang]);
  });

  $('backend-select').addEventListener('change', e => {
    currentBackend = e.target.value;
    renderChat();
  });

  $('clear-quote').addEventListener('click', () => {
    stagedQuote = null;
    renderStagedQuote();
  });

  $('demo-send').addEventListener('click', () => {
    const input = $('demo-input');
    submitUserMessage(input.value);
    input.value = '';
  });

  $('demo-input').addEventListener('keydown', e => {
    if (e.key === 'Enter') {
      e.preventDefault();
      $('demo-send').click();
    }
  });

  // Boot
  applyTheme();
  applyStaticI18n();
  seedChatForPage(currentPage);
  renderSafariPage();
  renderQuickActions();
  renderChat();
})();
