import SwiftUI
import UIKit

struct PalmiAttachmentGallery: View {
    enum Presentation: Equatable { case composer, message }
    let attachments: [PalmiChatAttachment]
    let presentation: Presentation
    let resolvedURL: (PalmiChatAttachment) -> URL?
    let onTap: (PalmiChatAttachment) -> Void
    var onRemove: ((PalmiChatAttachment) -> Void)? = nil

    private let side: CGFloat = 120

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    let url = resolvedURL(attachment)
                    let remove = onRemove.map { action in { action(attachment) } }
                    ZStack(alignment: .topTrailing) {
                        Button { onTap(attachment) } label: {
                            Group {
                                if attachment.source != .filePicker || PalmiFilePresentation.resolve(name: attachment.name).isRasterImage {
                                    PalmiAttachmentImageTile(attachment: attachment, url: url, side: side)
                                } else {
                                    VStack(alignment: .leading, spacing: 4) {
                                        PalmiFileIcon(name: attachment.name, size: 23)
                                        Spacer(minLength: 0)
                                        Text(verbatim: (attachment.name as NSString).deletingPathExtension)
                                            .font(.body)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                            .truncationMode(.tail)
                                    }
                                    .padding(12)
                                    .frame(width: side, height: side, alignment: .leading)
                                }
                            }
                            .frame(width: side, height: side)
                            .background(Color(uiColor: .secondarySystemBackground))
                            .clipShape(.rect(cornerRadius: 18))
                            .contentShape(.rect(cornerRadius: 18))
                        }
                        .accessibilityLabel(PalmiL10n.tr("attachment.openOriginal", attachment.name))
                        if let remove {
                            Button(action: remove) {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 23, height: 23)
                                    .background(.black.opacity(0.5), in: .circle)
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityLabel(PalmiL10n.tr("attachment.remove") + " " + attachment.name)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .defaultScrollAnchor(presentation == .message ? .trailing : .leading, for: .alignment)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct PalmiAttachmentImageTile: View {
    let attachment: PalmiChatAttachment
    let url: URL?
    let side: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: UIImage?
    @State private var failed = false

    private var pixelSize: Int { Int(ceil(side * displayScale)) }
    private var requestID: String { "\(attachment.id)|\(url?.path ?? "")|\(pixelSize)" }

    var body: some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            } else if failed {
                VStack(spacing: 4) {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                    Text(PalmiL10n.tr("attachment.previewUnavailable")).font(.caption2)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: side, height: side)
        .task(id: requestID) {
            thumbnail = nil
            failed = false
            guard let url else { failed = true; return }
            let result = await PalmiAttachmentThumbnailStore.shared.thumbnail(url: url, maxPixel: pixelSize)
            guard !Task.isCancelled else { return }
            if let result {
                thumbnail = UIImage(cgImage: result.cgImage)
            } else {
                failed = true
            }
        }
    }
}
