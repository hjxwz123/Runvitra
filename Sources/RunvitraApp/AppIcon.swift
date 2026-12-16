import AppKit
import ImageIO
import UniformTypeIdentifiers
import RunvitraCore

/// 只修改运行时的图标，不改写已签名的应用包。
enum AppIconChoice: String, CaseIterable, Identifiable {
    case wave = "AppIcon", pearl = "Pearl", sunset = "Sunset", classic = "Classic", custom = "Custom"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .wave: return L("流光")
        case .pearl: return L("月白")
        case .sunset: return L("晚霞")
        case .classic: return L("经典")
        case .custom: return L("自定义")
        }
    }

    @MainActor private static var previews: [AppIconChoice: NSImage] = [:]

    @MainActor var preview: NSImage {
        if let image = Self.previews[self] { return image }
        let image = load(preview: true) ?? AppIconChoice.wave.load() ?? NSImage()
        Self.previews[self] = image
        return image
    }

    @MainActor static func invalidateCustomPreview() { previews[.custom] = nil }

    @MainActor func load(preview: Bool = false) -> NSImage? {
        if self == .custom {
            guard let url = CustomIcon.fileURL, let cg = CustomIcon.thumbnail(url, maxSize: preview ? 128 : 1024) else { return nil }
            let side: CGFloat = preview ? 64 : 512
            return NSImage(cgImage: cg, size: NSSize(width: side, height: side))
        }
        let url = self == .wave
            ? Bundle.main.url(forResource: rawValue, withExtension: "icns")
            : Bundle.main.url(forResource: rawValue + (preview ? "Preview" : ""), withExtension: "png", subdirectory: "IconVariants")
        guard let url, let image = NSImage(contentsOf: url) else { return nil }
        // 1024 像素的图标在 Retina 屏上对应 512 点，避免 Dock 再放大一倍。
        if self != .wave { image.size = NSSize(width: preview ? 64 : 512, height: preview ? 64 : 512) }
        return image
    }
}

/// 只保留一份本地 PNG 副本。导入后不再依赖原文件路径或访问授权。
enum CustomIcon {
    static let maximumSourceBytes = 32 * 1024 * 1024
    static let maximumImages = 64
    static let maximumSidePixels = 16_384
    static let maximumPixelCount = 80_000_000

    static var isAvailable: Bool {
        guard let fileURL else { return false }
        return thumbnail(fileURL, maxSize: 128) != nil
    }

    static let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first?.appendingPathComponent("Runvitra/CustomIcon.png")

    static func thumbnail(_ url: URL, maxSize: Int) -> CGImage? {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let bytes = (attributes[.size] as? NSNumber)?.intValue,
              bytes <= Self.maximumSourceBytes else { return nil }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let sourceType = CGImageSourceGetType(source) as String?,
              let type = UTType(sourceType), (type.conforms(to: .image) || type == .icns),
              CGImageSourceGetCount(source) > 0, CGImageSourceGetCount(source) <= Self.maximumImages else { return nil }
        var index = 0
        if type.conforms(to: .heic) {
            // HEIC 容器可能含多个图像，优先读取用户在相册中选定的主图。
            let primary = CGImageSourceGetPrimaryImageIndex(source)
            if primary < CGImageSourceGetCount(source) { index = primary }
        } else if type == .icns {
            // ICNS 的第一张可能只有 16 像素。
            var best = 0
            for i in 0..<CGImageSourceGetCount(source) {
                let meta = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
                if let w = meta?[kCGImagePropertyPixelWidth] as? Int, w > best { index = i; best = w }
            }
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        guard let width = props?[kCGImagePropertyPixelWidth] as? Int,
              let height = props?[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= Self.maximumSidePixels, height <= Self.maximumSidePixels,
              width <= Self.maximumPixelCount / height else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    static func save(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let side = 1024
        guard let fileURL, let image = thumbnail(url, maxSize: side),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // 保持宽高比，透明填充，不裁切、不拉伸。只编码像素，不复制位置等原始元数据。
        let scale = CGFloat(side) / CGFloat(max(image.width, image.height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
        let data = NSMutableData()
        guard let square = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(dest, square, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (data as Data).write(to: fileURL, options: .atomic)
    }
}
