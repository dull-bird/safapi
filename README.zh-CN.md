<p align="center">
  <img src="website/icon-256.png" width="96" height="96" alt="SafaPi">
</p>

<h1 align="center">SafaPi</h1>

<p align="center">
  <strong>保留 Safari 的原生流畅，补齐真正的 AI 平台能力。</strong><br>
  零扩展贴合 macOS Safari 的原生 SwiftUI 侧栏工作区——纯 Agent CLI 沉浸式翻译、原生 Google A2UI 卡片、声明式 JSON 站点包，自由连接你终端里已有的五大本机 Agent。
</p>

<p align="center">
  <a href="https://github.com/dull-bird/safapi/releases/download/v0.9.0/SafaPi-0.9.0-universal.dmg"><strong>下载 macOS 通用版 DMG (v0.9.0)</strong></a> ·
  <a href="https://dull-bird.github.io/safapi/">官网主页</a> ·
  <a href="README.md">English</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="SECURITY.md">安全边界</a>
</p>

<p align="center">
  <img src="website/media/shot-immersive-translate.jpg" width="840" alt="SafaPi v0.9.0 贴合 Safari 的纯 Agent 沉浸式双语翻译实录">
</p>

---

## 为什么做 SafaPi

1. **守住 Safari 不可替代的原生底座**：Safari 在 Mac 上拥有极佳的内存控制与续航表现，并深度打通硬件级 Keychain、Passkeys 通行密钥、iCloud 标签页与接力。你不该为了用上网页 AI，被迫切换到动辄几个 G 的 Chromium / Electron 浏览器。
2. **现在就补上苹果缺失的 Safari AI 体验**：苹果官方在 Safari 上的 AI 能力长期几乎原地踏步。SafaPi 在保留 WebKit 极速渲染的同时，提供多轮上下文阅读、划词免切换直同步、可点击段落溯源、沉浸式翻译与安全的表单草稿辅助。
3. **100% 零插件的开源原生平台**：默认不包含任何 `.appex` 浏览器扩展、不申请 App Group 容器、不受扩展商店审核周期限制。纯靠原生 SwiftUI、macOS 辅助功能、Apple Events 与可审计 DOM 契约稳健工作。

---

## 实机截图

<p align="center">
  <img src="website/media/shot-selection-a2ui.jpg" width="49%" alt="无焦点网页划词即时同步与 Google A2UI 原生学习卡片">
  <img src="website/media/shot-site-packs.jpg" width="49%" alt="声明式 JSON 站点包（8/8 生效）与原生设置界面">
</p>

---

## v0.9.0 核心升级

- **纯 Agent CLI 沉浸式翻译**：首屏可视区优先，由 3 路预热 ACP 会话池并发翻译（`safari_translate_page`），直接由本机 Agent CLI 驱动——**绝不需要** DeepL 或 Google Translate 额外密钥。默认**严格跟随当前聊天模型**（`follow`），并可在翻译菜单与设置里一键改为 **自动（最快/最省）** 或独立指定模型。
- **无焦点划词即时同步 & 历史重开严格隔离**：在 Safari 里划选片段无需点击侧栏，立即同步进输入框；点击历史会话或已关闭标签页时自动在 Safari 复原原网页，且按标签页 / 原生标签页组严格隔离上下文，杜绝旧对话误污染新网页。
- **原生点击零卡顿优化 & 贴身思考提示**：按钮点击与后端切换全面乐观响应，消除主线程卡顿；`Thinking… / 正在思考…` 直接贴紧在你的提问气泡下方显示，回复正文一出立刻自动消失。
- **声明式 JSON 站点包 + Google A2UI v1.0 原生卡片**：内置 8 套通过严格 Schema 校验的 JSON 站点包（GitHub、arXiv / PDF 论文、LeetCode、YouTube、Bilibili、技术文档、开发论坛、深度长文），支持在 `~/Library/Application Support/SafariPi/SitePacks/` 热加载个人站点包，直接驱动 SwiftUI 原生测验卡、精读卡与刷题助手。
- **全链路中英双语切换（`简体中文 / English / 跟随系统`）**：主菜单栏、侧栏、设置页、A2UI 卡片、网页高亮与 AI 弹幕、以及发送给 Agent 后端的每轮语言指令全栈保持一致。
- **离线 Markdown 与公式渲染**：内置经 SHA-256 校验的本地 `marked` + `KaTeX` + 20 套 WOFF2 字体，支持跨气泡拖选、右侧轮次快速导航条及双向`复制 / 引用 / 折叠`。

