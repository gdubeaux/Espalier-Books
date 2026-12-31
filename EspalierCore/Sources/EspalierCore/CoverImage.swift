import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CoverImage {
    private static let maxPixels = 150_000_000
    private static let maxSide = 3000

    /// A small version for display. Returns `nil` for anything that isn't a sensible image.
    public static func thumbnail(from data: Data, maxSide: Int) -> CGImage? {
        guard let source = source(for: data) else { return nil }
        return scaled(source, maxSide: maxSide)
    }

    private static func source(for data: Data) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let size = size(of: source), size.width > 0, size.height > 0,
              size.width <= maxPixels / size.height
        else { return nil }
        return source
    }

    private static func size(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }

    private static func scaled(_ source: CGImageSource, maxSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ] as CFDictionary)
    }

    static func type(forMediaType mediaType: String) -> UTType? {
        switch mediaType {
        case "image/jpeg", "image/jpg": .jpeg
        case "image/png": .png
        case "image/gif": .gif
        default: nil
        }
    }

    /// The image in the wanted format. The original bytes are kept if they already fit.
    static func encoded(_ data: Data, as type: UTType) throws -> Data {
        guard let source = source(for: data), let size = size(of: source) else {
            throw EspalierError.invalidEdit("The new cover isn’t an image Espalier Books can read.")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let isUpright = (properties?[kCGImagePropertyOrientation] as? Int ?? 1) == 1
        if CGImageSourceGetType(source) as String? == type.identifier, isUpright, max(size.width, size.height) <= maxSide {
            return data
        }
        let output = NSMutableData()
        guard let image = scaled(source, maxSide: min(max(size.width, size.height), maxSide)),
              let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { throw EspalierError.invalidEdit("The new cover isn’t an image Espalier Books can read.") }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw EspalierError.invalidEdit("The new cover couldn’t be converted.")
        }
        return output as Data
    }
}
