import Foundation
import SafariPiCore

/// Independent reference material, never a playback timeline or evidence of watched content.
@MainActor final class OriginalCaptionReference: ObservableObject {
    typealias Search = @MainActor (String) async throws -> [String]
    typealias Fetch = @Sendable (URL) async throws -> PublicYouTubeCaptionsReader.Document
    @Published private(set) var status = ""
    @Published private(set) var document: PublicYouTubeCaptionsReader.Document?
    @Published private(set) var candidates: [URL] = []
    private var task: Task<Void, Never>?
    private var generation = 0
    private var deadlineTask: Task<Void, Never>?
    private var seen = Set<String>()
    private var sourceURL = ""
    private let fetch: Fetch
    var search: Search?
    init(fetch: @escaping Fetch = { try await PublicYouTubeCaptionsReader().read(url: $0) }) { self.fetch = fetch }
    func cancel() {
        generation += 1; task?.cancel(); task = nil; deadlineTask?.cancel(); deadlineTask = nil
        status = ""; document = nil; candidates = []; sourceURL = ""
    }
    func consider(key: String, url: String, title: String, metadata: [String: Any], verify: @escaping @MainActor () async -> Bool) {
        guard task == nil, !seen.contains(key), seen.count < 128 else { return }
        seen.insert(key); sourceURL = url
        let expected = generation
        let lang = L10n.resolved()
        status = L10n.t("本站字幕暂未读到，正在检查简介中的 YouTube 链接…", "Subtitles unavailable on this page; checking YouTube links in description…", lang)
        deadlineTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard let self, self.generation == expected, self.task != nil else { return }
            self.generation += 1; self.task?.cancel(); self.task = nil
            self.status = L10n.t("本次原版字幕查找已超时，不会自动重试。", "Original subtitle lookup timed out; will not auto-retry.", lang)
        }
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == expected {
                self.task = nil; self.deadlineTask?.cancel(); self.deadlineTask = nil
                if self.status.hasSuffix("…") {
                    self.status = L10n.t("来源或准备条件已变化，已停止本次原版字幕查找。", "Source or page changed; stopped original subtitle lookup.", lang)
                }
            } }
            do {
                guard await verify(), self.generation == expected, !Task.isCancelled else { return }
                var urls = OriginalVideoSourcePolicy.linkedURLs(description: metadata["description"] as? String ?? "", links: metadata["links"] as? [String] ?? [])
                var searched = false
                if urls.isEmpty {
                    guard let search = self.search, OriginalVideoSourcePolicy.searchQuery(title: title) != nil else {
                        self.status = L10n.t("简介未提供可识别的原版链接；公开查找暂不可用。", "No recognized original link in description; public search unavailable.", lang); return
                    }
                    self.status = L10n.t("简介没有原版链接，正在进行一次公开查找…", "No original link in description; running a single public search…", lang)
                    let raw = try await search(String(title.prefix(160)))
                    guard await verify(), self.generation == expected, !Task.isCancelled else { return }
                    var unique = Set<String>()
                    urls = raw.prefix(5).compactMap { OriginalVideoSourcePolicy.youtubeURL($0) }.filter { unique.insert($0.absoluteString).inserted }
                    searched = true
                }
                guard await verify(), self.generation == expected, !Task.isCancelled else { return }
                self.candidates = urls
                guard urls.count == 1, let target = urls.first else {
                    self.status = urls.isEmpty
                        ? L10n.t("本次公开查找未找到可用候选；不代表原版或字幕不存在。", "Public search found no candidates.", lang)
                        : L10n.t("有多个 YouTube 候选，未替你选定或下载；请指定来源。", "Multiple YouTube candidates found; choose one below.", lang)
                    return
                }
                self.status = searched
                    ? L10n.t("正在读取公开查找候选的字幕，尚未核实与搬运版对应…", "Loading subtitles from search candidate (alignment unverified)…", lang)
                    : L10n.t("正在读取简介提供的 YouTube 链接字幕…", "Loading subtitles from linked YouTube video…", lang)
                let doc = try await self.fetch(target)
                guard await verify(), self.generation == expected, !Task.isCancelled else { return }
                self.document = doc
                if lang == .en {
                    let src = searched ? "search candidate" : "linked video"
                    let autoNote = doc.isAutomatic ? " (auto-generated)" : ""
                    let truncNote = doc.truncated ? ", truncated" : ""
                    self.status = "Loaded \(doc.languageCode) subtitles from \(src)\(autoNote)\(truncNote). Reference only; timeline unaligned."
                } else {
                    self.status = (searched ? "已读取搜索候选" : "已读取简介链接") + "的 " + doc.languageCode + " 字幕" + (doc.isAutomatic ? "（自动生成）" : "") + (doc.truncated ? "，内容有截断" : "") + "。仅作原版参考，时间未与搬运版核验。"
                }
            } catch {
                guard self.generation == expected, !Task.isCancelled else { return }
                if let failure = error as? PublicYouTubeCaptionsReader.Failure {
                    switch failure {
                    case .noDeclaredCaptions: self.status = L10n.t("该 YouTube 公开响应未声明字幕轨道；没有确认所有字幕都不存在。", "No public subtitle tracks declared on YouTube.", lang)
                    case .authenticationRequired, .accessRestricted: self.status = L10n.t("YouTube 拒绝公开访问或要求验证，未取得参考字幕；不绕过限制。", "YouTube denied public access or requested verification; not bypassing.", lang)
                    case .timedOut: self.status = L10n.t("原版字幕读取已超时，本次不重试。", "Original subtitle read timed out; will not retry.", lang)
                    default: self.status = L10n.t("原版字幕本次未取得（公开响应或网络不可用），不等于没有字幕；不会重试。", "Original subtitles unavailable (network or public response); will not retry.", lang)
                    }
                } else { self.status = L10n.t("本次公开查找未完成，不会自动重试或改用其他服务。", "Public search did not complete; will not auto-retry.", lang) }
            }
        }
    }
    /// Only explicit manual inspection may receive these excerpts. Never use in automatic intro/plan.
    func context(for url: String) -> [String: Any]? {
        guard url == sourceURL, let document else { return nil }
        let cues = document.cues
        let selected = cues.count <= 8 ? cues : (0..<8).map { cues[$0 * (cues.count - 1) / 7] }
        return ["sourceURL": document.sourceURL.absoluteString, "title": document.title ?? "", "channel": document.channel ?? "",
                "language": document.languageCode, "automatic": document.isAutomatic, "referenceOnly": true,
                "timelineAlignment": "unverified; these are YouTube times, not current Bilibili playback or watched evidence",
                "truncated": document.truncated, "sampled": selected.count < cues.count,
                "cues": selected.map { ["start": $0.start, "end": $0.end, "text": String($0.text.prefix(300))] as [String: Any] }]
    }
}
