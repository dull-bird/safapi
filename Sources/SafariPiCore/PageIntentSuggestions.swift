import Foundation

public struct ChatQuickAction: Identifiable, Equatable, Hashable, Codable, Sendable {
    public enum Source: String, Codable, Sendable {
        case local
        case ai
    }

    public let id: String
    public let label: String
    public let prompt: String
    public let icon: String
    public let requiresClarification: Bool
    public let source: Source
    public let a2uiSurfaceJSON: String?
    public let sitePackID: String?

    public init(
        id: String,
        label: String,
        prompt: String,
        icon: String = "sparkles",
        requiresClarification: Bool = false,
        source: Source = .local,
        a2uiSurfaceJSON: String? = nil,
        sitePackID: String? = nil
    ) {
        self.id = id
        self.label = label
        self.prompt = prompt
        self.icon = icon
        self.requiresClarification = requiresClarification
        self.source = source
        self.a2uiSurfaceJSON = a2uiSurfaceJSON
        self.sitePackID = sitePackID
    }
}

public enum PageIntentKind: String, Equatable, Sendable {
    case mail
    case paper
    case search
    case docs
    case codeIssueOrPR
    case codeRepo
    case video
    case encyclopedia
    case discussion
    case newsArticle
    case liveGeneral
    case general
}

/// Deterministic, local-only intent sensing + safe sanitization for AI-generated quick actions.
/// Inspects only URL host/path, tab title, and local flags; never reads or uploads private content.
public enum PageIntentSuggestions {
    private static let mailHosts: Set<String> = [
        "mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com",
        "mail.qq.com", "wx.mail.qq.com", "mail.163.com", "mail.126.com", "mail.yeah.net",
        "mail.yahoo.com", "mail.proton.me", "mail.protonmail.com", "app.fastmail.com",
        "www.fastmail.com", "fastmail.com", "mail.zoho.com", "mail.feishu.cn", "mail.larksuite.com"
    ]

    public static let persistentHighlightActionID = "persistent-highlight-page"
    public static let persistentClearHighlightsActionID = "persistent-clear-highlights"
    public static let persistentScanChapterActionID = "persistent-scan-canvas-chapter"

    public static let allowedIcons: Set<String> = [
        "sparkles", "doc.text.magnifyingglass", "cpu", "exclamationmark.triangle",
        "arrowshape.turn.up.left", "checklist", "square.and.pencil", "checkmark.seal",
        "arrow.left.arrow.right", "book.closed", "exclamationmark.shield",
        "chevron.left.forwardslash.chevron.right", "ant", "arrow.triangle.branch",
        "text.quote", "folder.badge.gearshape", "play.rectangle", "scale.3d",
        "play.circle", "quote.bubble", "magnifyingglass", "lightbulb",
        "arrow.triangle.swap", "list.bullet.indent", "wrench.and.screwdriver",
        "bubble.left.and.bubble.right", "doc.plaintext", "magnifyingglass.circle",
        "waveform.path.ecg", "list.bullet.rectangle", "arrow.right.circle", "questionmark.bubble",
        "highlighter", "eraser"
    ]

    public static func supportsPageHighlight(url rawURL: String, pageKind: String = "web", hasVideo: Bool = false) -> Bool {
        guard !hasVideo,
              pageKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "pdf",
              CompanionPrivacy.canonicalURL(rawURL) != nil else {
            return false
        }
        return detectIntent(url: rawURL, pageKind: pageKind, hasVideo: hasVideo) != .mail
    }

    public static func highlightPageAction(activeCount: Int = 0, language: ResolvedAppLanguage = .zh) -> ChatQuickAction {
        let label: String
        if language == .en {
            label = activeCount > 0 ? "Re-highlight (\(activeCount))" : "Highlight Page"
            return ChatQuickAction(
                id: persistentHighlightActionID,
                label: label,
                prompt: "Inspect the current Safari webpage with safari_inspect_tab (if not already fresh), then call safari_highlight_page (action=\"apply\") to mark 3 to 5 of the highest-value takeaways, key concepts, or caveats with exact verbatim quotes and short plain-language notes. Briefly list what you highlighted.",
                icon: "highlighter",
                requiresClarification: false,
                source: .local
            )
        }
        label = activeCount > 0 ? "重标重点 (\(activeCount))" : "网页标重点"
        return ChatQuickAction(
            id: persistentHighlightActionID,
            label: label,
            prompt: "请先用 safari_inspect_tab 核实当前 Safari 网页的 documentId 与最新段落块，再主动调用 safari_highlight_page（action=\"apply\"）在网页上标出 3 到 5 处最有价值的核心结论、关键概念或避坑提示（quote 必须一字不差，note 用简洁大白话点透原因），最后用一两句告诉我都标了哪几处。",
            icon: "highlighter",
            requiresClarification: false,
            source: .local
        )
    }

