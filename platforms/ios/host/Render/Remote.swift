// `<image src="https://...">`: the load with URLSession, the decode with ImageIO (downsampled, turned as the EXIF data says), the
// memory cache, and the three looks. The rules and the disk cache are in Core/ImageCache.swift. The Android twin is Images.kt.
import ImageIO
import SwiftUI
import UIKit

private enum ImageError: Error { case refused(String) }

@MainActor
enum RemoteImages {
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 << 20
        return cache
    }()
    /// The downloads in flight: one for a URL.
    private static var flights: [String: Task<Data, Error>] = [:]
    nonisolated private static let disk = ImageDisk(dir: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("boink-images"))
    /// No URLCache and no cookies: the disk cache above is the only one.
    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    static func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }

    /// The image of `src` for a box in points (nil: no limit on that side); nil when it cannot be had. Its size in points is the
    /// size in pixels of the original.
    static func load(_ src: String, key: String, boxWidth: Double?, boxHeight: Double?, scale: Double) async -> UIImage? {
        if let image = cached(key) { return image }
        do {
            let data = try await bytes(src)
            guard let (image, pixels) = await decode(data, boxWidth: boxWidth.map { $0 * scale }, boxHeight: boxHeight.map { $0 * scale }) else {
                disk.drop(src)
                throw ImageError.refused("not an image")
            }
            note(src, "\(pixels.width)x\(pixels.height) of \(Int(image.size.width))x\(Int(image.size.height))")
            memory.setObject(image, forKey: key as NSString, cost: pixels.width * pixels.height * 4)
            return image
        } catch {
            // The text of a system error quotes the whole URL: its domain and code only.
            note(src, (error as? ImageError).map { "\($0)" } ?? "\((error as NSError).domain) \((error as NSError).code)")
            return nil
        }
    }

    /// Only an app of the simulator is a debug build: the host of a device logs no image URL.
    #if targetEnvironment(simulator)
    nonisolated private static let debug = true
    #else
    nonisolated private static let debug = false
    #endif

    nonisolated private static func note(_ src: String, _ what: String) {
        guard let line = ImageRules.logLine(debug: debug, src, what) else { return }
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    private static func bytes(_ src: String) async throws -> Data {
        if let flight = flights[src] { return try await flight.value }
        let flight = Task { try await fetch(src) }
        flights[src] = flight
        defer { flights[src] = nil }
        return try await flight.value
    }

    nonisolated private static func fetch(_ src: String) async throws -> Data {
        if let data = disk.read(src) { return data }
        guard let url = ImageRules.remoteURL(src) else { throw ImageError.refused("not an http or https URL") }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw ImageError.refused("status \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        guard data.count <= ImageRules.maxBytes else { throw ImageError.refused("over \(ImageRules.maxBytes) bytes") }
        if !ImageRules.noStore(http.value(forHTTPHeaderField: "Cache-Control")) { disk.write(src, data) }
        return data
    }

    /// Off the main thread, as the download is.
    nonisolated private static func decode(_ data: Data, boxWidth: Double?, boxHeight: Double?) async -> (UIImage, (width: Int, height: Int))? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? Int, var height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // The orientations 5 to 8 turn the image a quarter.
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { (width, height) = (height, width) }
        let side = ImageRules.decodeSide(width: width, height: height, boxWidth: boxWidth, boxHeight: boxHeight)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return (UIImage(cgImage: cg, scale: CGFloat(cg.width) / CGFloat(width), orientation: .up), (cg.width, cg.height))
    }
}

/// While `src` loads the image of `placeholder` shows, or nothing; a load that fails shows a broken-image mark. A new load of a URL
/// that failed asks the server again.
struct RemoteImageView: View {
    let node: NodeModel
    let src: String
    @Environment(\.displayScale) private var scale
    /// The last load that ended, by its key; a nil image is a failure.
    @State private var loaded: (key: String, image: UIImage?)?

    private func side(_ name: String) -> Double? {
        guard case .length(let length)? = node.prop(name) else { return nil }
        switch length {
        case .fixed(let n), .atMost(let n): return Double(n)
        default: return nil
        }
    }

    private var box: (width: Double?, height: Double?) {
        let box = (width: side("width"), height: side("height"))
        // No size attribute limits it: the screen does.
        if box.width == nil && box.height == nil {
            let screen = UIScreen.main.bounds.size
            return (Double(screen.width), Double(screen.height))
        }
        return box
    }

    var body: some View {
        let box = self.box
        let key = "\(box.width ?? 0)x\(box.height ?? 0) \(src)"
        let sized = node.attrs["width"] != nil || node.attrs["height"] != nil
        let done = loaded?.key == key ? loaded : nil
        let image = done?.image ?? RemoteImages.cached(key)
        let name = node.attrs["aria-label"] ?? ""
        Group {
            if let image {
                // With no size attribute the image has its natural size, or less when its place is smaller.
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: sized ? nil : image.size.width, maxHeight: sized ? nil : image.size.height)
            } else if done != nil {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if let placeholder = node.attrs["placeholder"], let own = ImageView.named(placeholder) {
                if sized { own.resizable().scaledToFit() } else { own }
            } else {
                Color.clear.frame(width: sized ? nil : 0, height: sized ? nil : 0)
            }
        }
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityHidden(name.isEmpty)
        .task(id: key) {
            if src.isEmpty || RemoteImages.cached(key) != nil { return }
            let image = await RemoteImages.load(src, key: key, boxWidth: box.width, boxHeight: box.height, scale: Double(scale))
            if !Task.isCancelled { loaded = (key, image) }
        }
    }
}
