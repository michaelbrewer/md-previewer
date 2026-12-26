import CoreGraphics
import Foundation
import ImageIO
import os
import UniformTypeIdentifiers
import WebKit

public struct LocalImageAsset: Sendable, Equatable {
    public let url: URL
    public let mime: String

    public init(url: URL, mime: String) {
        self.url = url
        self.mime = mime
    }
}

public enum LocalImageLoader {
    public static let scheme = "mdlocal"
    public static let linkScheme = "mdlink"
    public static let maxPixelSize = 1920
    public static let maxSVGBytes = 2 * 1024 * 1024
    public static let maxRasterFileBytes = 25 * 1024 * 1024
    public static let maxImagesPerDocument = 30
    public static let maxLinksPerDocument = 500

    public static let allowedMarkdownExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn",
    ]

    public static let allowedRasterMIMEs: Set<String> = [
        "image/png",
        "image/jpeg",
        "image/gif",
        "image/webp",
        "image/avif",
    ]

    public static let allowedImageMIMEs: Set<String> = allowedRasterMIMEs.union(["image/svg+xml"])

    /// Resolves `relativePath` (after percent-decoding and symlink resolution) relative to `baseDirectory`
    /// and verifies it is a readable regular file strictly inside `allowedRoot`.
    private static func resolveContainedRegularFile(
        relativePath: String,
        relativeTo baseDirectory: URL,
        allowedRoot: URL
    ) -> (url: URL, size: Int)? {
        let decoded = relativePath.removingPercentEncoding ?? relativePath
        let root = allowedRoot.resolvingSymlinksInPath().standardizedFileURL
        let candidate = baseDirectory
            .appendingPathComponent(decoded)
            .resolvingSymlinksInPath()
            .standardizedFileURL

        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else {
            return nil
        }

        guard FileManager.default.isReadableFile(atPath: candidate.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: candidate.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              let size = attrs[.size] as? Int else {
            return nil
        }
        return (candidate, size)
    }

    /// Validates that `relativePath` resolves (after stripping `#fragment`/`?query` and resolving symlinks)
    /// to a readable, allowed image file inside `baseDirectory` within size limits.
    public static func resolveSafeAsset(relativePath: String, in baseDirectory: URL) -> LocalImageAsset? {
        let pathOnly = String(relativePath.prefix(while: { $0 != "#" && $0 != "?" }))
        guard !pathOnly.isEmpty,
              !pathOnly.contains("://"),
              !pathOnly.hasPrefix("/") else {
            return nil
        }

        guard let (candidate, size) = resolveContainedRegularFile(
            relativePath: pathOnly,
            relativeTo: baseDirectory,
            allowedRoot: baseDirectory
        ), size > 0 else {
            return nil
        }

        guard let mime = UTType(filenameExtension: candidate.pathExtension)?.preferredMIMEType,
              allowedImageMIMEs.contains(mime) else {
            return nil
        }

        let limit = (mime == "image/svg+xml") ? maxSVGBytes : maxRasterFileBytes
        guard size <= limit else {
            return nil
        }

        return LocalImageAsset(url: candidate, mime: mime)
    }

    /// Returns the real user home directory (`/Users/<name>`) even inside an App Sandbox,
    /// where `FileManager.default.homeDirectoryForCurrentUser` points to the container `Data/` folder.
    public static func realUserHomeDirectory() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Validates that a relative Markdown link (e.g. `foo.md`, `./sub/doc.md`, `../other.md#sec`)
    /// resolves (after symlink resolution) to a readable Markdown file inside `allowedRoot`.
    /// Returns the resolved file URL and optional `#fragment`.
    public static func resolveSafeMarkdownLink(
        relativeHref: String,
        relativeTo baseDirectory: URL,
        allowedRoot: URL? = nil
    ) -> (url: URL, fragment: String?)? {
        let trimmed = relativeHref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), !trimmed.hasPrefix("/") else {
            return nil
        }

        // Split off optional `#fragment` and `?query`.
        let hashIdx = trimmed.firstIndex(of: "#")
        let beforeHash = hashIdx.map { String(trimmed[..<$0]) } ?? trimmed
        let rawFragment = hashIdx.map { String(trimmed[trimmed.index(after: $0)...]) }
        let fragment = (rawFragment?.isEmpty == false) ? rawFragment : nil

        let pathOnly = String(beforeHash.prefix(while: { $0 != "?" }))
        guard !pathOnly.isEmpty, !pathOnly.contains(":") else {
            return nil
        }

        guard let (candidate, _) = resolveContainedRegularFile(
            relativePath: pathOnly,
            relativeTo: baseDirectory,
            allowedRoot: allowedRoot ?? realUserHomeDirectory()
        ) else {
            return nil
        }

        guard allowedMarkdownExtensions.contains(candidate.pathExtension.lowercased()) else {
            return nil
        }

        return (candidate, fragment)
    }

    /// Loads image bytes for serving via `WKURLSchemeHandler`.
    /// Oversized raster images (> `maxPixelSize` px) are downscaled via `CGImageSource` to prevent
    /// Quick Look jetsam OOM kills while keeping Retina crispness.
    public static func loadImageData(for asset: LocalImageAsset) -> (data: Data, mime: String)? {
        // Keep SVGs and animated GIFs untouched.
        if asset.mime == "image/svg+xml" || asset.mime == "image/gif" {
            guard let data = try? Data(contentsOf: asset.url) else { return nil }
            return (data, asset.mime)
        }

        guard let source = CGImageSourceCreateWithURL(asset.url as CFURL, nil) else {
            guard let data = try? Data(contentsOf: asset.url) else { return nil }
            return (data, asset.mime)
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0

        if max(width, height) <= maxPixelSize {
            guard let data = try? Data(contentsOf: asset.url) else { return nil }
            return (data, asset.mime)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            guard let data = try? Data(contentsOf: asset.url) else { return nil }
            return (data, asset.mime)
        }

        let hasAlpha: Bool
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            hasAlpha = false
        default:
            hasAlpha = true
        }

        let outType: UTType = hasAlpha ? .png : .jpeg
        let outMime = hasAlpha ? "image/png" : "image/jpeg"
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutableData, outType.identifier as CFString, 1, nil) else {
            return nil
        }

        let encodeProps: [CFString: Any] = hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(destination, cgImage, encodeProps as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return (mutableData as Data, outMime)
    }
}

