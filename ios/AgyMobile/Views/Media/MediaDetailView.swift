import AVKit
import SwiftUI
import UIKit

struct MediaDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let conversationID: String
    let item: MediaItem
    let allMedia: [MediaItem]
    let apiClient: AgyAPIClient

    @State private var currentItem: MediaItem
    @State private var loadedImage: UIImage?
    @State private var loadedText: String?
    @State private var localFileURL: URL?
    @State private var player: AVPlayer?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var statusToast: String?
    @State private var showShareSheet = false
    @State private var showQuickLook = false

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0

    init(conversationID: String, item: MediaItem, allMedia: [MediaItem], apiClient: AgyAPIClient) {
        self.conversationID = conversationID
        self.item = item
        self.allMedia = allMedia
        self.apiClient = apiClient
        _currentItem = State(initialValue: item)
    }

    private var imageSiblings: [MediaItem] {
        allMedia.filter(\.isImage)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                (currentItem.isImage || currentItem.isVideo ? Color.black : AgyTheme.bgPrimary)
                    .ignoresSafeArea()

                contentBody

                if let statusToast {
                    VStack {
                        Spacer()
                        Text(statusToast)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 24)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle(currentItem.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if currentItem.isImage || currentItem.isVideo {
                        Button {
                            Task { await saveToPhotos() }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .disabled(localFileURL == nil && loadedImage == nil)
                    }
                    Button {
                        if localFileURL != nil {
                            showShareSheet = true
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(localFileURL == nil)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let localFileURL {
                    ShareSheet(items: [localFileURL])
                }
            }
            .sheet(isPresented: $showQuickLook) {
                if let localFileURL {
                    QuickLookPreview(url: localFileURL)
                }
            }
            .task(id: currentItem.id) {
                await loadCurrentItem()
            }
            .onDisappear {
                player?.pause()
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading {
            ProgressView("Downloading \(formatByteCount(currentItem.sizeBytes))...")
                .tint(AgyTheme.accent)
                .foregroundStyle(currentItem.isImage || currentItem.isVideo ? .white : .primary)
        } else if let errorMessage {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(AgyTheme.warning)
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button("Retry") {
                    Task { await loadCurrentItem() }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if currentItem.isImage, let img = loadedImage {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ScrollView([.horizontal, .vertical], showsIndicators: false) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(
                                width: geo.size.width * zoomScale,
                                height: geo.size.height * zoomScale
                            )
                            .gesture(
                                MagnifyGesture()
                                    .onChanged { value in
                                        let next = lastZoomScale * value.magnification
                                        zoomScale = min(max(next, 1.0), 5.0)
                                    }
                                    .onEnded { _ in
                                        lastZoomScale = zoomScale
                                    }
                            )
                            .onTapGesture(count: 2) {
                                withAnimation(.spring(duration: 0.25)) {
                                    if zoomScale > 1.1 {
                                        zoomScale = 1.0
                                        lastZoomScale = 1.0
                                    } else {
                                        zoomScale = 2.5
                                        lastZoomScale = 2.5
                                    }
                                }
                            }
                    }
                }

                if imageSiblings.count > 1 {
                    imageStripSwitcher
                }
            }
        } else if (currentItem.isVideo || currentItem.isAudio), let player {
            VideoPlayer(player: player)
                .ignoresSafeArea(edges: .bottom)
        } else if currentItem.isMarkdown, let text = loadedText {
            ScrollView {
                MarkdownContentView(text: text)
                    .padding(16)
            }
        } else if currentItem.isCode, let text = loadedText {
            ScrollView([.horizontal, .vertical]) {
                Text(text)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(spacing: 16) {
                Image(systemName: currentItem.iconName)
                    .font(.system(size: 52))
                    .foregroundStyle(AgyTheme.accent)
                Text(currentItem.name)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("\(currentItem.relativePath) · \(formatByteCount(currentItem.sizeBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button {
                        showQuickLook = true
                    } label: {
                        Label("Preview", systemImage: "eye.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        showShareSheet = true
                    } label: {
                        Label("Save / Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(24)
        }
    }

    private var imageStripSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(imageSiblings) { sib in
                    Button {
                        zoomScale = 1.0
                        lastZoomScale = 1.0
                        currentItem = sib
                    } label: {
                        AuthenticatedMediaThumbnail(
                            client: apiClient,
                            conversationID: conversationID,
                            item: sib,
                            size: CGSize(width: 54, height: 54)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(sib.id == currentItem.id ? AgyTheme.accent : Color.white.opacity(0.25), lineWidth: sib.id == currentItem.id ? 2.5 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color.black.opacity(0.75))
    }

    private func loadCurrentItem() async {
        isLoading = true
        errorMessage = nil
        loadedImage = nil
        loadedText = nil
        player?.pause()
        player = nil

        do {
            let fileURL = try await MediaCache.shared.fetchToDisk(
                client: apiClient,
                conversationID: conversationID,
                item: currentItem
            )
            localFileURL = fileURL

            if currentItem.isImage {
                loadedImage = try await MediaCache.shared.loadImage(
                    client: apiClient,
                    conversationID: conversationID,
                    item: currentItem
                )
            } else if currentItem.isVideo || currentItem.isAudio {
                player = AVPlayer(url: fileURL)
            } else if currentItem.isMarkdown || currentItem.isCode {
                let data = try Data(contentsOf: fileURL)
                loadedText = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func saveToPhotos() async {
        do {
            if currentItem.isImage, let img = loadedImage {
                try await MediaCache.saveImageToPhotos(img)
                AgyTheme.hapticSuccess()
                flashToast("Saved image to Photos")
            } else if currentItem.isVideo, let url = localFileURL {
                try await MediaCache.saveVideoToPhotos(fileURL: url)
                AgyTheme.hapticSuccess()
                flashToast("Saved video to Photos")
            }
        } catch {
            flashToast(error.localizedDescription)
        }
    }

    private func flashToast(_ msg: String) {
        withAnimation { statusToast = msg }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation {
                if statusToast == msg { statusToast = nil }
            }
        }
    }
}
