<p align="center">
  <img src="website/icon-256.png" width="96" height="96" alt="SafaPi">
</p>

<h1 align="center">SafaPi</h1>

<p align="center">
  <strong>保留 Safari 的原生流畅，补齐真正的 AI 平台能力。</strong><br>
  零扩展贴合 macOS Safari 的原生 SwiftUI 侧栏工作区——纯 Agent CLI 沉浸式翻译、原生 Google A2UI 卡片、声明式 JSON 站点包，自由连接你终端里已有的五大本机 Agent。
</p>

<p align="center">
  <a href="https://github.com/dull-bird/safapi/releases/download/v0.12.2/SafaPi-0.12.2-universal.dmg"><strong>下载 macOS 通用版 DMG (v0.12.2)</strong></a> ·
  <a href="https://dull-bird.github.io/safapi/">官网主页</a> ·
  <a href="README.md">English</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="SECURITY.md">安全边界</a>
</p>

---

## 为什么做 SafaPi

1. **守住 Safari 不可替代的原生底座**：Safari 在 Mac 上拥有极佳的内存控制与续航表现，并深度打通硬件级 Keychain、Passkeys 通行密钥、iCloud 标签页与接力。你不该为了用上网页 AI，被迫切换到动辄几个 G 的 Chromium / Electron 浏览器。
2. **现在就补上苹果缺失的 Safari AI 体验**：苹果官方在 Safari 上的 AI 能力长期几乎原地踏步。SafaPi 在保留 WebKit 极速渲染的同时，提供多轮上下文阅读、划词免切换直同步、可点击段落溯源、沉浸式翻译与安全的表单草稿辅助。
3. **100% 零插件的开源原生平台**：默认不包含任何 `.appex` 浏览器扩展、不申请 App Group 容器、不受扩展商店审核周期限制。纯靠原生 SwiftUI、macOS 辅助功能、Apple Events 与可审计 DOM 契约稳健工作。

---

## 实机截图与五大高频用法

<table>
  <thead>
    <tr>
      <th align="left" width="34%">功能与使用方式</th>
      <th align="left" width="66%">实机截图</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td valign="top">
        <strong>1. 纯 Agent CLI 沉浸式翻译</strong><br><br>
        首屏可视区优先，由 3 路预热 ACP 会话池并发翻译，全程仅调用你本机的 Agent CLI（零 DeepL / Google 额外密钥），默认跟随当前聊天模型，也可切换快速/省钱模型或一键还原。<br><br>
        <em>使用方式：</em>点开侧栏右上角<strong>翻译</strong>菜单，选择<strong>双语对照翻译</strong>或<strong>直接替换原文</strong>。
      </td>
      <td valign="top">
        <img src="website/media/shot-immersive-translate.jpg" width="100%" alt="SafaPi v0.9.0 贴合 Safari 的纯 Agent 沉浸式双语翻译实录">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>2. 无焦点划词同步 &amp; 主动式原生交互卡片</strong><br><br>
        在 Safari 中拖选正文无需切回侧栏焦点即自动同步。你只需自然说出“考考我”“帮我对比方案”或“起草回复”，无需了解任何技术名词，Agent 就会主动用原生 SwiftUI 渲染点选卡片（底层由 Google A2UI v1.0 驱动，零 HTML 与脚本注入）。<br><br>
        <em>使用方式：</em>在网页拖选文本直接提需求，或一键点击输入框上方的<strong>精读笔记卡</strong>等站点包按钮即可。
      </td>
      <td valign="top">
        <img src="website/media/shot-selection-a2ui.jpg" width="100%" alt="无焦点网页划词即时同步与 Google A2UI 原生学习卡片">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>3. YouTube / B 站视频章节与纯本地弹幕</strong><br><br>
        自动梳理可点击跳转的时间轴章节、读取原文字幕，并在播放器上叠加仅本机可见的 Shadow DOM 弹幕。<br><br>
        <em>使用方式：</em>打开 YouTube 或 Bilibili 视频，点击视频章节或弹幕快捷指令，点击返回结果中的时间点即可直接跳转播放进度。
      </td>
      <td valign="top">
        <img src="website/media/shot-youtube-chapters.jpg" width="100%" alt="YouTube / B 站时间轴章节要点与本机只读 AI 弹幕">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>4. 结构化安全填表草稿</strong><br><br>
        先读取可见输入字段与已有值再写入草稿供人工核对，绝不自动点击提交/发送、绝不触碰支付、密码、验证码或敏感字段。<br><br>
        <em>使用方式：</em>在表单页面描述你想填写的内容，待侧栏写入草稿并在 Safari 页面确认无误后手动提交。
      </td>
      <td valign="top">
        <img src="website/media/shot-form-draft.jpg" width="100%" alt="安全结构化表单草稿填写，绝不自动提交">
      </td>
    </tr>
    <tr>
      <td valign="top">
        <strong>5. 声明式 JSON 站点包与双层隔离设置</strong><br><br>
        内置 8 套站点包开箱生效，支持自定义扩展包、各后端独立 CLI 运行源与配置隔离，以及简体中文 / English 实时切换。<br><br>
        <em>使用方式：</em>点击侧栏设置按钮（齿轮图标），查看 <code>~/Library/Application Support/SafariPi/SitePacks/</code> 站点包、切换 CLI 来源或实时修改界面语言。
      </td>
      <td valign="top">
        <img src="website/media/shot-site-packs.jpg" width="100%" alt="声明式 JSON 站点包（8/8 生效）与原生设置界面">
      </td>
    </tr>
  </tbody>
