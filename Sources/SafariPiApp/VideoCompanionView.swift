import SafariPiCore
import SwiftUI

/// Dedicated native progress component. Future markers carry no tooltip/answer preview.
/// Revealed moments remain selectable and available after rewinding, without seeking the video.
struct VideoCompanionView: View {
    @ObservedObject var companion: ReadingCompanion
    let tab: TrackedTabInfo?
    let modelName: String
    @State private var selectedMomentID: String?

    private var site: VideoSite? { tab.flatMap { VideoSite.detect($0.url) } ?? companion.videoSite }
    private var permitted: Bool { (tab?.url ?? companion.currentURL).map { companion.allowsVideoPreparation($0) } ?? false }
    private var progress: VideoCompanionState { companion.videoProgress }
    private var selected: VideoCompanionState.Moment? {
        progress.moments.first { $0.id == selectedMomentID } ?? progress.mostRecentMoment
    }
    var body: some View {
        if companion.videoActivated, tab?.url == companion.currentURL, let site {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle").foregroundStyle(SafaPiTheme.accent)
                    Text("一起看 " + site.rawValue).safapiFont(.body, weight: .medium)
                    Spacer(minLength: 0)
                    if permitted && companion.hasVideo {
                        Button {
                            companion.videoDanmakuEnabled.toggle()
                        } label: {
                            Text(companion.videoDanmakuEnabled ? "AI弹幕开" : "AI弹幕关")
                                .safapiFont(.small)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(companion.videoDanmakuEnabled ? SafaPiTheme.userCard : SafaPiTheme.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("仅在本机视频画面叠加本地 AI 弹幕，不向视频网站发送真实弹幕")
                    }
                    if permitted && companion.hasVideo && !progress.planID.isEmpty {
                        Text(VideoCompanionState.timestamp(progress.currentTime) + (progress.duration.map { " / " + VideoCompanionState.timestamp($0) } ?? ""))
                            .safapiFont(.small).monospacedDigit().foregroundStyle(SafaPiTheme.muted)
                    }
                }
                if !permitted {
                    Text(companion.paused ? "视频读取已暂停。" : "开启本站读取后，自动检测播放器与已有字幕。")
                        .safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                } else if !companion.videoTimelineEnabled {
                    Text("视频进度提示已关闭，可在设置中开启。")
                        .safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                } else {
                    if let duration = progress.duration, duration > 0 { progressBar(duration: duration) }
                    Text(companion.videoStatus).safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                    if !progress.moments.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(progress.moments) { moment in
                                    Button { selectedMomentID = moment.id } label: {
                                        Text(VideoCompanionState.timestamp(moment.start))
                                            .safapiFont(.small).monospacedDigit().padding(.horizontal, 7).padding(.vertical, 3)
                                            .background(selected?.id == moment.id ? SafaPiTheme.userCard : SafaPiTheme.surface, in: Capsule())
                                    }.buttonStyle(.plain).help("查看已展开的提示，不改变播放位置")
                                }
                            }
                        }
                    }
                    if let selected {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(sourceLabel(selected.source)).safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                                Spacer(minLength: 0)
                                Button("飘弹幕") {
                                    Task { _ = await companion.sendLocalDanmaku(text: selected.message) }
                                }
                                .buttonStyle(.plain)
                                .safapiFont(.small)
                                .foregroundStyle(SafaPiTheme.accent)
                                .help("把这条已展开提示以纯本地 AI 弹幕飘过当前视频画面")
                            }
                            Text(selected.message).safapiFont().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(SafaPiTheme.assistantCard, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityElement(children: .combine)
                    }
                    OriginalCaptionReferenceView(reference: companion.originalCaptions, open: { companion.onOpenReference?($0) })
                    Text("视频准备：" + ReadingCompanion.videoPreparationModel).safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                    if !companion.videoAIEnabled {
                        Button("开启视频自动摘要与时间提示") { companion.videoAIEnabled = true }
                            .controlSize(.small).safapiFont(.small)
                        Text("使用 \(ReadingCompanion.videoPreparationModel) 发送有限视频字幕证据。到点提醒只在本机触发；可在设置关闭。")
                            .safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                    } else if !companion.proactiveStatus.isEmpty {
                        Text(companion.proactiveStatus).safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                    }
                }
            }
            .padding(10)
            .background(SafaPiTheme.tint, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(SafaPiTheme.assistantBorder, lineWidth: 1))
            .padding(.horizontal, 10).padding(.bottom, 7)
            .onChange(of: progress.planID) { _, _ in selectedMomentID = nil }
            .onChange(of: progress.mostRecentMomentID) { _, id in selectedMomentID = id }
        }
    }
    private func progressBar(duration: Double) -> some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let fraction = min(1, max(0, progress.currentTime / duration))
            ZStack(alignment: .leading) {
                Capsule().fill(SafaPiTheme.line).frame(height: 3)
                Capsule().fill(SafaPiTheme.accent.opacity(0.65)).frame(width: width * fraction, height: 3)
                ForEach(progress.points) { point in
                    let seen = progress.moments.contains { $0.id == point.id }
                    Button { if seen { selectedMomentID = point.id } } label: {
                        Circle().fill(seen ? SafaPiTheme.accent : SafaPiTheme.surface)
                            .overlay(Circle().stroke(SafaPiTheme.accent.opacity(seen ? 1 : 0.45), lineWidth: 1))
                            .frame(width: seen ? 8 : 6, height: seen ? 8 : 6)
                            .frame(width: 16, height: 18)
                    }
                    .buttonStyle(.plain).disabled(!seen)
                    .accessibilityLabel((seen ? "已展开提示 " : "尚未到达的提示 ") + VideoCompanionState.timestamp(point.start))
                    .offset(x: min(width - 16, max(0, width * (point.start / duration) - 8)))
                }
                Circle().fill(SafaPiTheme.accent).frame(width: 5, height: 5).offset(x: max(0, width * fraction - 2.5)).allowsHitTesting(false)
            }.frame(height: 18)
        }.frame(height: 18)
    }
    private func sourceLabel(_ raw: String) -> String {
        switch raw {
        case "model precomputed": return "AI 提前准备的提示"
        case "existing chapter": return "视频已有章节"
        default: return "已播放的字幕摘录"
        }
    }
}
