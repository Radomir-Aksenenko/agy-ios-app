import Foundation
import Photos
import UIKit

final class MediaCache: @unchecked Sendable {
    static let shared = MediaCache()

    private let imageCache = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private let cacheDir: URL

    private init() {
        imageCache.countLimit = 120
        imageCache.totalCostLimit = 80 * 1024 * 1024
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
        cacheDir = caches.appendingPathComponent("AgyMediaCache", isDirectory: true)
        try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    private func diskURL(conversationID: String, item: MediaItem) -> URL {
        let safeExt = (item.name as NSString).pathExtension
        let fileName = safeExt.isEmpty ? "\(conversationID)_\(item.id)" : "\(conversationID)_\(item.id).\(safeExt)"
        return cacheDir.appendingPathComponent(fileName)
    }

    func loadImage(client: AgyAPIClient, conversationID: String, item: MediaItem) async throws -> UIImage {
        let key = "\(conversationID)/\(item.relativePath)" as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        let fileURL = try await fetchToDisk(client: client, conversationID: conversationID, item: item)
        let data = try Data(contentsOf: fileURL)
        guard let img = UIImage(data: data) else {
            throw APIError.decodingError("Cannot decode image")
        }
        imageCache.setObject(img, forKey: key, cost: data.count)
        return img
    }

    func fetchToDisk(client: AgyAPIClient, conversationID: String, item: MediaItem, forceRefresh: Bool = false) async throws -> URL {
        let dst = diskURL(conversationID: conversationID, item: item)
        if !forceRefresh && fileManager.fileExists(atPath: dst.path) {
            return dst
        }
        let data = try await client.downloadMediaData(conversationID: conversationID, relativePath: item.relativePath)
        try data.write(to: dst, options: .atomic)
        return dst
    }

    func cacheSizeBytes() -> Int64 {
        guard let files = try? fileManager.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return files.reduce(Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    func clearCache() {
        imageCache.removeAllObjects()
        try? fileManager.removeItem(at: cacheDir)
        try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    static func saveImageToPhotos(_ image: UIImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw APIError.transportError("Photo Library access denied. Enable it in iOS Settings.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    static func saveVideoToPhotos(fileURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw APIError.transportError("Photo Library access denied. Enable it in iOS Settings.")
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
        }
    }
}