    public static func isWeReadReaderURL(_ rawURL: String) -> Bool {
        guard let url = SafariBrowserPolicy.publicWebURL(rawURL),
              let host = url.host?.lowercased() else { return false }
        return (host == "weread.qq.com" || host.hasSuffix(".weread.qq.com"))
            && url.path.lowercased().hasPrefix("/web/reader/")
    }

    public static func scanChapterAction(
        scannedScreens: Int = 0,
        isComplete: Bool = false,
        isScanning: Bool = false,
        language: ResolvedAppLanguage = .zh
    ) -> ChatQuickAction {
        if language == .en {
            let label: String
            if isScanning {
                label = "Scanning…"
            } else if isComplete && scannedScreens > 0 {
                label = "Rescan Chapter (\(scannedScreens))"
            } else if scannedScreens > 0 {
                label = "Scan Chapter (\(scannedScreens))"
            } else {
                label = "Scan Chapter"
            }
            return ChatQuickAction(
                id: persistentScanChapterActionID,
                label: label,
                prompt: "",
                icon: "book.closed",
                requiresClarification: false,
                source: .local
            )
        }
        let label: String
        if isScanning {
            label = "通读中…"
        } else if isComplete && scannedScreens > 0 {
            label = "重读本章 (\(scannedScreens)屏)"
        } else if scannedScreens > 0 {
            label = "通读本章 (\(scannedScreens)屏)"
        } else {
            label = "通读本章"
        }
        return ChatQuickAction(
            id: persistentScanChapterActionID,
            label: label,
            prompt: "",
            icon: "book.closed",
            requiresClarification: false,
            source: .local
        )
    }

    public static func clearHighlightsAction(language: ResolvedAppLanguage = .zh) -> ChatQuickAction {
        if language == .en {
            return ChatQuickAction(
                id: persistentClearHighlightsActionID,
                label: "Clear Highlights",
                prompt: "",
                icon: "eraser",
                requiresClarification: false,
                source: .local
            )
        }
        return ChatQuickAction(
            id: persistentClearHighlightsActionID,
            label: "清除高亮",
            prompt: "",
            icon: "eraser",
            requiresClarification: false,
            source: .local
        )
    }

    public static func videoTimelineSummaryAction(language: ResolvedAppLanguage = .zh) -> ChatQuickAction {
        if language == .en {
            return ChatQuickAction(
                id: "local-video-timeline-summary",
                label: "Timeline Summary",
                prompt: """
Please summarize this video strictly along a chronological timeline using ONLY the extracted subtitles, video chapters, and verified metadata (do not invent unverified timestamps or details):

1. Core Thesis (1-2 sentences): State what the video actually argues or resolves, plus its final conclusion.
2. Timeline Sections: Organize by time order in `[MM:SS - MM:SS] Section Title`, with 1 to 3 concise plain-language bullets per section covering concrete arguments, turning points, examples, or data shifts.
3. Key Takeaways: List 2 to 3 most useful conclusions or memorable insights from the whole talk.

If subtitles are incomplete, sampled, or unavailable, state coverage clearly in one short sentence first without guessing missing segments.
""",
                icon: "list.bullet.indent",
                requiresClarification: false,
                source: .local
            )
        }
        return ChatQuickAction(
            id: "local-video-timeline-summary",
            label: "时间轴总结",
            prompt: """
请严格依据已提取的视频字幕、章节分区与已核实标题简介，按时间轴梳理整支视频的内容（禁止编造未出现的时间戳或细节）：

1. 一句话主线与结论（1 到 2 句）：直接说明视频讲了什么核心问题，最终落点或结论是什么。
2. 分时段核心脉络：按时间先后用 `[MM:SS - MM:SS] 段落标题` 分区，每段用 1 到 3 条大白话要点讲清这一段的核心论点、关键例子、转折或数据变化（去掉水词与套话）。
3. 值得带走的要点：提炼 2 到 3 条整支视频最实用或最容易记住的洞察。

若当前仅拿到抽样字幕或暂未读取到字幕，请先用一句话如实说明覆盖范围，只基于现有材料总结，不脑补缺失片段。
""",
            icon: "list.bullet.indent",
            requiresClarification: false,
            source: .local
        )
    }

