import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Quick work on shelf files. Originals are never touched; results are new files.
enum FileTools {
    enum ImageFormat: String, CaseIterable {
        case jpg, png, heic

        var type: UTType {
            switch self {
            case .jpg: return .jpeg
            case .png: return .png
            case .heic: return .heic
            }
        }
    }

    static let smallSide = 1920

    static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .svg)
    }

    static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    /// A copy whose longest side is at most 1920 pixels. Nil when that would
    /// not make the file smaller.
    static func shrink(_ url: URL, suffix: String, to folder: URL) -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = bitmap(source, longestSide: smallSide) else { return nil }
        let isHEIC = (CGImageSourceGetType(source) as String?) == UTType.heic.identifier
        let format: ImageFormat = isHEIC ? .heic : hasAlpha(image) ? .png : .jpg
        let name = url.deletingPathExtension().lastPathComponent + " " + suffix
        guard let result = write(image, format, quality: 0.75, properties: properties(source), name: name, to: folder) else { return nil }
        guard size(result) < size(url) else {
            try? FileManager.default.removeItem(at: result)
            return nil
        }
        return result
    }

    static func convert(_ url: URL, to format: ImageFormat, in folder: URL) -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = bitmap(source, longestSide: nil) else { return nil }
        return write(image, format, quality: 0.9, properties: properties(source),
                     name: url.deletingPathExtension().lastPathComponent, to: folder)
    }

    /// One PDF from PDFs and images, in the given order. Nil if any of them
    /// can't be read, rather than leaving pages out silently.
    static func makePDF(_ urls: [URL], name: String, in folder: URL) -> URL? {
        let result = PDFDocument()
        for url in urls {
            if isPDF(url) {
                guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else { return nil }
                for index in 0..<document.pageCount {
                    guard let page = document.page(at: index)?.copy() as? PDFPage else { return nil }
                    result.insert(page, at: result.pageCount)
                }
            } else {
                guard let image = NSImage(contentsOf: url), let page = PDFPage(image: image) else { return nil }
                result.insert(page, at: result.pageCount)
            }
        }
        guard result.pageCount > 0 else { return nil }
        let target = free(name, "pdf", in: folder)
        return result.write(to: target) ? target : nil
    }

    /// "Name.jpg", or "Name 2.jpg" when that is taken.
    static func free(_ name: String, _ ext: String, in folder: URL) -> URL {
        var url = folder.appendingPathComponent("\(name).\(ext)"), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) \(n).\(ext)")
            n += 1
        }
        return url
    }

    // MARK: - Pixels

    /// Upright pixels, scaled down if asked and never up.
    private static func bitmap(_ source: CGImageSource, longestSide: Int?) -> CGImage? {
        let info = properties(source)
        guard let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let full = max(width, height)
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longestSide ?? full, full)
        ] as CFDictionary)
    }

    private static func properties(_ source: CGImageSource) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    private static func write(_ image: CGImage, _ format: ImageFormat, quality: Double, properties: [CFString: Any],
                              name: String, to folder: URL) -> URL? {
        var image = image
        if format == .jpg, hasAlpha(image) {
            // JPEG has no transparency; without this it turns black.
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            context.setFillColor(.white)
            context.fill(all)
            context.draw(image, in: all)
            guard let flat = context.makeImage() else { return nil }
            image = flat
        }
        // Keep when and where a photo was taken; the rotation is already applied.
        var kept: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality, kCGImagePropertyOrientation: 1]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary] { kept[key] = properties[key] }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            kept[kCGImagePropertyTIFFDictionary] = tiff
        }
        let target = free(name, format.rawValue, in: folder)
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, format.type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, kept as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: target)
            return nil
        }
        return target
    }

    private static func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }
}
