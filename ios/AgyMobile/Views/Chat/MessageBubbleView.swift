import SwiftUI
import UIKit

struct MessageBubbleView: View {
    let message: ChatMessage
    let conversationID: String?
    let apiClient: AgyAPIClient?
    let onSelectMedia: (MediaItem) -> Void

    @State private var showThinking = false

    var body: some View {
        if message.isUser {
            userMessageView
        } else {
            assistantMessageView
        }
    }

    private var userMessageView: some View {
        HStack {
            Spacer(minLength: 42)
            VStack(alignment: .trailing, spacing: 8) {
                MarkdownContentView(text: message.content, isUserBubble: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(AgyTheme.userBubble, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = message.content
                            AgyTheme.hapticLight()
                        } label: {
                            Label("Copy Message", systemImage: "doc.on.doc")
                        }
                    }

                if let refs = message.mediaRefs, !refs.isEmpty {
                    inlineMediaStrip(refs)
                }
            }
        }
    }

    private var assistantMessageView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let thinking = message.thinking, !thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            showThinking.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "brain.head.profile")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("Reasoning")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: showThinking ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(AgyTheme.bgSecondary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if showThinking {
                        Text(thinking)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AgyTheme.bgSecondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            if let calls = message.toolCalls, !calls.isEmpty {
                ToolCallsDisclosureView(toolCalls: calls)
            }

            if !message.content.isEmpty {
                MarkdownContentView(text: message.content, isUserBubble: false)
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = message.content
                            AgyTheme.hapticLight()
                        } label: {
                            Label("Copy Response", systemImage: "doc.on.doc")
                        }
                    }
            } else if message.isStreaming == true {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Thinking...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            if let refs = message.mediaRefs, !refs.isEmpty {
                inlineMediaStrip(refs)
            }

            if message.isStreaming != true {
                HStack(spacing: 12) {
                    if let model = message.model, !model.isEmpty {
                        Text(model)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if let total = message.usage?.totalTokens, total > 0 {
                        Text("\(total) tok")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    if !message.content.isEmpty {
                        Button {
                            UIPasteboard.general.string = message.content
                            AgyTheme.hapticLight()
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func inlineMediaStrip(_ items: [MediaItem]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(items) { item in
                    Button {
                        onSelectMedia(item)
                    } label: {
                        if item.isImage, let convID = conversationID, let client = apiClient {
                            AuthenticatedMediaThumbnail(
                                client: client,
                                conversationID: convID,
                                item: item,
                                size: CGSize(width: 148, height: 112)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AgyTheme.border, lineWidth: 0.75)
                            )
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: item.iconName)
                                    .foregroundStyle(AgyTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(formatByteCount(item.sizeBytes))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(AgyTheme.bgSecondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AgyTheme.border, lineWidth: 0.75)
                            )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct AuthenticatedMediaThumbnail: View {
    let client: AgyAPIClient
    let conversationID: String
    let item: MediaItem
    var size: CGSize = CGSize(width: 120, height: 120)

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            AgyTheme.bgSecondary
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else if failed {
                VStack(spacing: 4) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                    Text(item.name)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: size.width, height: size.height)
        .task(id: item.id) {
            do {
                image = try await MediaCache.shared.loadImage(
                    client: client,
                    conversationID: conversationID,
                    item: item
                )
            } catch {
                failed = true
            }
        }
    }
}