    public static func detectIntent(
        url rawURL: String,
        title: String = "",
        pageKind: String = "web",
        hasVideo: Bool = false,
        isLiveUpdating: Bool = false
    ) -> PageIntentKind {
        let lowerTitle = title.lowercased()
        if let parsed = URL(string: rawURL), let host = parsed.host?.lowercased(), !host.isEmpty {
            let path = parsed.path.lowercased()
            if mailHosts.contains(host)
                || host.hasPrefix("mail.")
                || host.hasPrefix("webmail.")
                || (host == "www.icloud.com" && path.hasPrefix("/mail"))
                || path.hasPrefix("/mail/")
                || path == "/mail"
                || path.hasPrefix("/inbox")
                || lowerTitle.contains("gmail")
                || lowerTitle.contains("outlook")
                || lowerTitle.contains("收件箱")
                || lowerTitle.contains("写邮件") {
                return .mail
            }
            let site = WebsiteCategory.detect(url: rawURL, pageKind: pageKind, hasVideo: hasVideo)
            switch site {
            case .paper: return .paper
            case .search: return .search
            case .docs: return .docs
            case .code:
                if path.contains("/issues/") || path.contains("/pull/") || path.contains("/merge_requests/") || path.contains("/discussions/") {
                    return .codeIssueOrPR
                }
                return .codeRepo
            case .video: return .video
            case .encyclopedia: return .encyclopedia
            case .discussion: return .discussion
            case .newsArticle: return .newsArticle
            case .general: return isLiveUpdating ? .liveGeneral : .general
            }
        }
        return isLiveUpdating ? .liveGeneral : .general
    }

