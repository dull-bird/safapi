import AppKit
import SafariPiCore
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated minimal 3-row progress and chapter companion card.
/// Chapter segments seek cleanly on click, with a header dropdown menu for zero vertical bloat.
struct VideoCompanionView: View {
    @ObservedObject var companion: ReadingCompanion
    let tab: TrackedTabInfo?
    let modelName: String
    var onTimelineSummary: (() -> Void)? = nil
    var onGenerateChapters: (() -> Void)? = nil

    @State private var hoveredChapterID: String?
    @State private var subtitleCopyFeedback: String?
    @State private var subtitleFeedbackTask: Task<Void, Never>?
    @State private var exportingSubtitles = false
    @AppStorage("SafaPi.subtitleExportFormat") private var subtitleFormatRaw = VideoSubtitleExport.Format.timestampedMarkdown.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue

    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    private var selectedSubtitleFormat: VideoSubtitleExport.Format { VideoSubtitleExport.Format.from(raw: subtitleFormatRaw) }
    private var site: VideoSite? { tab.flatMap { VideoSite.detect($0.url) } ?? companion.videoSite }
    private var permitted: Bool { (tab?.url ?? companion.currentURL).map { companion.allowsVideoPreparation($0) } ?? false }
    private var progress: VideoCompanionState { companion.videoProgress }
    private var activeChapter: VideoChapterSection? { companion.activeVideoChapter }
    private var hoveredChapter: VideoChapterSection? {
        guard let hoveredChapterID else { return nil }
        return companion.videoChapters.first { $0.id == hoveredChapterID }
    }
    private var displayedChapter: VideoChapterSection? { hoveredChapter ?? activeChapter }

