import SwiftUI
import UIKit

struct RemoteMediaSheet: View {
    @Environment(\.dismiss) private var dismiss
    let items: [ExtractedWebMedia]

    @State private var selected: ExtractedWebMedia?
    @State private var toast: String?
    @State private var shareFileURL: URL?

    private let columns = [
        GridItem(.adaptive(minimum: 108), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                if items.isEmpty {
                    ContentUnavailableView(
                        "No Images Found",
                        systemImage: "photo.on.rectangle.angled",
                        description: Text("Scroll to the images in your chat and tap Media again to extract and save them natively.")
                    )
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(items) { item in
                                if let uiImage = UIImage(data: item.data) {
                                    Button {
                                        selected = item
                                    } label: {
                                        Image(uiImage: uiImage)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 112, height: 112)
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .stroke(AgyTheme.border, lineWidth: 0.75)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                    }
                }

                if let toast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.82), in: Capsule())
                            .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("Chat Media (\(items.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $selected) { item in
                RemoteImageDetailView(item: item)
            }
            .sheet(isPresented: Binding(
                get: { shareFileURL != nil },
                set: { if !$0 { shareFileURL = nil } }
            )) {
                if let url = shareFileURL {
                    ShareSheet(items: [url])
                }
            }
        }
    }
}

private struct RemoteImageDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let item: ExtractedWebMedia

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var toast: String?
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if let img = UIImage(data: item.data) {
                    GeometryReader { geo in
                        ScrollView([.horizontal, .vertical], showsIndicators: false) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width * zoomScale, height: geo.size.height * zoomScale)
                                .gesture(
                                    MagnifyGesture()
                                        .onChanged { val in
                                            zoomScale = min(max(lastZoomScale * val.magnification, 1.0), 5.0)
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
                }

                if let toast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        if let img = UIImage(data: item.data) {
                            Task {
                                do {
                                    try await MediaCache.saveImageToPhotos(img)
                                    AgyTheme.hapticSuccess()
                                    flash("Saved to Photos")
                                } catch {
                                    flash(error.localizedDescription)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }

                    Button {
                        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
                        try? item.data.write(to: tmp, options: .atomic)
                        shareURL = tmp
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    ShareSheet(items: [shareURL])
                }
            }
        }
    }

    private func flash(_ msg: String) {
        withAnimation { toast = msg }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation { if toast == msg { toast = nil } }
        }
    }
}