    public static func localSuggestions(
        url rawURL: String,
        title: String = "",
        pageKind: String = "web",
        hasVideo: Bool = false,
        isLiveUpdating: Bool = false,
        language: ResolvedAppLanguage = .zh
    ) -> [ChatQuickAction] {
        let trimmedURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty,
              !trimmedURL.hasPrefix("about:"),
              !trimmedURL.hasPrefix("favorites:"),
              !trimmedURL.hasPrefix("safari:") else {
            return []
        }

        if isWeReadReaderURL(trimmedURL) {
            if language == .en {
                return [
                    ChatQuickAction(
                        id: "local-weread-chapter",
                        label: "Summarize Chapter",
                        prompt: "Summarize the full current chapter based on the captured book text: core thesis, argument flow, key mechanisms or experiments, and practical takeaways.",
                        icon: "doc.text.magnifyingglass"
                    ),
                    ChatQuickAction(
                        id: "local-weread-page",
                        label: "Explain This Page",
                        prompt: "Explain the concepts, reasoning, and subtle details on the currently visible book page from first principles in plain language.",
                        icon: "lightbulb"
                    ),
                    ChatQuickAction(
                        id: "local-weread-quiz",
                        label: "Quiz Me",
                        prompt: "Create a quick 2-question interactive comprehension check (using safari_a2ui ChoicePicker) based strictly on what we have read in this chapter.",
                        icon: "checklist"
                    )
                ]
            }
            return [
                ChatQuickAction(
                    id: "local-weread-chapter",
                    label: "总结本章核心",
                    prompt: "请基于已识别的当前章节全文，用大白话梳理整章主线、核心论证/实验依据、关键概念与最值得记住的结论。",
                    icon: "doc.text.magnifyingglass"
                ),
                ChatQuickAction(
                    id: "local-weread-page",
                    label: "讲透当前页",
                    prompt: "从第一性原理出发，把眼前这页书里的核心概念、因果机制和容易误解的地方讲透。",
                    icon: "lightbulb"
                ),
                ChatQuickAction(
                    id: "local-weread-quiz",
                    label: "考考我",
                    prompt: "严格基于本章已读内容，主动用交互卡片（safari_a2ui ChoicePicker）出 2 道检验理解的选择题考考我。",
                    icon: "checklist"
                )
            ]
        }

        let intent = detectIntent(url: trimmedURL, title: title, pageKind: pageKind, hasVideo: hasVideo, isLiveUpdating: isLiveUpdating)
        if language == .en {
            return englishSuggestions(for: intent)
        }
        switch intent {
        case .mail:
            return [
                ChatQuickAction(
                    id: "local-mail-reply",
                    label: "撰写回复",
                    prompt: "我想回复当前这封邮件，但还没确定具体怎么回。请你先读取当前邮件，用一两句话概括对方的核心诉求，然后直接问我 2 到 3 个最关键的问题（例如：我要同意、婉拒还是改期？有哪些必须提到的细节或时间？语气偏正式还是随和？），等我回答后再正式起草，不要提前擅自编造完整回复。",
                    icon: "arrowshape.turn.up.left",
                    requiresClarification: true
                ),
                ChatQuickAction(
                    id: "local-mail-summary",
                    label: "提炼要点与待办",
                    prompt: "请读取当前邮件，快速提炼对方的核心结论、关键时间节点和需要我跟进的待办事项。",
                    icon: "checklist"
                ),
                ChatQuickAction(
                    id: "local-mail-compose",
                    label: "起草新邮件",
                    prompt: "我想起草一封新邮件。先别直接写正文，请用 2 到 3 个简短问题问清楚收件对象、核心目的、关键信息和期望语气，等我确认后再帮我写。",
                    icon: "square.and.pencil",
                    requiresClarification: true
                )
            ]

        case .paper:
            return [
                ChatQuickAction(
                    id: "local-paper-summary",
                    label: "总结全文",
                    prompt: "请用通俗清晰的话总结这篇论文：解决了什么具体痛点、核心方法是什么、最关键的实验结论和边界条件在哪里。",
                    icon: "doc.text.magnifyingglass"
                ),
                ChatQuickAction(
                    id: "local-paper-method",
                    label: "拆解核心方法",
                    prompt: "请从第一性原理拆解这篇论文的核心方法与直觉，说明它和已有做法相比关键改进在哪。",
                    icon: "cpu"
                ),
                ChatQuickAction(
                    id: "local-paper-limits",
                    label: "挑出局限与隐患",
                    prompt: "请客观分析这篇论文的假设前提、实验短板以及实际复现或落地时最容易踩的坑。",
                    icon: "exclamationmark.triangle"
                )
            ]

        case .search:
            return [
                ChatQuickAction(
                    id: "local-search-best",
                    label: "挑出最靠谱来源",
                    prompt: "请帮我从当前搜索结果里筛出最值得先看的一手权威来源，并说明为什么优先点它们。",
                    icon: "checkmark.seal"
                ),
                ChatQuickAction(
                    id: "local-search-compare",
                    label: "对比各方说法",
                    prompt: "结合当前搜索结果，帮我梳理各方共识、主要分歧，以及有没有容易带偏的二手说法。",
                    icon: "arrow.left.arrow.right"
                ),
                ChatQuickAction(
                    id: "local-search-answer",
                    label: "直接给结论",
                    prompt: "结合当前搜索结果与一手资料，直接给我一个清晰、有依据的结论和下一步查证建议。",
                    icon: "sparkles"
                )
            ]

        case .docs:
            return [
                ChatQuickAction(
                    id: "local-docs-key",
                    label: "提炼关键用法",
                    prompt: "帮我提炼这份文档最实用的核心用法、关键参数和默认值，跳过套话和目录复述。",
                    icon: "book.closed"
                ),
                ChatQuickAction(
                    id: "local-docs-pitfalls",
                    label: "避坑与限制",
                    prompt: "帮我找出这份文档里最容易踩的坑、版本或平台限制以及必须注意的前提条件。",
                    icon: "exclamationmark.shield"
                ),
                ChatQuickAction(
                    id: "local-docs-example",
                    label: "给个最小示例",
                    prompt: "根据当前文档内容，给我写一个可直接参考的最小可行示例并说明关键步骤。",
                    icon: "chevron.left.forwardslash.chevron.right"
                )
            ]

        case .codeIssueOrPR:
            return [
                ChatQuickAction(
                    id: "local-issue-root",
                    label: "定位问题根因",
                    prompt: "帮我梳理这个 Issue 或 PR 的核心原因、目前讨论里的共识和推荐解决方案。",
                    icon: "ant"
                ),
                ChatQuickAction(
                    id: "local-issue-impact",
                    label: "评估改动影响",
                    prompt: "帮我分析这里的改动或方案的影响范围、边界条件和潜在回归风险。",
                    icon: "arrow.triangle.branch"
                ),
                ChatQuickAction(
                    id: "local-issue-reply",
                    label: "起草跟进回复",
                    prompt: "我想在这个讨论下面回复。请你先概括目前讨论卡在什么点上，再问我 2 个简短问题确认我想表达的立场、复现环境或诉求，等我答完再帮我起草回复，不要提前编造。",
                    icon: "arrowshape.turn.up.left",
                    requiresClarification: true
                )
            ]

        case .codeRepo:
            return [
                ChatQuickAction(
                    id: "local-repo-overview",
                    label: "看懂这个项目",
                    prompt: "用大白话告诉我这个代码仓库到底解决什么痛点、核心设计思路和最适合什么场景。",
                    icon: "folder.badge.gearshape"
                ),
                ChatQuickAction(
                    id: "local-repo-start",
                    label: "快速上手步骤",
                    prompt: "结合当前仓库页面，帮我整理最简安装、配置和跑通步骤，以及上手要注意的坑。",
                    icon: "play.rectangle"
                ),
                ChatQuickAction(
                    id: "local-repo-compare",
                    label: "对比同类方案",
                    prompt: "这个项目和同领域常见替代方案相比，优势、短板和选型取舍分别是什么？",
                    icon: "scale.3d"
                )
            ]

        case .video:
            return [
                videoTimelineSummaryAction(language: .zh),
                ChatQuickAction(
                    id: "local-video-now",
                    label: "总结目前看点",
                    prompt: "结合当前视频标题和已经播放到的内容，帮我梳理到目前为止的核心观点和看点（不要剧透后面还没播的内容）。",
                    icon: "play.circle"
                ),
                ChatQuickAction(
                    id: "local-video-notes",
                    label: "提取关键概念",
                    prompt: "把视频目前已讲到的关键概念、论据或值得记住的表达整理出来，用大白话讲清楚。",
                    icon: "quote.bubble"
                ),
                ChatQuickAction(
                    id: "local-video-bg",
                    label: "补充背景知识",
                    prompt: "围绕当前视频的主题，帮我补充理解它所需的关键背景或延伸查证资料。",
                    icon: "magnifyingglass"
                )
            ]

        case .encyclopedia:
            return [
                ChatQuickAction(
                    id: "local-wiki-intuition",
                    label: "大白话讲透概念",
                    prompt: "不要照念定义，用通俗直觉和具体例子把当前词条的核心概念讲透。",
                    icon: "lightbulb"
                ),
                ChatQuickAction(
                    id: "local-wiki-diff",
                    label: "区分易混概念",
                    prompt: "这个概念最容易和哪些相近概念搞混？帮我一眼分清它们的本质区别。",
                    icon: "arrow.triangle.swap"
                ),
                ChatQuickAction(
                    id: "local-wiki-map",
                    label: "梳理核心脉络",
                    prompt: "帮我把这页词条的关键原理、演进脉络或典型应用场景浓缩成几条要点。",
                    icon: "list.bullet.indent"
                )
            ]

        case .discussion:
            return [
                ChatQuickAction(
                    id: "local-discuss-fix",
                    label: "提炼高价值解法",
                    prompt: "帮我从当前讨论里筛出最靠谱、可落地的解法和各自的前提条件。",
                    icon: "wrench.and.screwdriver"
                ),
                ChatQuickAction(
                    id: "local-discuss-split",
                    label: "总结核心分歧",
                    prompt: "大家在这个问题上主要分歧在哪？不同观点的合理点和盲区分别是什么？",
                    icon: "bubble.left.and.bubble.right"
                ),
                ChatQuickAction(
                    id: "local-discuss-reply",
                    label: "起草参与回复",
                    prompt: "我想在这个讨论里发一条回复。先别直接写，请你先概括当前焦点，再问我 1 到 2 个简短问题确认我想表达的观点或背景，等我确认后再帮我组织文字。",
                    icon: "arrowshape.turn.up.left",
                    requiresClarification: true
                )
            ]

        case .newsArticle:
            return [
                ChatQuickAction(
                    id: "local-article-core",
                    label: "一句话看核心",
                    prompt: "用两三句大白话提炼这篇文章的核心观点、关键事实或最新变化。",
                    icon: "doc.plaintext"
                ),
                ChatQuickAction(
                    id: "local-article-check",
                    label: "核查论据与前提",
                    prompt: "这篇文章最有说服力的论据是什么？有没有隐藏前提、片面之处或值得核实的来源？",
                    icon: "magnifyingglass.circle"
                ),
                ChatQuickAction(
                    id: "local-article-impact",
                    label: "联系实际影响",
                    prompt: "文章提到的这件事，对实际使用、技术选型或行业走向有什么具体影响？",
                    icon: "sparkles"
                )
            ]

        case .liveGeneral:
            return [
                ChatQuickAction(
                    id: "local-live-now",
                    label: "目前页面在干嘛",
                    prompt: "这个网页正在持续动态更新，请先告诉我目前页面上正在呈现什么核心信息和状态。",
                    icon: "waveform.path.ecg"
                ),
                ChatQuickAction(
                    id: "local-live-points",
                    label: "提炼当前要点",
                    prompt: "帮我把当前页面上已经呈现出来的关键信息浓缩成几条清晰要点。",
                    icon: "list.bullet.rectangle"
                ),
                ChatQuickAction(
                    id: "local-live-next",
                    label: "下一步怎么处理",
                    prompt: "结合当前页面状态，先简短说明现状，如果取决于我的目标就先问我 1 到 2 个问题，再给我具体下一步建议。",
                    icon: "arrow.right.circle",
                    requiresClarification: true
                )
            ]

        case .general:
            return [
                ChatQuickAction(
                    id: "local-general-summary",
                    label: "总结这页重点",
                    prompt: "用大白话帮我总结当前网页最核心的信息、结论和值得关注的地方。",
                    icon: "doc.text.magnifyingglass"
                ),
                ChatQuickAction(
                    id: "local-general-explain",
                    label: "讲清关键细节",
                    prompt: "把这页里最关键、最容易看漏或最需要背景解释的细节讲清楚。",
                    icon: "lightbulb"
                ),
                ChatQuickAction(
                    id: "local-general-verify",
                    label: "查证与延伸",
                    prompt: "围绕当前网页的核心主题，帮我补充关键背景或查证一手公开来源。",
                    icon: "magnifyingglass"
                )
            ]
        }
    }