    var body: some View {
        if companion.videoActivated, tab?.url == companion.currentURL, let site {
            VStack(alignment: .leading, spacing: 6) {
                headerRow(site: site)

                if !permitted {
                    Text(companion.paused ? L10n.t("视频读取已暂停。", "Video reading paused.", lang) : L10n.t("开启本站读取后，自动检测播放器与已有字幕。", "Allow this site to detect player & subtitles.", lang))
                        .safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                } else if !companion.videoTimelineEnabled {
                    Text(L10n.t("视频进度提示已关闭，可在设置中开启。", "Timed video hints are disabled in Settings.", lang))
                        .safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                } else {
                    if let duration = effectiveTimelineDuration, duration > 0 {
                        progressBar(duration: duration)
                    }

                    compactChapterOrStatusLine

                    subtitleAndSummaryActions

                    OriginalCaptionReferenceView(reference: companion.originalCaptions, open: { companion.onOpenReference?($0) })
                    if !companion.videoAIEnabled {
                        Button(L10n.t("开启视频自动摘要与时间提示", "Enable Video Auto-Summary & Hints", lang)) { companion.videoAIEnabled = true }
                            .controlSize(.small).safapiFont(.small)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(SafaPiTheme.tint, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(SafaPiTheme.assistantBorder, lineWidth: 1))
            .padding(.horizontal, 10).padding(.bottom, 6)
            .onChange(of: progress.planID) { _, _ in hoveredChapterID = nil }
            .onChange(of: companion.currentURL) { _, _ in hoveredChapterID = nil }
        }
    }

    private var effectiveTimelineDuration: Double? {
        if let dur = progress.duration, dur > 0 { return dur }
        return companion.videoChapters.last?.end
    }

    private func headerRow(site: VideoSite) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "play.rectangle").foregroundStyle(SafaPiTheme.accent)
            Text(site.displayName(for: lang)).safapiFont(.body, weight: .medium)
            if permitted && companion.hasVideo && !progress.planID.isEmpty {
                Text(VideoCompanionState.timestamp(progress.currentTime) + (effectiveTimelineDuration.map { " / " + VideoCompanionState.timestamp($0) } ?? ""))
                    .safapiFont(.small).monospacedDigit().foregroundStyle(SafaPiTheme.muted)
            }
            Spacer(minLength: 0)
            if permitted && companion.hasVideo {
                let hasAI = companion.videoAIUpdatedCount > 0
                Button {
                    companion.videoDanmakuEnabled.toggle()
                } label: {
                    HStack(spacing: 4) {
                        if hasAI && companion.videoDanmakuEnabled {
                            Circle().fill(SafaPiTheme.accent).frame(width: 5, height: 5)
                        }
                        Text(companion.videoDanmakuEnabled ? L10n.t("AI弹幕开", "AI Danmaku On", lang) : L10n.t("AI弹幕关", "AI Danmaku Off", lang))
                    }
                    .safapiFont(.small)
                    .padding(.horizontal, 8).padding(.vertical, 3.5).frame(minHeight: 22)
                    .background(companion.videoDanmakuEnabled ? SafaPiTheme.userCard : SafaPiTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(hasAI && companion.videoDanmakuEnabled ? SafaPiTheme.accent.opacity(0.45) : SafaPiTheme.line, lineWidth: 1))
                }
                .buttonStyle(SafaPiInteractiveButtonStyle())
                .help(danmakuTooltip(hasAI: hasAI))
            }
            if permitted && !companion.videoChapters.isEmpty {
                Menu {
                    ForEach(companion.videoChapters) { chapter in
                        let isActive = activeChapter?.id == chapter.id
                        Button {
                            Task { _ = await companion.seekVideo(to: chapter.start) }
                        } label: {
                            HStack {
                                Text("\(VideoCompanionState.timestamp(chapter.start))  \(chapter.title)")
                                if isActive {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(L10n.t("目录 (\(companion.videoChapters.count))", "Chapters (\(companion.videoChapters.count))", lang))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .safapiFont(.small, weight: .medium)
                    .foregroundStyle(SafaPiTheme.ink)
                    .padding(.horizontal, 8).padding(.vertical, 3.5).frame(minHeight: 22)
                    .background(SafaPiTheme.surface, in: Capsule())
                    .overlay(Capsule().stroke(SafaPiTheme.line, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.t("展开全部时间轴章节并点击跳转", "Jump to any video chapter", lang))
            }
        }
    }

    private func danmakuTooltip(hasAI: Bool) -> String {
        let base = L10n.t("仅在本机视频画面叠加本地 AI 弹幕，不向视频网站发送真实弹幕", "Displays local-only AI danmaku on screen without posting online", lang)
        guard hasAI else { return base }
        let ready = companion.videoDanmakuEnabled
            ? L10n.t("已备好 \(companion.videoAIUpdatedCount) 条 AI 重点弹幕（播到点位自动飘出）。", "Ready with \(companion.videoAIUpdatedCount) AI danmaku cues.", lang)
            : L10n.t("已备好 \(companion.videoAIUpdatedCount) 条 AI 视频重点。", "Ready with \(companion.videoAIUpdatedCount) AI video cues.", lang)
        return "\(ready)\n\(base)"
    }

    @ViewBuilder
    private var compactChapterOrStatusLine: some View {
        if !companion.videoChapters.isEmpty, let chapter = displayedChapter {
            let isPreview = hoveredChapter != nil && hoveredChapter?.id != activeChapter?.id
            HStack(spacing: 5) {
                Text(isPreview ? L10n.t("预览", "Preview", lang) : L10n.t("当前", "Now", lang))
                    .safapiFont(.small, weight: .semibold)
                    .foregroundStyle(isPreview ? Color.primary : SafaPiTheme.accent)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background((isPreview ? SafaPiTheme.surface : SafaPiTheme.accent.opacity(0.14)), in: Capsule())
                Text("\(VideoCompanionState.timestamp(chapter.start)) - \(VideoCompanionState.timestamp(chapter.end))")
                    .safapiFont(.small).monospacedDigit().foregroundStyle(SafaPiTheme.muted)
                Text(chapter.title)
                    .safapiFont(.small, weight: .medium)
                    .foregroundStyle(SafaPiTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .help(chapterTooltip(chapter))
        } else if companion.videoChaptersLoading {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(L10n.t("正在自动分区…", "Detecting chapters…", lang))
                    .safapiFont(.small).foregroundStyle(SafaPiTheme.muted).lineLimit(1)
            }
        } else if companion.captionNeedsLogin || (companion.videoTimelineSettled && companion.captionCueCount == 0) {
            Text(companion.videoStatus)
                .safapiFont(.small).foregroundStyle(SafaPiTheme.muted).lineLimit(1).truncationMode(.tail)
        }
    }

    @ViewBuilder
    private var subtitleAndSummaryActions: some View {
        if companion.captionCueCount > 0 {
            HStack(spacing: 6) {
                Button {
                    copySubtitles(selectedSubtitleFormat)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: subtitleCopyFeedback == nil ? "doc.on.doc" : "checkmark")
                        Text(subtitleCopyFeedback ?? L10n.t("复制字幕 (\(companion.captionCueCount)句)", "Copy Subtitles (\(companion.captionCueCount))", lang))
                    }
                    .safapiFont(.small, weight: .medium)
                    .foregroundStyle(subtitleCopyFeedback == nil ? SafaPiTheme.ink : SafaPiTheme.accent)
                    .padding(.horizontal, 9).padding(.vertical, 5).frame(minHeight: 26)
                    .background(SafaPiTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(subtitleCopyFeedback == nil ? SafaPiTheme.line : SafaPiTheme.accent.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(SafaPiInteractiveButtonStyle())
                .disabled(exportingSubtitles)
                .help(copyButtonTooltip)

                Menu {
                    ForEach(VideoSubtitleExport.Format.allCases) { format in
                        Button {
                            subtitleFormatRaw = format.rawValue
                            copySubtitles(format)
                        } label: {
                            HStack {
                                Text(format.menuLabel(for: lang))
                                if selectedSubtitleFormat == format {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button(L10n.t("导出 .md 文件…", "Save .md File…", lang)) { saveSubtitles(.timestampedMarkdown, ext: "md") }
                    Button(L10n.t("导出 .txt 文件…", "Save .txt File…", lang)) { saveSubtitles(.plainText, ext: "txt") }
                    Button(L10n.t("导出 .srt 文件…", "Save .srt File…", lang)) { saveSubtitles(.srt, ext: "srt") }
                } label: {
                    HStack(spacing: 3) {
                        Text(selectedSubtitleFormat.shortLabel(for: lang))
                            .fontWeight(.medium)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    }
                    .safapiFont(.small)
                    .foregroundStyle(SafaPiTheme.ink)
                    .padding(.horizontal, 9).padding(.vertical, 5).frame(minHeight: 26)
                    .background(SafaPiTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(SafaPiTheme.line, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(exportingSubtitles)
                .help(L10n.t("切换默认复制格式（当前：\(selectedSubtitleFormat.shortLabel(for: lang))），或保存字幕文件", "Switch subtitle copy format (current: \(selectedSubtitleFormat.shortLabel(for: lang))) or save file", lang))

                if let onTimelineSummary {
                    let isPreloaded = companion.preloadedTimelineSummary != nil
                    Button {
                        onTimelineSummary()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isPreloaded ? "bolt.fill" : "list.bullet.indent")
                            Text(L10n.t("时间轴总结", "Timeline Summary", lang))
                        }
                        .safapiFont(.small, weight: .semibold)
                        .foregroundStyle(isPreloaded ? SafaPiTheme.onAccent : SafaPiTheme.accent)
                        .padding(.horizontal, 9).padding(.vertical, 5).frame(minHeight: 26)
                        .background(isPreloaded ? SafaPiTheme.accent : SafaPiTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isPreloaded ? Color.clear : SafaPiTheme.accent.opacity(0.28), lineWidth: 1))
                    }
                    .buttonStyle(SafaPiInteractiveButtonStyle())
                    .help(isPreloaded
                        ? L10n.t("已完成预加载，点击秒出时间轴总结", "Preloaded; click for instant timeline summary", lang)
                        : L10n.t("用时间轴结构总结整支视频各分段核心内容", "Summarize the full video in a structured timeline", lang))
                }

                if companion.videoChapters.isEmpty && !companion.videoChaptersLoading && companion.videoAIEnabled && companion.captionCueCount >= 6, let onGenerateChapters {
                    Button {
                        onGenerateChapters()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "sparkles")
                            Text(L10n.t("AI 分区", "Chapters", lang))
                        }
                        .safapiFont(.small)
                        .foregroundStyle(SafaPiTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("根据完整字幕自动划分视频章节并标在时间轴上", "Auto-partition this video into labeled timeline chapters", lang))
                }

                Spacer(minLength: 0)
            }
        } else if companion.videoTimelineSettled {
            HStack(spacing: 8) {
                Button(L10n.t("重试字幕", "Retry Subtitles", lang)) {
                    Task { await companion.retrySubtitles() }
                }
                .controlSize(.mini)
                .help(L10n.t("重新探测当前视频的字幕轨道（登录 B 站账号后可点此重读）", "Re-fetch subtitle tracks for this video", lang))
                if let onTimelineSummary {
                    let isPreloaded = companion.preloadedTimelineSummary != nil
                    Button {
                        onTimelineSummary()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isPreloaded ? "bolt.fill" : "list.bullet.indent")
                            Text(L10n.t("时间轴总结", "Timeline Summary", lang))
                        }
                        .safapiFont(.small, weight: .medium)
                        .foregroundStyle(SafaPiTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .help(isPreloaded
                        ? L10n.t("已完成预加载，点击秒出时间轴总结", "Preloaded; click for instant timeline summary", lang)
                        : L10n.t("用时间轴结构总结整支视频各分段核心内容", "Summarize the full video in a structured timeline", lang))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var copyButtonTooltip: String {
        let track = companion.captionTrackLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = track.isEmpty ? "" : "\(L10n.t("轨道：", "Track: ", lang))\(track)\n"
        return prefix + L10n.t("当前格式：\(selectedSubtitleFormat.menuLabel(for: lang))；点击立即复制到剪贴板", "Format: \(selectedSubtitleFormat.menuLabel(for: lang)). Click for instant clipboard copy", lang)
    }

    private func progressBar(duration: Double) -> some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let fraction = min(1, max(0, progress.currentTime / duration))
            ZStack(alignment: .leading) {
                if !companion.videoChapters.isEmpty {
                    ForEach(Array(companion.videoChapters.enumerated()), id: \.element.id) { index, chapter in
                        let startFrac = min(1, max(0, chapter.start / duration))
                        let endFrac = min(1, max(startFrac, chapter.end / duration))
                        let gap: CGFloat = index + 1 < companion.videoChapters.count ? 2 : 0
                        let segX = width * startFrac
                        let segW = max(3, width * (endFrac - startFrac) - gap)
                        let segProgress = min(1, max(0, (progress.currentTime - chapter.start) / max(0.5, chapter.end - chapter.start)))
                        let isActive = activeChapter?.id == chapter.id
                        let isHovered = hoveredChapterID == chapter.id
                        let barH: CGFloat = (isActive || isHovered) ? 7 : 5

                        Button {
                            Task { _ = await companion.seekVideo(to: chapter.start) }
                        } label: {
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 2.5)
                                    .fill((isActive || isHovered) ? SafaPiTheme.accent.opacity(0.24) : SafaPiTheme.line)
                                    .frame(width: segW, height: barH)
                                if segProgress > 0 {
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(isActive ? SafaPiTheme.accent : SafaPiTheme.accent.opacity(0.65))
                                        .frame(width: max(2, segW * segProgress), height: barH)
                                }
                            }
                            .frame(width: segW, height: 16, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .offset(x: segX)
                        .onHover { inside in hoveredChapterID = inside ? chapter.id : (hoveredChapterID == chapter.id ? nil : hoveredChapterID) }
                        .help(chapterTooltip(chapter))
                    }
                } else {
                    Capsule().fill(SafaPiTheme.line).frame(height: 4)
                    Capsule().fill(SafaPiTheme.accent.opacity(0.7)).frame(width: width * fraction, height: 4)
                }

                RoundedRectangle(cornerRadius: 1.5)
                    .fill(SafaPiTheme.accent)
                    .overlay(RoundedRectangle(cornerRadius: 1.5).stroke(Color.white.opacity(0.9), lineWidth: 0.75))
                    .frame(width: 4, height: 11)
                    .offset(x: min(width - 4, max(0, width * fraction - 2)))
                    .allowsHitTesting(false)
            }
            .frame(height: 16)
        }
        .frame(height: 16)
    }

    private func chapterTooltip(_ chapter: VideoChapterSection) -> String {
        let range = "\(VideoCompanionState.timestamp(chapter.start)) - \(VideoCompanionState.timestamp(chapter.end))"
        let base = chapter.summary.isEmpty ? "\(range) \(chapter.title)" : "\(range) \(chapter.title)\n\(chapter.summary)"
        return base + L10n.t("\n点击跳转到该章节", "\nClick to jump to this chapter", lang)
    }

    private func copySubtitles(_ format: VideoSubtitleExport.Format) {
        if let immediate = companion.cachedFormattedSubtitles(format: format) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(immediate.text, forType: .string)
            flashSubtitleFeedback(L10n.t("已复制 \(immediate.cueCount) 句 ✓", "Copied \(immediate.cueCount) lines ✓", lang))
            return
        }
        guard !exportingSubtitles else { return }
        exportingSubtitles = true
        Task { @MainActor in
            defer { exportingSubtitles = false }
            guard let result = await companion.exportSubtitles(format: format) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result.text, forType: .string)
            flashSubtitleFeedback(L10n.t("已复制 \(result.cueCount) 句 ✓", "Copied \(result.cueCount) lines ✓", lang))
        }
    }

    private func flashSubtitleFeedback(_ message: String) {
        subtitleFeedbackTask?.cancel()
        subtitleCopyFeedback = message
        subtitleFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            subtitleCopyFeedback = nil
        }
    }

    private func saveSubtitles(_ format: VideoSubtitleExport.Format, ext: String) {
        guard !exportingSubtitles else { return }
        exportingSubtitles = true
        Task { @MainActor in
            defer { exportingSubtitles = false }
            guard let result = await companion.exportSubtitles(format: format) else { return }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = sanitizedSubtitleFilename(result.title, ext: ext)
            if let ut = UTType(filenameExtension: ext) {
                panel.allowedContentTypes = [ut, .plainText]
            }
            panel.canCreateDirectories = true
            if panel.runModal() == .OK, let dest = panel.url {
                try? result.text.write(to: dest, atomically: true, encoding: .utf8)
                flashSubtitleFeedback(L10n.t("已保存 .\(ext) ✓", "Saved .\(ext) ✓", lang))
            }
        }
    }

    private func sanitizedSubtitleFilename(_ title: String, ext: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let clean = title.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = clean.isEmpty ? "subtitles" : String(clean.prefix(80))
        return "\(stem).\(ext)"
    }
}
