import Foundation

public enum WebsiteCategory: String, CaseIterable, Equatable, Sendable {
    case search
    case paper
    case docs
    case code
    case encyclopedia
    case discussion
    case newsArticle = "news_article"
    case video
    case general

    public var displayName: String {
        displayName(for: .zh)
    }

    public func displayName(for language: ResolvedAppLanguage) -> String {
        if language == .en {
            switch self {
            case .search: return "Search Results"
            case .paper: return "Paper & Academic"
            case .docs: return "Technical Docs"
            case .code: return "Code Repository"
            case .encyclopedia: return "Encyclopedia"
            case .discussion: return "Discussion"
            case .newsArticle: return "Article & News"
            case .video: return "Video"
            case .general: return "Webpage"
            }
        }
        switch self {
        case .search: return "搜索结果页"
        case .paper: return "论文与学术资料"
        case .docs: return "技术文档"
        case .code: return "代码仓库"
        case .encyclopedia: return "百科词条"
        case .discussion: return "问答与社区"
        case .newsArticle: return "文章与新闻"
        case .video: return "视频页面"
        case .general: return "网页"
        }
    }

    public static func detect(url raw: String, pageKind: String? = nil, hasVideo: Bool = false) -> WebsiteCategory {
        if hasVideo || VideoSite.detect(raw) != nil { return .video }
        if pageKind?.lowercased() == "pdf" { return .paper }
        guard let url = SafariBrowserPolicy.publicWebURL(raw), let host = url.host?.lowercased() else { return .general }
        let path = url.path.lowercased()
        let query = url.query?.lowercased() ?? ""
        func at(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }

        if isSearchPage(raw: raw, host: host, path: path, query: query, at: at) { return .search }
        if isPaperPage(host: host, path: path, at: at) { return .paper }
        if isCodePage(host: host, path: path, at: at) { return .code }
        if isDocsPage(host: host, path: path, at: at) { return .docs }
        if isEncyclopediaPage(host: host, path: path, at: at) { return .encyclopedia }
        if isDiscussionPage(host: host, path: path, at: at) { return .discussion }
        if isNewsOrArticlePage(host: host, path: path, at: at) { return .newsArticle }
        return .general
    }

    private static func isSearchPage(raw: String, host: String, path: String, query: String, at: (String) -> Bool) -> Bool {
        if VideoSite.isSearchResults(raw) { return true }
        if at("baidu.com") && path == "/s" { return true }
        if at("sogou.com") && path == "/web" { return true }
        if host == "search.brave.com" { return true }
        if at("perplexity.ai") && (path.hasPrefix("/search") || path == "/") && query.contains("q=") { return true }
        if at("kagi.com") && path.hasPrefix("/search") { return true }
        if host.hasPrefix("scholar.google.") && path.hasPrefix("/scholar") { return true }
        if at("zhihu.com") && path.hasPrefix("/search") { return true }
        return false
    }

    private static func isPaperPage(host: String, path: String, at: (String) -> Bool) -> Bool {
        if path.hasSuffix(".pdf") { return true }
        if at("arxiv.org") || at("alphaxiv.org") || at("openreview.net") || at("semanticscholar.org")
            || at("aclanthology.org") || at("dl.acm.org") || at("ieeexplore.ieee.org")
            || at("pubmed.ncbi.nlm.nih.gov") || at("biorxiv.org") || at("medrxiv.org")
            || at("neurips.cc") || at("proceedings.mlr.press") || at("sciencedirect.com")
            || at("link.springer.com") {
            return true
        }
        if at("nature.com") && path.hasPrefix("/articles/") { return true }
        if at("science.org") && path.hasPrefix("/doi/") { return true }
        if at("huggingface.co") && path.hasPrefix("/papers") { return true }
        return false
    }

    private static func isCodePage(host: String, path: String, at: (String) -> Bool) -> Bool {
        if at("github.com") || at("gitlab.com") || at("gitee.com") || at("bitbucket.org") || at("codeberg.org") {
            return true
        }
        return false
    }

    private static func isDocsPage(host: String, path: String, at: (String) -> Bool) -> Bool {
        let docPrefixes = ["docs.", "doc.", "developer.", "devdocs.", "api.", "learn.", "manual.", "guide."]
        if docPrefixes.contains(where: { host.hasPrefix($0) }) { return true }
        if at("developer.mozilla.org") || at("readthedocs.io") || at("readthedocs.org")
            || at("pkg.go.dev") || at("doc.rust-lang.org") || at("cppreference.com")
            || at("man7.org") || at("react.dev") || at("swift.org") || at("ai.google.dev")
            || at("grc.nasa.gov") {
            return true
        }
        if path.range(of: #"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?(?:docs|documentation|reference|api|guide|guides|manual|handbook|tutorial|tutorials|sdk)(?:/|$)"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func isEncyclopediaPage(host: String, path: String, at: (String) -> Bool) -> Bool {
        if at("wikipedia.org") || at("wiktionary.org") || at("britannica.com")
            || at("baike.baidu.com") || at("moegirl.org.cn") || at("plato.stanford.edu")
            || at("mathworld.wolfram.com") || host.hasPrefix("wiki.") {
            return true
        }
        if path.hasPrefix("/wiki/") { return true }
        return false
    }

    private static func isDiscussionPage(host: String, path: String, at: (String) -> Bool) -> Bool {
        if at("stackoverflow.com") || at("stackexchange.com") || at("superuser.com")
            || at("serverfault.com") || at("askubuntu.com") || at("reddit.com")
            || at("news.ycombinator.com") || at("v2ex.com") || at("quora.com") {
            return true
        }
        if at("zhihu.com") && path.hasPrefix("/question/") { return true }
        let prefixes = ["forum.", "forums.", "discuss.", "community."]
        if prefixes.contains(where: { host.hasPrefix($0) }) { return true }
        return false
    }

    private static func isNewsOrArticlePage(host: String, path: String, at: (String) -> Bool) -> Bool {
        if at("medium.com") || at("substack.com") || at("zhuanlan.zhihu.com")
            || at("mp.weixin.qq.com") || at("sspai.com") || at("juejin.cn")
            || at("infoq.cn") || at("36kr.com") || at("ruanyifeng.com")
            || at("paulgraham.com") || at("nytimes.com") || at("bbc.com")
            || at("bbc.co.uk") || at("reuters.com") || at("theguardian.com")
            || at("economist.com") || at("wsj.com") || at("bloomberg.com")
            || at("techcrunch.com") || at("theverge.com") || at("arstechnica.com")
            || at("wired.com") {
            return true
        }
        if host.hasPrefix("blog.") { return true }
        if path.range(of: #"(?:^|/)(?:blog|posts?|articles?|news|story|stories|essay|essays|columns?)(?:/|$)"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }
}