</table>

---

## Google A2UI v1.0：无需记术语，Agent 主动呈现原生交互卡片

普通用户根本不需要知道什么叫“A2UI”，更不该被迫输入指令术语才能触发卡片。SafaPi 把主动触发策略写进了系统提示词、工具契约和全部 **8 套内置站点包**——只要“点选比打字更省力”，Agent 就会自己判断并用 `safari_a2ui` 在侧栏生成原生 AppKit / SwiftUI 控件（`ChoicePicker`、`CheckBox`、`TextField`、`Slider`、`Tabs`、`Card`、`Button`），全程不执行任何 HTML 或脚本：

- **自然对话即自动触发**：在 Safari 划选段落或打开页面后，只要按平时说话习惯提出*“考考我”*、*“帮我起草一封回复”*、*“对比这几个方案”*或*“整理复习清单”*，助手便会主动弹出单选测验、立场语气确认卡或对比标签页；点选确认后，选择结果会以结构化 JSON 直接回传下一轮对话。
- **站点包快捷入口一键直达**：在 arXiv 论文页点击输入区上方的**精读笔记卡**，或在 LeetCode 题目页点击**刷题教练卡**，一秒勾选拆解重点、网页高亮与防剧透提示粒度。

---

## v0.12.2 核心升级

- **更克制的顶部会话图标条 & 悬停即时标题卡片**：去除标题栏与阅读状态栏重复堆叠的网站 logo，顶部书签条收敛为最多 5 个低饱和度最近会话与已置顶书签（悬停与当前项恢复全彩高亮），并新增零延迟、零跳动的浮层标题预览卡，悬停任意图标即刻显示完整对话标题、域名与时间。
- **兼容 Antigravity (`agy` 1.6.6+) `call_mcp_tool` 调度协议**：修复新版 `agy` 通过 `call_mcp_tool`（`kind: "execute"`, `ServerName: "safapi"`）调用浏览器操控、页面检查、标重点、翻译与搜索工具时被 ACP 权限门禁误拦截的问题，自动解包工具名与参数以显示准确中文状态，同时继续对外部 MCP 服务、未知工具与伪造命令保持 fail-closed 拦截。
- **智能上下文延续与跨标签固定对话**：从已有对话的网页点按钮/链接弹出新标签页，或在同一标签页内顺着点击链接跳页时，自动延续当前上下文（顶部提供一键**「拆为新对话」**随时拆分）；切到无关的已有标签页时正常切换防串台，并可随时点击左上角**「固定对话」**图钉，在多个 Safari 标签页之间带着同一段上下文持续问答。
- **顶部轻量「会话书签条」**：新增单行轻量图标书签条，当前会话展开显示网站图标与短名（含多页共享计数），置顶书签与最近历史会话以清爽的网站小图标常驻手边（悬停查看完整标题与站点）。轻点书签仅切换侧栏对话、不强行抢切 Safari 标签，并同步提供一键**「并入当前页」**与**「切到原网页」**。
- **全界面隐私安全网站 Favicon**：新增按域名本机 `0600` 轻缓存（临时会话模式不写盘）的 `SiteIconStore`，支持页面声明的 HTTPS 光栅图标、安全同站点跳转与高对比度站点首字母兜底（始终不调用第三方图标查询接口、不带 Cookie/Referer、跳过敏感页），并将清晰网站图标覆盖至书签条、对话栏、阅读卡片、历史记录与标签页列表。
- **微信读书网页版（`weread.qq.com`）本地 Vision OCR 与默认整章通读**：零额外系统权限、零扩展，直接调用 macOS 原生 Apple Vision（`VNRecognizeTextRequest`）本地识别 Canvas 书页文字与字级坐标（兼容深色/浅色主题与双栏/竖屏排版，遇跨域受保护插图优雅降级）；在默认「浏览操控」模式下，本章首次提问或点击**「通读本章」**即在当前章节边界内自动扫读整章（上限 20 屏 ≈ 40 页）并精准回到原页，整章常驻本机内存缓存，后续追问、总结与出题秒级响应。
- **Canvas 书页原位标重点与翻页自动清除**：`safari_highlight_page` 与原文引用定位现已支持微信读书 Canvas 书页，按精确句子坐标渲染本机只读荧光笔底色、下划线、左右外侧页边标签与点击批注浮窗，绝不污染微信读书云端划线；翻页、切章或缩放窗口时基于画布像素指纹自动清除过期高亮。
- **标签页绑定工作区与衍生 Tab 自动继承**：在对话栏即可为当前对话绑定本地文件夹（支持在 Finder 中显示、加入最近工作区、移出当前标签页与解绑），并支持跨重启持久化；Agent 打开、`Cmd+Click` 同窗相邻新建或同属原生标签页组的衍生标签页会自动继承该绑定。
- **Fail-Closed 工作区工具与 Pi / ACP 双后端权限门禁**：新增 7 个受控 `workspace_*` 工具，未绑定工作区时本地文件读写与命令行权限严格为零；显式绑定工作区后通过 POSIX `realpath`/`lstat` 严格校验越界与软链接，写改受「浏览操控」门禁保护，移入废纸篓与执行命令始终暂停弹出内联确认卡片。
- **多模态本地文件附件**：支持 `⌘V` 粘贴、拖拽或 `+` 菜单上传图片、视频（时长与 4 帧关键帧抽帧）、音频、PDF 文本与代码/通用文件；工作区内文件原位引用不复制，外部文件私有暂存至 `~/Library/Application Support/SafariPi/attachments/<scopeID>/` 并随作用域删除自动清理。