    private static func englishSuggestions(for intent: PageIntentKind) -> [ChatQuickAction] {
        switch intent {
        case .mail:
            return [
                ChatQuickAction(
                    id: "local-mail-reply",
                    label: "Draft Reply",
                    prompt: "I want to reply to this email. Please read it first, summarize what the sender needs in one or two sentences, then ask me 2 to 3 concise clarifying questions (accept/decline/reschedule, key dates, desired tone) before drafting.",
                    icon: "arrowshape.turn.up.left",
                    requiresClarification: true
                ),
                ChatQuickAction(
                    id: "local-mail-summary",
                    label: "Extract Action Items",
                    prompt: "Read this email and extract the key takeaways, deadlines, and concrete follow-up action items for me.",
                    icon: "checklist"
                ),
                ChatQuickAction(
                    id: "local-mail-compose",
                    label: "Compose New Email",
                    prompt: "I want to compose a new email. Before writing, ask me 2 to 3 short questions about recipient, goal, key details, and tone.",
                    icon: "square.and.pencil",
                    requiresClarification: true
                )
            ]
        case .paper:
            return [
                ChatQuickAction(
                    id: "local-paper-summary",
                    label: "Summarize Paper",
                    prompt: "Summarize this paper in clear prose: the problem it tackles, the core method, key quantitative results, and boundary conditions.",
                    icon: "doc.text.magnifyingglass"
                ),
                ChatQuickAction(
                    id: "local-paper-method",
                    label: "Break Down Method",
                    prompt: "Explain the core mechanism from first principles and highlight what actually differs from prior baselines.",
                    icon: "cpu"
                ),
                ChatQuickAction(
                    id: "local-paper-limits",
                    label: "Spot Limitations",
                    prompt: "Analyze key assumptions, evaluation gaps, and practical failure modes or reproduction caveats.",
                    icon: "exclamationmark.triangle"
                )
            ]
        case .search:
            return [
                ChatQuickAction(
                    id: "local-search-best",
                    label: "Pick Best Sources",
                    prompt: "Identify the most authoritative primary sources on these search results and explain why they are worth opening first.",
                    icon: "checkmark.seal"
                ),
                ChatQuickAction(
                    id: "local-search-compare",
                    label: "Compare Views",
                    prompt: "Synthesize points of consensus, disagreement, and likely secondary-source noise across the visible search results.",
                    icon: "arrow.left.arrow.right"
                ),
                ChatQuickAction(
                    id: "local-search-answer",
                    label: "Direct Answer",
                    prompt: "Give me a clear, evidence-backed takeaway based on these search results and any primary references.",
                    icon: "sparkles"
                )
            ]
        case .docs:
            return [
                ChatQuickAction(
                    id: "local-docs-key",
                    label: "Key Usage",
                    prompt: "Distill the practical API usage, critical options, and defaults from this documentation without repeating boilerplate.",
                    icon: "book.closed"
                ),
                ChatQuickAction(
                    id: "local-docs-pitfalls",
                    label: "Pitfalls & Limits",
                    prompt: "Find important gotchas, version or platform constraints, and prerequisites hidden in these docs.",
                    icon: "exclamationmark.shield"
                ),
                ChatQuickAction(
                    id: "local-docs-example",
                    label: "Minimal Example",
                    prompt: "Write a clean, minimal runnable example based on this documentation and note the key steps.",
                    icon: "chevron.left.forwardslash.chevron.right"
                )
            ]
        case .codeIssueOrPR:
            return [
                ChatQuickAction(
                    id: "local-issue-root",
                    label: "Root Cause",
                    prompt: "Summarize the root cause discussed in this Issue or PR, current consensus, and recommended fix.",
                    icon: "ant"
                ),
                ChatQuickAction(
                    id: "local-issue-impact",
                    label: "Assess Impact",
                    prompt: "Analyze the blast radius, edge cases, and potential regression risks of the proposed changes.",
                    icon: "arrow.triangle.branch"
                ),
                ChatQuickAction(
                    id: "local-issue-reply",
                    label: "Draft Comment",
                    prompt: "I want to post a follow-up comment here. Briefly summarize where the thread is stuck, then ask me 2 short questions about my stance or repro details before drafting.",
                    icon: "arrowshape.turn.up.left",
                    requiresClarification: true
                )
            ]
        case .codeRepo:
            return [
                ChatQuickAction(
                    id: "local-repo-overview",
                    label: "Understand Repo",
                    prompt: "Explain in plain terms what problem this repository solves, its core design, and when to use it.",
                    icon: "folder.badge.gearshape"
                ),
                ChatQuickAction(
                    id: "local-repo-start",
                    label: "Quick Start",
                    prompt: "Outline the minimal install, setup, and run steps shown on this page along with setup gotchas.",
                    icon: "play.rectangle"
                ),
                ChatQuickAction(
                    id: "local-repo-compare",
                    label: "Compare Alternatives",
                    prompt: "How does this project compare with common alternatives in terms of strengths, tradeoffs, and architecture?",
                    icon: "scale.3d"
                )
            ]
        case .video:
            return [
                videoTimelineSummaryAction(language: .en),
                ChatQuickAction(
                    id: "local-video-now",
                    label: "So Far Summary",
                    prompt: "Summarize the main points covered up to the current playback timestamp without spoiling later parts of the video.",
                    icon: "play.circle"
                ),
                ChatQuickAction(
                    id: "local-video-notes",
                    label: "Key Concepts",
                    prompt: "Extract and clearly explain the key concepts or expressions introduced up to this point in the video.",
                    icon: "quote.bubble"
                ),
                ChatQuickAction(
                    id: "local-video-bg",
                    label: "Background Context",
                    prompt: "Provide helpful background context or primary references for the topic covered in this video.",
                    icon: "magnifyingglass"
                )
            ]
        case .encyclopedia:
            return [
                ChatQuickAction(
                    id: "local-wiki-intuition",
                    label: "Explain Intuitively",
                    prompt: "Explain this topic using clear intuition and concrete examples rather than reciting textbook definitions.",
                    icon: "lightbulb"
                ),
                ChatQuickAction(
                    id: "local-wiki-diff",
                    label: "Related Contrasts",
                    prompt: "What closely related concepts is this often confused with, and what is the essential difference?",
                    icon: "arrow.triangle.swap"
                ),
                ChatQuickAction(
                    id: "local-wiki-map",
                    label: "Core Outline",
                    prompt: "Condense the core principles, evolution, and practical uses on this page into crisp bullet points.",
                    icon: "list.bullet.indent"
                )
            ]
        case .discussion:
            return [
                ChatQuickAction(
                    id: "local-discuss-fix",
                    label: "Best Solutions",
                    prompt: "Extract the most reliable, practical solutions in this thread along with their conditions and caveats.",
                    icon: "wrench.and.screwdriver"
                ),
                ChatQuickAction(
                    id: "local-discuss-split",
                    label: "Key Disagreements",
                    prompt: "What are the main viewpoints and tradeoffs debated in this discussion thread?",
                    icon: "bubble.left.and.bubble.right"
                ),
                ChatQuickAction(
                    id: "local-discuss-reply",
                    label: "Draft Reply",
                    prompt: "Summarize the current focus of this thread and ask me 1 or 2 short questions about my point before drafting a reply.",
                    icon: "arrowshape.turn.up.left",
                    requiresClarification: true
                )
            ]
        case .newsArticle:
            return [
                ChatQuickAction(
                    id: "local-article-core",
                    label: "Core Takeaway",
                    prompt: "Summarize the central claim, concrete facts, and latest development in this article in two or three clear sentences.",
                    icon: "doc.plaintext"
                ),
                ChatQuickAction(
                    id: "local-article-check",
                    label: "Check Evidence",
                    prompt: "What is the strongest evidence in this article, and are there hidden assumptions or primary sources worth verifying?",
                    icon: "magnifyingglass.circle"
                ),
                ChatQuickAction(
                    id: "local-article-impact",
                    label: "Practical Impact",
                    prompt: "What concrete impact does this development have on engineering workflows, tool choices, or users?",
                    icon: "sparkles"
                )
            ]
        case .liveGeneral:
            return [
                ChatQuickAction(
                    id: "local-live-now",
                    label: "What's On Screen",
                    prompt: "This page is updating dynamically. Summarize the key information and current state shown right now.",
                    icon: "waveform.path.ecg"
                ),
                ChatQuickAction(
                    id: "local-live-points",
                    label: "Key Points Now",
                    prompt: "Distill the currently visible content on this page into clear bullet points.",
                    icon: "list.bullet.rectangle"
                ),
                ChatQuickAction(
                    id: "local-live-next",
                    label: "Suggested Next Step",
                    prompt: "Briefly describe the current state of the page and ask 1 or 2 quick questions if needed before suggesting next steps.",
                    icon: "arrow.right.circle",
                    requiresClarification: true
                )
            ]
        case .general:
            return [
                ChatQuickAction(
                    id: "local-general-summary",
                    label: "Summarize Page",
                    prompt: "Summarize the main points, takeaways, and notable details on this webpage in plain language.",
                    icon: "doc.text.magnifyingglass"
                ),
                ChatQuickAction(
                    id: "local-general-explain",
                    label: "Explain Key Details",
                    prompt: "Break down the most important or easy-to-miss details on this page with clear context.",
                    icon: "lightbulb"
                ),
                ChatQuickAction(
                    id: "local-general-verify",
                    label: "Verify & Explore",
                    prompt: "Provide helpful background context and check authoritative public sources for the topic on this page.",
                    icon: "magnifyingglass"
                )
            ]
        }
    }

