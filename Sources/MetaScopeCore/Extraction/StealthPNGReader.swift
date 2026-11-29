import CoreGraphics
import Foundation
import ImageIO

public struct StealthExtractionResult: Sendable {
    public let mode: String
    public let payload: String
}

/// Decodes hidden LSB metadata embedded by NovelAI and the sd-webui-stealth-pnginfo / ComfyUI stealth nodes.
/// Supports:
/// - `stealth_pnginfo` (Alpha channel LSB, UTF-8)
/// - `stealth_pngcomp` (Alpha channel LSB, gzip-compressed UTF-8)
/// - `stealth_rgbinfo` (RGB channels LSB, UTF-8)
/// - `stealth_rgbcomp` (RGB channels LSB, gzip-compressed UTF-8)
public enum StealthPNGReader {
    private static let alphaPlainSig = Array("stealth_pnginfo".utf8)
    private static let alphaCompSig = Array("stealth_pngcomp".utf8)
    private static let rgbPlainSig = Array("stealth_rgbinfo".utf8)
    private static let rgbCompSig = Array("stealth_rgbcomp".utf8)

    public static func extract(from imageData: Data) -> StealthExtractionResult? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return extract(from: cgImage)
    }

    public static func extract(from cgImage: CGImage) -> StealthExtractionResult? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0, width * height <= 64_000_000 else { return nil }

        // Extract raw RGBA pixels directly from data provider when possible to avoid premultiplication
        // corrupting RGB values on transparent pixels; fallback to unpremultiplied CGContext.
        guard let rgba = extractUnpremultipliedRGBA(from: cgImage) else { return nil }

        // 1. Check Alpha channel LSB (1 bit per pixel, column-major)
        if let result = decodeAlphaLSB(rgba: rgba, width: width, height: height) {
            return result
        }

        // 2. Check RGB channels LSB (3 bits per pixel, column-major)
        if let result = decodeRGBLSB(rgba: rgba, width: width, height: height) {
            return result
        }

        return nil
    }

    private static func extractUnpremultipliedRGBA(from cgImage: CGImage) -> [UInt8]? {
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)

        // If the CGImage is already 8-bpc non-premultiplied RGBA/RGB, read its exact raw bytes!
        if cgImage.bitsPerComponent == 8,
           let provider = cgImage.dataProvider,
           let rawCFData = provider.data {
            let rawLength = CFDataGetLength(rawCFData)
            let bpp = cgImage.bitsPerPixel / 8
            let srcBytesPerRow = cgImage.bytesPerRow
            let alphaInfo = cgImage.alphaInfo
            if let ptr = CFDataGetBytePtr(rawCFData),
               rawLength >= height * srcBytesPerRow,
               (alphaInfo == .last || alphaInfo == .none || alphaInfo == .noneSkipLast),
               (bpp == 3 || bpp == 4) {
                for y in 0..<height {
                    let srcRow = y * srcBytesPerRow
                    let dstRow = y * bytesPerRow
                    for x in 0..<width {
                        let s = srcRow + x * bpp
                        let d = dstRow + x * 4
                        buffer[d] = ptr[s]
                        buffer[d + 1] = ptr[s + 1]
                        buffer[d + 2] = ptr[s + 2]
                        buffer[d + 3] = bpp == 4 ? ptr[s + 3] : 255
                    }
                }
                return buffer
            }
        }

        // Fallback: render into an RGBA context (CGContext only supports premultipliedLast for RGBA,
        // which preserves alpha LSB accurately and RGB LSB when alpha == 255)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    private static func decodeAlphaLSB(rgba: [UInt8], width: Int, height: Int) -> StealthExtractionResult? {
        // Need at least (15 bytes sig + 4 bytes length) * 8 = 152 bits
        let totalPixels = width * height
        guard totalPixels >= 152 else { return nil }

        var reader = BitReader(capacityBits: 152)
        var x = 0
        var y = 0

        func nextAlphaBit() -> UInt8? {
            guard x < width else { return nil }
            let idx = (y * width + x) * 4 + 3
            let bit = rgba[idx] & 1
            y += 1
            if y == height {
                y = 0
                x += 1
            }
            return bit
        }

        // Read 15-byte magic signature
        for _ in 0..<(15 * 8) {
            guard let bit = nextAlphaBit() else { return nil }
            reader.append(bit: bit)
        }
        let sigBytes = reader.bytes
        let isCompressed: Bool
        let modeName: String
        if sigBytes == alphaPlainSig {
            isCompressed = false
            modeName = "stealth_pnginfo"
        } else if sigBytes == alphaCompSig {
            isCompressed = true
            modeName = "stealth_pngcomp"
        } else {
            return nil
        }

        // Read 32-bit big-endian bit length
        var lenReader = BitReader(capacityBits: 32)
        for _ in 0..<32 {
            guard let bit = nextAlphaBit() else { return nil }
            lenReader.append(bit: bit)
        }
        let bitLength = readUInt32BE(lenReader.bytes)
        let remainingBits = totalPixels - 152
        guard bitLength > 0, bitLength % 8 == 0, Int(bitLength) <= remainingBits, bitLength <= 64 * 1024 * 1024 else {
            return nil
        }

        var payloadReader = BitReader(capacityBits: Int(bitLength))
        for _ in 0..<Int(bitLength) {
            guard let bit = nextAlphaBit() else { return nil }
            payloadReader.append(bit: bit)
        }

        return finalizePayload(Data(payloadReader.bytes), isCompressed: isCompressed, mode: modeName)
    }

    private static func decodeRGBLSB(rgba: [UInt8], width: Int, height: Int) -> StealthExtractionResult? {
        let totalBits = width * height * 3
        guard totalBits >= 152 else { return nil }

        var x = 0
        var y = 0
        var channel = 0

        func nextRGBBit() -> UInt8? {
            guard x < width else { return nil }
            let idx = (y * width + x) * 4 + channel
            let bit = rgba[idx] & 1
            channel += 1
            if channel == 3 {
                channel = 0
                y += 1
                if y == height {
                    y = 0
                    x += 1
                }
            }
            return bit
        }

        // Read 15-byte magic signature
        var sigReader = BitReader(capacityBits: 15 * 8)
        for _ in 0..<(15 * 8) {
            guard let bit = nextRGBBit() else { return nil }
            sigReader.append(bit: bit)
        }
        let sigBytes = sigReader.bytes
        let isCompressed: Bool
        let modeName: String
        if sigBytes == rgbPlainSig {
            isCompressed = false
            modeName = "stealth_rgbinfo"
        } else if sigBytes == rgbCompSig {
            isCompressed = true
            modeName = "stealth_rgbcomp"
        } else {
            return nil
        }

        var lenReader = BitReader(capacityBits: 32)
        for _ in 0..<32 {
            guard let bit = nextRGBBit() else { return nil }
            lenReader.append(bit: bit)
        }
        let bitLength = readUInt32BE(lenReader.bytes)
        let remainingBits = totalBits - 152
        guard bitLength > 0, bitLength % 8 == 0, Int(bitLength) <= remainingBits, bitLength <= 64 * 1024 * 1024 else {
            return nil
        }

        var payloadReader = BitReader(capacityBits: Int(bitLength))
        for _ in 0..<Int(bitLength) {
            guard let bit = nextRGBBit() else { return nil }
            payloadReader.append(bit: bit)
        }

        return finalizePayload(Data(payloadReader.bytes), isCompressed: isCompressed, mode: modeName)
    }

    private static func finalizePayload(_ raw: Data, isCompressed: Bool, mode: String) -> StealthExtractionResult? {
        let finalData: Data
        if isCompressed {
            guard let decompressed = ZlibHelper.decompress(raw) else { return nil }
            finalData = decompressed
        } else {
            finalData = raw
        }

        guard let text = String(data: finalData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        return StealthExtractionResult(mode: mode, payload: text)
    }

    private static func readUInt32BE(_ bytes: [UInt8]) -> UInt32 {
        guard bytes.count >= 4 else { return 0 }
        return (UInt32(bytes[0]) << 24)
            | (UInt32(bytes[1]) << 16)
            | (UInt32(bytes[2]) << 8)
            | UInt32(bytes[3])
    }

    private struct BitReader {
        var bytes: [UInt8]
        private var currentByte: UInt8 = 0
        private var bitCount: Int = 0

        init(capacityBits: Int) {
            self.bytes = []
            self.bytes.reserveCapacity((capacityBits + 7) / 8)
        }

        mutating func append(bit: UInt8) {
            currentByte = (currentByte << 1) | (bit & 1)
            bitCount += 1
            if bitCount == 8 {
                bytes.append(currentByte)
                currentByte = 0
                bitCount = 0
            }
        }
    }
}
