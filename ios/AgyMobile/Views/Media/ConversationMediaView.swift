import SwiftUI

enum MediaCategoryFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case images = "Images"
    case docs = "Artifacts"
    case files = "Files"

    var id: String { rawValue }
}

struct ConversationMediaView: View {
    @Environment(\.dismiss) private var dismiss

    let conversationID: String
    let conversationTitle: String
    let apiClient: AgyAPIClient

    @State private var media: [MediaItem]
    @State private var filter: MediaCategoryFilter = .all
    @State private var selectedItem: MediaItem?
    @State private var isRefreshing = false

    init(conversationID: String, conversationTitle: String, initialMedia: [MediaItem], apiClient: AgyAPIClient) {
        self.conversationID = conversationID
        self.conversationTitle = conversationTitle
        self.apiClient = apiClient
        _media = State(initialValue: initialMedia)
    }

    private var filteredMedia: [MediaItem] {
        switch filter {
        case .all: return media
        case .images: return media.filter { $0.isImage || $0.isVideo }
        case .docs: return media.filter { $0.isMarkdown || $0.isPDF }
        case .files: return media.filter { !$0.isImage && !$0.isVideo && !$0.isMarkdown }
        }
    }

    private let columns = [
        GridItem(.adaptive(minimum: 108), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Category", selection: $filter) {
                    ForEach(MediaCategoryFilter.allCases) { cat in
                        Text(cat.rawValue).tag(cat)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if filteredMedia.isEmpty {
                    ContentUnavailableView(
                        "No Media Yet",
                        systemImage: "photo.on.rectangle.angled",
                        description: Text("Images, videos, Markdown artifacts, and files generated or uploaded in this conversation appear here.")
                    )
                } else if filter == .images {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(filteredMedia) { item in
                                Button {
                                    selectedItem = item
                                } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        if item.isImage {
                                            AuthenticatedMediaThumbnail(
                                                client: apiClient,
                                                conversationID: conversationID,
                                                item: item,
                                                size: CGSize(width: 112, height: 112)
                                            )
                                        } else {
                                            ZStack {
                                                AgyTheme.bgSecondary
                                                Image(systemName: "play.circle.fill")
                                                    .font(.title)
                                                    .foregroundStyle(AgyTheme.accent)
                                            }
                                            .frame(width: 112, height: 112)
                                        }
                                        Text(formatByteCount(item.sizeBytes))
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.black.opacity(0.6), in: Capsule())
                                            .padding(5)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                    }
                    .refreshable { await reload() }
                } else {
                    List(filteredMedia) { item in
                        Button {
                            selectedItem = item
                        } label: {
                            HStack(spacing: 12) {
                                if item.isImage {
                                    AuthenticatedMediaThumbnail(
                                        client: apiClient,
                                        conversationID: conversationID,
                                        item: item,
                                        size: CGSize(width: 48, height: 48)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                } else {
                                    Image(systemName: item.iconName)
                                        .font(.title3)
                                        .foregroundStyle(AgyTheme.accent)
                                        .frame(width: 48, height: 48)
                                        .background(AgyTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(item.relativePath) · \(formatByteCount(item.sizeBytes))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                    .refreshable { await reload() }
                }
            }
            .navigationTitle("Media & Files")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isRefreshing)
                }
            }
            .sheet(item: $selectedItem) { item in
                MediaDetailView(
                    conversationID: conversationID,
                    item: item,
                    allMedia: media,
                    apiClient: apiClient
                )
            }
            .task {
                await reload()
            }
        }
    }

    private func reload() async {
        isRefreshing = true
        if let updated = try? await apiClient.fetchMedia(conversationID: conversationID) {
            media = updated
        }
        isRefreshing = false
    }
}
