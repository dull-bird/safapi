# SafaPi

**贴合 macOS Safari 的原生 AI 阅读伴侣侧栏——一个轻量前端，自由连接你本机已有的 Agent / CLI 后端。**

[官网主页](https://dull-bird.github.io/safapi/) · [English](README.md) · [简体中文](README.zh-CN.md) · [更新日志](CHANGELOG.md) · [安全边界](SECURITY.md)

---

## 核心特点

- **默认无插件模式**：基于 Safari 原生 Apple Events 与辅助功能接口工作，默认构建不包含 `.appex` 扩展，不需要 App Group，不向系统注册浏览插件。
- **单前端，多后端切换与双层隔离管理**：顶部栏一键切换 **AGY (Antigravity)**、**Pi**、**Claude Code**、**Codex** 或 **Kimi CLI**，各自独立记忆上次选用的模型与思考档位。每个后端均可独立设置：
  - **程序来源（系统已有 CLI / SafaPi 托管隔离安装 / 手动指定路径）**：既可直接复用终端里已安装的 CLI，也可在设置里一键通过 `npm --prefix` 隔离安装到 `~/Library/Application Support/SafariPi/runtimes/<backend>/`（绝不写入 `npm -g` 全局目录）。
  - **配置与凭据隔离（复用系统登录态只读 vs 完全隔离配置目录）**：既可只读复用终端现有登录态且绝不改写全局配置，也可一键将环境变量重定向至 `~/Library/Application Support/SafariPi/profiles/<backend>/` 实现凭据与缓存彻底隔离。
- **贴合 Safari 的阅读与交互能力**：
  - 自动跟踪当前 Safari 标签页与原生标签页组（同组共享独立会话，切换分组无缝切回历史）。
  - 流畅的网页选区浮钮（`π 加入 SafaPi`）：采用文档坐标与拖拽延迟显示，不卡 120Hz 滚动、不遮挡正文，自适应深浅色。
  - 纯本地只读网页高亮（`画重点`）：基于 CSS Custom Highlight API 与隔离 Shadow DOM，边栏编号小徽章 + 非重叠批注，绝不改写原页表单与数据。
  - 可点击段落溯源引用（`safari_inspect_tab` + `safari_locate`）、纯本地视频 AI 弹幕，以及仅填写草稿、绝不自动提交的填表辅助。
- **离线 Markdown 与公式渲染**：内置本地 `marked` + `KaTeX` + 20 套 WOFF2 字体（SHA-256 校验），支持跨消息拖选、右侧轮次快速跳转条，以及用户与助手消息的双向`复制 / 引用 / 折叠`。

## 支持的后端

| 后端 | 通信协议 | 自动探测命令 | 默认行为 |
| --- | --- | --- | --- |
| **AGY (Antigravity)** *（默认）* | ACP + 私有 Safari MCP | `agy` | 默认 `antigravity/gemini-4-neon` (`high`) |
| **Pi** | 隔离 Pi RPC 运行时 | `pi` | 沿用你本机配置的 Pi 默认模型 |
| **Claude Code** | ACP + 私有 Safari MCP | `claude-code-acp`, `claude-agent-acp` | 使用后端默认配置 |
| **Codex** | ACP + 私有 Safari MCP | `codex-acp` | 使用后端默认配置 |
| **Kimi CLI** | ACP + 私有 Safari MCP | `kimi` | 使用后端默认配置 |

## SafaPi 明确不做的事

- **绝不**向 ACP 子进程传递 `--dangerously-skip-permissions`。所有工具调用必须经过 `session/request_permission` 严格白名单，仅放行 SafaPi 私有的 `safapi` MCP 工具（`mcp_safapi_*` / `mcp__safapi__*`）。
- **绝不**向模型开放 shell、任意本地文件读写或任意 JS 注入能力。
- **绝不**自动提交表单、发送邮件、执行支付或私自关闭用户个人标签页。
- **绝不**修改全局 `~/.pi/agent/settings.json` 或 `~/.pi/agent/auth.json`。

## 环境要求

- macOS 14.0 及以上版本
- Xcode / Swift 6 工具链
- Node.js 20+（推荐 22 LTS）
- 本机 `PATH` 中已安装至少一个受支持的后端 CLI（如 `agy`、`pi`、`claude-code-acp`、`codex-acp`、`kimi`）
- 可选公开搜索能力（`web_search` / `web_read`）：配置环境变量 `EXA_API_KEY` 和/或 `BRAVE_API_KEY`（或自定义 `SAFAPI_SEARCH_HELPER`）

## 快速上手

```bash
git clone https://github.com/dull-bird/safapi.git
cd safapi

# 构建默认无插件版 App (dist/SafaPi.app)
./scripts/build-app.sh

# 安装到 /Applications/SafaPi.app 并启动
python3 scripts/install-app.py
```

首次使用请按 macOS 提示开启以下原生权限：
1. **自动化 → Safari**：允许读取当前标签元数据并执行有界网页读取。
2. **Safari → 设置 → 开发者 → 允许来自 Apple 事件的 JavaScript**：用于网页正文读取、高亮重点与选区浮钮。
3. **辅助功能**：用于窗口分屏吸附、自动调整 Safari 宽度及识别原生标签页组（快捷键 `⌥⇧P` 显示/隐藏侧栏）。

## 开发与验证

```bash
swift test
npm ci --ignore-scripts && npm test
python3 scripts/check-renderer-assets.py
python3 -m unittest discover -s Tests/Packaging -p 'test_*.py'
```

## 开源协议

[MIT License](LICENSE)