- **纯 Agent CLI 沉浸式翻译**：首屏可视区优先，由 3 路预热 ACP 会话池并发翻译（`safari_translate_page`），直接由本机 Agent CLI 驱动——**绝不需要** DeepL 或 Google Translate 额外密钥。默认**严格跟随当前聊天模型**（`follow`），并可在翻译菜单与设置里一键改为 **自动（最快/最省）** 或独立指定模型。
- **双档可控权限模式 & 安全网页操控**：输入框左下角和设置页均支持随时在**只读问答**（仅读网页与互动选择）与**浏览操控**（默认，含网页标重点、翻译、滚动、表单草稿及安全控制台点击 `safari_click_element` 与跳转 `safari_navigate_tab`）间切换——同时始终由宿主硬拦截付款、购买、删除、密码及非搜索表单提交。
- **常驻「网页标重点」一键快捷芯片**：在适用的文章、论文或文档页，输入框上方常驻**网页标重点**（标出后同步出现**清除高亮**），一键即可自动检查段落并在网页标出重点与批注。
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

- **绝不**向 ACP 子进程传递 `--dangerously-skip-permissions`。`session/request_permission` 仅放行 `mcp_safapi_*` / `mcp__safapi__*` 与经校验的 `call_mcp_tool`（严格限定 `ServerName: "safapi"` 且在白名单内），且仅在用户显式绑定文件夹后允许受工作区边界约束的读写，同时将命令执行与删除请求统一交由宿主内联确认。
- **未绑定工作区时本地文件系统与命令权限为零**（仅允许只读当前作用域的暂存附件）；即便显式绑定本地文件夹，所有路径仍经 POSIX `realpath`/`lstat` 防穿越与防软链接逃逸校验，移入废纸篓与执行命令始终需内联人工确认，且绝不注入任意 JS。
- **绝不**点击付款/下单/充值/删除/销毁按钮、绝不自动提交非搜索表单或发送邮件、绝不向密码 / 验证码 / 银行卡输入框填值，也不会私自关闭个人标签页。
- **绝不**改写你的全局 `~/.pi/agent/settings.json`、`auth.json` 或系统级 `npm -g` 环境。
- **绝不**在公开 DMG 中携带任何 API Key、登录态、个人凭证或遥测逻辑。

