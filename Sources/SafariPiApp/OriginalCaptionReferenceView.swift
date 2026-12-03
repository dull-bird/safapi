import SwiftUI

/// References expose source/status, not unaligned future subtitle text.
struct OriginalCaptionReferenceView: View {
    @ObservedObject var reference: OriginalCaptionReference
    let open: (URL) -> Void
    var body: some View {
        if !reference.status.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(reference.status).safapiFont(.small).foregroundStyle(SafaPiTheme.muted).textSelection(.enabled)
                if let doc = reference.document {
                    Text("参考来源：" + (doc.channel ?? "作者未提供") + "，" + (doc.title ?? doc.videoID))
                        .safapiFont(.small).textSelection(.enabled)
                    Button("查看 YouTube 参考来源") { open(doc.sourceURL) }.controlSize(.small)
                } else {
                    ForEach(Array(reference.candidates.prefix(3).enumerated()), id: \.offset) { index, url in
                        Button("核对 YouTube 候选 \(index + 1)") { open(url) }.controlSize(.small)
                    }
                }
            }
        }
    }
}