/// Serves pre-validated local images registered in `allowedImages` via `mdlocal://img/<token>`.
/// Tokens are opaque integers mapped during rendering so the handler never parses arbitrary paths.
@MainActor
public final class LocalImageSchemeHandler: NSObject, WKURLSchemeHandler {
    public var allowedImages: [String: LocalImageAsset] = [:]
    private var nextRequestID: UInt64 = 0
    private var activeTasks: [ObjectIdentifier: (id: UInt64, task: any WKURLSchemeTask)] = [:]
    // Serializes image decoding/downscaling so large galleries stay under Quick Look's jetsam limit.
    private let loaderQueue = DispatchQueue(
        label: "io.github.michaelbrewer.md-previewer.image-loader",
        qos: .userInitiated
    )
    private let pendingIDs = OSAllocatedUnfairLock(initialState: Set<UInt64>())

    public override init() {
        super.init()
    }

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        let objID = ObjectIdentifier(urlSchemeTask)
        nextRequestID &+= 1
        let requestID = nextRequestID
        activeTasks[objID] = (requestID, urlSchemeTask)

        guard let url = urlSchemeTask.request.url,
              url.scheme == LocalImageLoader.scheme,
              url.host == "img" else {
            fail(objID)
            return
        }

        let token = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let asset = allowedImages[token] else {
            fail(objID)
            return
        }

        pendingIDs.withLock { _ = $0.insert(requestID) }
        let pending = pendingIDs
        loaderQueue.async { [weak self] in
            guard self != nil, pending.withLock({ $0.remove(requestID) != nil }) else { return }
            let loaded = LocalImageLoader.loadImageData(for: asset)
            Task { @MainActor [weak self] in
                guard let self,
                      let entry = self.activeTasks[objID],
                      entry.id == requestID else { return }
                self.activeTasks.removeValue(forKey: objID)
                let task = entry.task
                guard let (data, mime) = loaded else {
                    task.didFailWithError(URLError(.fileDoesNotExist))
                    return
                }
                let response = URLResponse(
                    url: url,
                    mimeType: mime,
                    expectedContentLength: data.count,
                    textEncodingName: nil
                )
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            }
        }
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        let objID = ObjectIdentifier(urlSchemeTask)
        if let requestID = activeTasks.removeValue(forKey: objID)?.id {
            pendingIDs.withLock { _ = $0.remove(requestID) }
        }
    }

    private func fail(_ objID: ObjectIdentifier) {
        guard let entry = activeTasks.removeValue(forKey: objID) else { return }
        entry.task.didFailWithError(URLError(.resourceUnavailable))
    }
}

/// Weak proxy preventing WKWebViewConfiguration -> WKURLSchemeHandler retain cycles.
@MainActor
final class WeakURLSchemeHandler: NSObject, WKURLSchemeHandler {
    private weak var target: (any WKURLSchemeHandler)?

    init(_ target: any WKURLSchemeHandler) {
        self.target = target
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let target else {
            urlSchemeTask.didFailWithError(URLError(.cancelled))
            return
        }
        target.webView(webView, start: urlSchemeTask)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        target?.webView(webView, stop: urlSchemeTask)
    }
}
