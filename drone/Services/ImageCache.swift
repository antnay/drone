//
//  ImageCache.swift
//  drone
//
//  Created by Anthony on 5/19/26.
//

import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

actor ImageCacheManager {
    static let shared = ImageCacheManager()

    /// Capped "master" size (in pixels) fetched from the server and stored once
    /// per id on disk. 600px covers the largest on-screen use (the 280pt album
    /// detail header at 2× retina = 560px) with headroom; all smaller sizes are
    /// downsampled from this in memory. Callers pass this to `coverArtURL(size:)`.
    static let masterSize = 600

    private let cache = NSCache<NSString, NSImage>()
    private let cacheDir: URL
    // Coalesces concurrent misses: a fast scroll can enqueue several `.task`s for
    // the same art before the first download finishes. Keyed by "id@pixelSize"
    // so a grid thumbnail and the full-size detail art never share a task.
    private var inFlight: [String: Task<NSImage, Error>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheDir = caches.appendingPathComponent("CoverArt", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        // Bound memory so a large library can't balloon the in-memory cache.
        // `totalCostLimit` is a byte budget; we charge each image its decoded
        // pixel size (see `cost(of:)`), so these two limits work together.
        cache.countLimit = 150
        cache.totalCostLimit = 64 * 1024 * 1024  // 64 MB of decoded pixels
    }

    /// Returns a downsampled cover-art image for `id`, consulting
    /// **memory → disk → network** in that order. `fetch` is only invoked on a
    /// full miss (nothing in memory, nothing on disk), so scrolling a card
    /// offscreen and back hits the memory cache and never re-downloads.
    ///
    /// - Parameters:
    ///   - id: cover-art id (Subsonic `coverArt`).
    ///   - pixelSize: target max pixel dimension for the thumbnail. Grid cards
    ///     pass ~2× their point width × backing scale; detail art passes a
    ///     larger value. The cache key incorporates this so different sizes of
    ///     the same art don't collide.
    ///   - fetch: closure that performs the actual network download of the
    ///     original art bytes. Owned by the caller (so `Server` stays the HTTP
    ///     layer) but invoked by the manager *after* the cache checks miss.
    func image(
        for id: String,
        pixelSize: Int,
        fetch: @escaping @Sendable () async throws -> Data
    ) async throws -> NSImage {
        let key = "\(id)@\(pixelSize)"

        // 1. Memory cache — the hot path during scrolling.
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        // Coalesce: if another task is already resolving this exact key, await it
        // instead of kicking off a duplicate download + decode.
        if let existing = inFlight[key] {
            return try await existing.value
        }

        let task = Task<NSImage, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.resolve(id: id, key: key, pixelSize: pixelSize, fetch: fetch)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }

        return try await task.value
    }

    /// Miss path: disk master (downsampled on read) → network.
    /// Separated out so the `inFlight` bookkeeping in `image(for:…)` stays tidy.
    ///
    /// Cancellation note: this runs inside the unstructured `Task` created by
    /// `image(for:…)`, which does NOT inherit the caller's `.task` cancellation.
    /// A load that's been coalesced (and any caller that scrolls offscreen
    /// mid-flight) therefore runs to completion and populates the cache rather
    /// than being cancelled. That's intentional here: the work is bounded (one
    /// capped-master download + downsample), the result is cached for the likely
    /// re-appearance, and honoring per-awaiter cancellation would complicate the
    /// in-flight coalescing. So there are deliberately no `checkCancellation`
    /// calls below — their presence before was dead code that implied otherwise.
    ///
    /// Disk caching strategy — "capped master": we store exactly ONE JPEG per id
    /// on disk, fetched at a capped master size (see `fetch`, which requests
    /// ~600px) rather than the server's full-resolution original. All smaller
    /// sizes (grid thumbnails, transport art, etc.) are derived by downsampling
    /// that master in memory. This means: one disk file per album, one network
    /// hit per album, and no full-res originals wasting disk/decode time. If a
    /// caller ever asks for more pixels than the master has, ImageIO upscales —
    /// crispness at the 280pt detail header from a 600px master is fine.
    private func resolve(
        id: String,
        key: String,
        pixelSize: Int,
        fetch: @escaping @Sendable () async throws -> Data
    ) async throws -> NSImage {
        let fileURL = cacheDir.appendingPathComponent("\(id).jpg")

        // Disk master present → downsample to the requested size in memory.
        if let diskData = try? Data(contentsOf: fileURL) {
            if let img = downsample(data: diskData, pixelSize: pixelSize) {
                store(img, key: key)
                return img
            }
        }

        // 3. Network — only reached on a genuine miss. `fetch` returns the capped
        // master bytes.
        let masterData = try await fetch()

        // Persist the single master so future sizes reuse it without a
        // re-download. Best-effort: a failed disk write shouldn't fail the fetch.
        try? masterData.write(to: fileURL)

        guard let img = downsample(data: masterData, pixelSize: pixelSize) else {
            throw URLError(.cannotDecodeContentData)
        }
        store(img, key: key)
        return img
    }

    /// Downsamples `data` to a thumbnail bounded by `pixelSize` using ImageIO.
    /// This decodes off the main thread (`shouldCacheImmediately`) and caps the
    /// decoded pixel count, which both cuts memory and removes the main-thread
    /// decode hitch that plain `NSImage(data:)` causes while scrolling.
    private func downsample(data: Data, pixelSize: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, options as CFDictionary
        ) else {
            return nil
        }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }

    /// Stores an image in the memory cache, charging its decoded byte size so
    /// `totalCostLimit` can evict by real memory pressure rather than count.
    private func store(_ image: NSImage, key: String) {
        cache.setObject(image, forKey: key as NSString, cost: cost(of: image))
    }

    private func cost(of image: NSImage) -> Int {
        guard let rep = image.representations.first else { return 0 }
        // 4 bytes/pixel (RGBA) is a safe upper bound for the decoded footprint.
        return rep.pixelsWide * rep.pixelsHigh * 4
    }

    func clearCache() throws {
        cache.removeAllObjects()
        let files = try FileManager.default.contentsOfDirectory(
            at: cacheDir, includingPropertiesForKeys: nil
        )
        for file in files {
            try FileManager.default.removeItem(at: file)
        }
    }
}
