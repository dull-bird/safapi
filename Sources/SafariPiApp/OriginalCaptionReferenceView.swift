import SafariPiCore
import SwiftUI

/// References expose source/status, not unaligned future subtitle text.
struct OriginalCaptionReferenceView: View {
    @ObservedObject var reference: OriginalCaptionReference
    let open: (URL) -> Void
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        if !reference.status.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(reference.status).safapiFont(.small).foregroundStyle(SafaPiTheme.muted).textSelection(.enabled)
                if let doc = reference.document {
                    Text(L10n.t("参考来源：", "Reference: ", lang) + (doc.channel ?? L10n.t("作者未提供", "Unknown author", lang)) + L10n.t("，", ", ", lang) + (doc.title ?? doc.videoID))
                        .safapiFont(.small).textSelection(.enabled)
                    Button(L10n.t("查看 YouTube 参考来源", "View YouTube Reference", lang)) { open(doc.sourceURL) }.controlSize(.small)
                } else {
                    ForEach(Array(reference.candidates.prefix(3).enumerated()), id: \.offset) { index, url in
                        Button(L10n.t("核对 YouTube 候选 \(index + 1)", "Check YouTube Candidate \(index + 1)", lang)) { open(url) }.controlSize(.small)
                    }
                }
            }
        }
    }
}