---

## 快速安装

### 方式一：下载通用版 DMG（macOS 14+，兼容 Apple Silicon 与 Intel）

1. 在 [GitHub Releases (v0.12.2)](https://github.com/dull-bird/safapi/releases/tag/v0.12.2) 下载 [**SafaPi-0.12.2-universal.dmg**](https://github.com/dull-bird/safapi/releases/download/v0.12.2/SafaPi-0.12.2-universal.dmg)。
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

---

## 参考与致谢

### 协议、开源参考与设计启发

- [**A2UI (`a2ui-project/a2ui`)**](https://github.com/a2ui-project/a2ui)：Google 开源的声明式 Agent-to-User Interface（`v1.0`）协议规范，SafaPi 侧栏原生 SwiftUI 交互卡片据此构建。
- [**vCaptions / `IndieKKY/bilibili-subtitle`**](https://github.com/IndieKKY/bilibili-subtitle) *（MIT 协议）*：vCaptions 的公开开源前身仓库（参考提交 `2b09b34483c98715eeed1f3d2fb60e85b87e99ac`），启发并适配了 SafaPi 的 B 站元数据 -> 分 P -> 字幕轨道 -> 时间轴读取流程（完整 MIT 声明见 [`Resources/third-party-notices.txt`](Resources/third-party-notices.txt)）。
- [**Agent Client Protocol (`agentclientprotocol/agent-client-protocol`)**](https://github.com/agentclientprotocol/agent-client-protocol) 及适配器（[`claude-agent-acp`](https://github.com/agentclientprotocol/claude-agent-acp)、[`codex-acp`](https://github.com/agentclientprotocol/codex-acp)）：驱动 SafaPi 接入多家本机 CLI 的标准通信协议。
- [**Model Context Protocol (`modelcontextprotocol/modelcontextprotocol`)**](https://github.com/modelcontextprotocol/modelcontextprotocol)：SafaPi `0600` 私有 Unix-socket Safari MCP 服务所遵循的工具调用契约。
- [**Pi (`earendil-works/pi`)**](https://github.com/earendil-works/pi) *（原 `badlogic/pi-mono`）*：通过隔离 RPC 接入的极简本机 Agent 运行时（`@earendil-works/pi-coding-agent`）。
- [**Kimi Code CLI (`MoonshotAI/kimi-code`)**](https://github.com/MoonshotAI/kimi-code)：支持接入的本机 ACP CLI 后端（`@moonshot-ai/kimi-code`）。
- [**沉浸式翻译 (`immersive-translate/immersive-translate`)**](https://github.com/immersive-translate/immersive-translate)：网页段落级双语对照与原地替换翻译交互的体验启发来源（SafaPi 内完全基于纯本机 Agent CLI 独立实现）。

### 内置开源库与测试工具

- [**Marked (`markedjs/marked`)**](https://github.com/markedjs/marked) `18.2.0` *（MIT 协议）*：内置于 `Resources/Markdown/` 的离线 Markdown 词法解析器。
- [**KaTeX (`KaTeX/KaTeX`)**](https://github.com/KaTeX/KaTeX) `0.19.1` *（MIT 协议）*：内置于 `Resources/Markdown/` 的离线公式渲染器与 20 套本地 WOFF2 字体。
- [**jsdom (`jsdom/jsdom`)**](https://github.com/jsdom/jsdom) `26.1.0` *（MIT 协议）*：用于 `Tests/Browser/` 浏览器 DOM 测试的开源运行环境。

完整上游许可声明与内置资源 SHA-256 校验记录请见 [`Resources/third-party-notices.txt`](Resources/third-party-notices.txt) 与 [`Resources/Markdown/README.md`](Resources/Markdown/README.md)。

## 开源协议

[MIT License](LICENSE)