---

## 支持的五大本机 Agent CLI

直接复用你本机终端已有订阅与登录态。每个后端都支持**系统已有 CLI / SafaPi 托管隔离安装 / 手动指定路径**，以及**复用系统登录态只读 / 彻底隔离配置目录**双层管理：

| 后端 | 通信协议与隔离 | 自动探测命令 | 默认行为 |
| --- | --- | --- | --- |
| **Antigravity (AGY)** *（默认）* | ACP + `0600` 私有 Safari MCP | `agy` (`acp --stdio`) | 默认 `antigravity/gemini-4-neon` (`high`) |
| **Pi** | 隔离 Pi RPC 运行时 | `pi` | 沿用你本机配置的 Pi 默认模型 |
| **Claude Code** | ACP + `0600` 私有 Safari MCP | `claude-code-acp`, `claude-agent-acp` | 使用后端默认配置 |
| **Codex** | ACP + `0600` 私有 Safari MCP | `codex-acp` | 使用后端默认配置 |
| **Kimi CLI** | ACP + `0600` 私有 Safari MCP | `kimi` (`acp`) | 使用后端默认配置 |

---

## Fail-Closed 安全边界（明确不做）

- **绝不**向 ACP 子进程传递 `--dangerously-skip-permissions`。所有工具调用必须经过 `session/request_permission` 严格白名单，仅放行 `mcp_safapi_*` / `mcp__safapi__*`。
- **绝不**向模型开放 shell、终端执行、任意路径写盘或任意 JS 注入能力。
- **绝不**自动提交表单、点击发送邮件、触发支付或向密码 / 验证码 / 银行卡输入框填值，也不会私自关闭个人标签页。
- **绝不**改写你的全局 `~/.pi/agent/settings.json`、`auth.json` 或系统级 `npm -g` 环境。
- **绝不**在公开 DMG 中携带任何 API Key、登录态、个人凭证或遥测逻辑。

---

## 快速安装

### 方式一：下载通用版 DMG（macOS 14+，兼容 Apple Silicon 与 Intel）

1. 在 [GitHub Releases (v0.9.0)](https://github.com/dull-bird/safapi/releases/tag/v0.9.0) 下载 [**SafaPi-0.9.0-universal.dmg**](https://github.com/dull-bird/safapi/releases/download/v0.9.0/SafaPi-0.9.0-universal.dmg)。
2. 将 `SafaPi.app` 拖入`应用程序`（`/Applications`）。
3. 公开开源 DMG 采用纯 **ad-hoc 匿名签名**（未经 Apple 公证），首次打开前请在终端执行一次清除隔离属性即可：

```bash
xattr -cr /Applications/SafaPi.app
```

### 方式二：从源码本地编译

需要 macOS 14.0+、Xcode / Swift 6 工具链与 Node.js 20+（推荐 22 LTS）：

```bash
git clone https://github.com/dull-bird/safapi.git
cd safapi

# 构建默认无插件原生 App (dist/SafaPi.app)
./scripts/build-app.sh

# 安装到 /Applications/SafaPi.app 并启动
python3 scripts/install-app.py
```

### 首次使用权限说明

1. **自动化 → Safari**：允许读取当前标签页元数据与有界页面快照。
2. **Safari → 设置 → 开发者 → 允许来自 Apple 事件的 JavaScript**：用于网页读取、沉浸式翻译、只读高亮与选区浮钮。
3. **辅助功能**：用于分屏吸附、自动调整 Safari 窗口及识别原生标签页组（快捷键 `⌥⇧P` 显示/隐藏侧栏）。

---

## 开发与验证

```bash
swift test
npm ci --ignore-scripts && npm test
node --check website/app.js
python3 scripts/check-renderer-assets.py
python3 -m unittest discover -s Tests/Packaging -p 'test_*.py'
```

## 开源协议

[MIT License](LICENSE)