    public static func parseAISuggestions(_ raw: [[String: Any]]) -> [ChatQuickAction] {
        var result: [ChatQuickAction] = []
        var seenLabels = Set<String>()
        for (index, item) in raw.prefix(6).enumerated() {
            guard let rawLabel = item["label"] as? String,
                  let rawPrompt = item["prompt"] as? String else { continue }
            let label = sanitizeText(rawLabel, maxLength: 16)
            let prompt = sanitizeText(rawPrompt, maxLength: 240)
            guard label.count >= 2, prompt.count >= 4, !seenLabels.contains(label) else { continue }
            seenLabels.insert(label)
            let needsClarification = (item["needsClarification"] as? Bool) ?? false
            let icon: String
            if let requested = item["icon"] as? String, allowedIcons.contains(requested) {
                icon = requested
            } else {
                icon = needsClarification ? "questionmark.bubble" : "sparkles"
            }
            result.append(ChatQuickAction(
                id: "ai-\(index)-\(label)",
                label: label,
                prompt: prompt,
                icon: icon,
                requiresClarification: needsClarification,
                source: .ai
            ))
            if result.count >= 3 { break }
        }
        return result
    }

    private static func sanitizeText(_ text: String, maxLength: Int) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\u{00B7}", with: " ")
            .replacingOccurrences(of: "\u{2022}", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength))
    }
}
