import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MetadataStripperError: LocalizedError {
    case unreadableImage
    case destinationCreationFailed
    case finalizeFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableImage: return "Could not decode the source image."
        case .destinationCreationFailed: return "Could not create the output image file."
        case .finalizeFailed: return "Could not finalize the metadata-stripped image."
        }
    }
}

public enum MetadataStripper {
    /// Re-encodes pixel data into a clean PNG or JPEG without any text chunks, EXIF, XMP, or stealth LSB data.
    public static func stripMetadata(from sourceData: Data, to destinationURL: URL, outputType: UTType = .png) throws {
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MetadataStripperError.unreadableImage
        }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let cleanImage: CGImage
        if let ctx = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) {
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            // Normalize alpha 254 -> 255 and clear RGB LSBs if stealth metadata was present
            let hasStealth = StealthPNGReader.extract(from: cgImage) != nil
            if hasStealth {
                var hasRealTransparency = false
                for i in stride(from: 3, to: buffer.count, by: 4) {
                    if buffer[i] < 254 {
                        hasRealTransparency = true
                        break
                    }
                }
                if !hasRealTransparency {
                    for i in stride(from: 3, to: buffer.count, by: 4) {
                        buffer[i] = 255
                    }
                }
                // Clear LSB of R/G/B in first 64 pixels to invalidate any RGB stealth header imperceptibly
                let limit = min(buffer.count, 64 * 4)
                for i in stride(from: 0, to: limit, by: 4) {
                    buffer[i] &= 0xFE
                    buffer[i + 1] &= 0xFE
                    buffer[i + 2] &= 0xFE
                }
            }

            cleanImage = ctx.makeImage() ?? cgImage
        } else {
            cleanImage = cgImage
        }

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            outputType.identifier as CFString,
            1,
            nil
        ) else {
            throw MetadataStripperError.destinationCreationFailed
        }

        let options: [CFString: Any]
        if outputType == .jpeg {
            options = [kCGImageDestinationLossyCompressionQuality: 0.95]
        } else {
            options = [:]
        }

        CGImageDestinationAddImage(destination, cleanImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MetadataStripperError.finalizeFailed
        }
    }
}
