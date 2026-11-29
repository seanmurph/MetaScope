import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct RawContainerData: Sendable {
    public var fileInfo: ImageFileInfo
    public var pngTextChunks: [String: String] = [:]
    public var exifFields: [String: String] = [:]
    public var xmpPackets: [String] = []
    public var xmpFields: [String: String] = [:]
    public var jpegComments: [String] = []
    public var stealthPayload: String?
    public var stealthMode: String?
    public var rawEntries: [RawMetadataEntry] = []
}

public enum BinaryMetadataReader {
    public static func read(from url: URL) throws -> RawContainerData {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let resourceValues = try? url.resourceValues(forKeys: [
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ])
        return read(
            data: data,
            fileName: url.lastPathComponent,
            fileURL: url,
            createdAt: resourceValues?.creationDate,
            modifiedAt: resourceValues?.contentModificationDate
        )
    }

    public static func read(
        data: Data,
        fileName: String = "Clipboard Image",
        fileURL: URL? = nil,
        createdAt: Date? = nil,
        modifiedAt: Date? = nil
    ) -> RawContainerData {
        var format = detectFormat(data: data, fileName: fileName)
        var width = 0
        var height = 0
        var colorSpace: String?
        var bitDepth: Int?
        var hasAlpha = false

        var result = RawContainerData(
            fileInfo: ImageFileInfo(
                fileName: fileName,
                fileURL: fileURL,
                format: format,
                width: 0,
                height: 0,
                fileSizeBytes: Int64(data.count),
                createdAt: createdAt,
                modifiedAt: modifiedAt
            )
        )

        // 1. Inspect via ImageIO for universal image properties + fallback EXIF/TIFF/PNG/IPTC
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            if let uti = CGImageSourceGetType(source) as String? {
                if let type = UTType(uti), let preferred = type.preferredFilenameExtension?.uppercased() {
                    format = preferred == "JPG" ? "JPEG" : preferred
                }
            }
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                if let w = props[kCGImagePropertyPixelWidth] as? Int { width = w }
                if let h = props[kCGImagePropertyPixelHeight] as? Int { height = h }
                if let depth = props[kCGImagePropertyDepth] as? Int { bitDepth = depth }
                if let alpha = props[kCGImagePropertyHasAlpha] as? Bool { hasAlpha = alpha }
                if let profile = props[kCGImagePropertyProfileName] as? String {
                    colorSpace = profile
                } else if let model = props[kCGImagePropertyColorModel] as? String {
                    colorSpace = model
                }
                extractImageIOProperties(props, into: &result)
            }
        }

        // 2. Format-specific binary chunk extraction (preserves custom AI chunks that ImageIO strips)
        if isPNG(data) {
            format = "PNG"
            parsePNG(data: data, into: &result, width: &width, height: &height, bitDepth: &bitDepth, hasAlpha: &hasAlpha)
        } else if isJPEG(data) {
            format = "JPEG"
            parseJPEG(data: data, into: &result)
        } else if isWebP(data) {
            format = "WEBP"
            parseWebP(data: data, into: &result)
        }

        // 3. Check Stealth PNG / Alpha / RGB LSB hidden metadata if standard AI chunks are absent
        //    or for any PNG/WebP (NovelAI & Stealth PNGInfo store metadata in LSBs even alongside PNG chunks)
        if (format == "PNG" || format == "WEBP") && data.count <= 60_000_000 {
            let hasStandardComfy = result.pngTextChunks["prompt"] != nil || result.pngTextChunks["workflow"] != nil
            let hasStandardParams = result.pngTextChunks["parameters"] != nil || result.pngTextChunks["Comment"] != nil
            if !hasStandardComfy && !hasStandardParams {
                if let stealth = StealthPNGReader.extract(from: data) {
                    result.stealthPayload = stealth.payload
                    result.stealthMode = stealth.mode
                    result.rawEntries.append(
                        RawMetadataEntry(
                            source: "Stealth (\(stealth.mode))",
                            key: "stealth_payload",
                            value: stealth.payload,
                            isJSON: looksLikeJSON(stealth.payload)
                        )
                    )
                }
            }
        }

        result.fileInfo = ImageFileInfo(
            fileName: fileName,
            fileURL: fileURL,
            format: format,
            width: width,
            height: height,
            fileSizeBytes: Int64(data.count),
            colorSpace: colorSpace,
            bitDepth: bitDepth,
            hasAlpha: hasAlpha,
            createdAt: createdAt,
            modifiedAt: modifiedAt
        )

        return result
    }

    // MARK: - Format Detection

    private static func isPNG(_ data: Data) -> Bool {
        data.count >= 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47
            && data[4] == 0x0D && data[5] == 0x0A && data[6] == 0x1A && data[7] == 0x0A
    }

    private static func isJPEG(_ data: Data) -> Bool {
        data.count >= 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF
    }

    private static func isWebP(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        return data[0] == 0x52 && data[1] == 0x49 && data[2] == 0x46 && data[3] == 0x46
            && data[8] == 0x57 && data[9] == 0x45 && data[10] == 0x42 && data[11] == 0x50
    }

    private static func detectFormat(data: Data, fileName: String) -> String {
        if isPNG(data) { return "PNG" }
        if isJPEG(data) { return "JPEG" }
        if isWebP(data) { return "WEBP" }
        let ext = URL(fileURLWithPath: fileName).pathExtension.uppercased()
        if !ext.isEmpty { return ext == "JPG" ? "JPEG" : ext }
        return "IMAGE"
    }

    // MARK: - PNG Binary Chunk Parser

    private static func parsePNG(
        data: Data,
        into result: inout RawContainerData,
        width: inout Int,
        height: inout Int,
        bitDepth: inout Int?,
        hasAlpha: inout Bool
    ) {
        var offset = 8
        let total = data.count

        while offset + 12 <= total {
            let length = Int(readUInt32BE(data, at: offset))
            guard length >= 0, offset + 12 + length <= total else { break }

            let typeBytes = data[(offset + 4)..<(offset + 8)]
            let chunkType = String(bytes: typeBytes, encoding: .ascii) ?? ""
            let payloadStart = offset + 8
            let payloadEnd = payloadStart + length
            let payload = data[payloadStart..<payloadEnd]

            switch chunkType {
            case "IHDR":
                if length >= 10 {
                    let w = Int(readUInt32BE(data, at: payloadStart))
                    let h = Int(readUInt32BE(data, at: payloadStart + 4))
                    if width == 0 { width = w }
                    if height == 0 { height = h }
                    if bitDepth == nil { bitDepth = Int(data[payloadStart + 8]) }
                    let colorType = data[payloadStart + 9]
                    if colorType == 4 || colorType == 6 { hasAlpha = true }
                }

            case "tEXt":
                if let nulIndex = payload.firstIndex(of: 0) {
                    let keyData = payload[payloadStart..<nulIndex]
                    let valData = payload[(nulIndex + 1)..<payloadEnd]
                    if let key = String(data: keyData, encoding: .isoLatin1), !key.isEmpty {
                        let val = decodeBestString(valData)
                        storePNGChunk(key: key, value: val, source: "PNG tEXt", into: &result)
                    }
                }

            case "zTXt":
                if let nulIndex = payload.firstIndex(of: 0), nulIndex + 2 <= payloadEnd {
                    let keyData = payload[payloadStart..<nulIndex]
                    let compressionMethod = data[nulIndex + 1]
                    let compressed = Data(payload[(nulIndex + 2)..<payloadEnd])
                    if compressionMethod == 0,
                       let key = String(data: keyData, encoding: .isoLatin1),
                       let decompressed = ZlibHelper.decompress(compressed) {
                        let val = decodeBestString(decompressed)
                        storePNGChunk(key: key, value: val, source: "PNG zTXt", into: &result)
                    }
                }

            case "iTXt":
                parsePNGiTXt(payload: payload, into: &result)

            case "eXIf":
                parseEXIFBlock(Data(payload), into: &result, sourcePrefix: "PNG eXIf")

            case "IEND":
                return

            default:
                break
            }

            offset = payloadEnd + 4 // skip CRC32
        }
    }

    private static func parsePNGiTXt(payload: Data.SubSequence, into result: inout RawContainerData) {
        let start = payload.startIndex
        let end = payload.endIndex
        guard let nul1 = payload.firstIndex(of: 0), nul1 + 3 <= end else { return }
        guard let key = String(data: payload[start..<nul1], encoding: .isoLatin1), !key.isEmpty else { return }

        let compressionFlag = payload[nul1 + 1]
        let compressionMethod = payload[nul1 + 2]
        let langStart = nul1 + 3
        guard let nul2 = payload[langStart..<end].firstIndex(of: 0) else { return }
        let transStart = nul2 + 1
        guard transStart <= end, let nul3 = payload[transStart..<end].firstIndex(of: 0) else { return }

        let textStart = nul3 + 1
        guard textStart <= end else { return }
        let rawTextData = Data(payload[textStart..<end])

        let textData: Data
        if compressionFlag == 1 && compressionMethod == 0 {
            guard let decompressed = ZlibHelper.decompress(rawTextData) else { return }
            textData = decompressed
        } else {
            textData = rawTextData
        }

        let value = decodeBestString(textData)
        if key == "XML:com.adobe.xmp" {
            parseXMP(value, into: &result)
        } else {
            storePNGChunk(key: key, value: value, source: "PNG iTXt", into: &result)
        }
    }

    private static func storePNGChunk(key: String, value: String, source: String, into result: inout RawContainerData) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        result.pngTextChunks[key] = trimmed
        result.rawEntries.append(
            RawMetadataEntry(
                source: source,
                key: key,
                value: trimmed,
                isJSON: looksLikeJSON(trimmed)
            )
        )
    }

    // MARK: - JPEG Segment Parser

    private static func parseJPEG(data: Data, into result: inout RawContainerData) {
        var offset = 2 // skip SOI (FF D8)
        let total = data.count

        while offset + 4 <= total {
            guard data[offset] == 0xFF else { break }
            // Skip padding 0xFF bytes
            while offset < total && data[offset] == 0xFF {
                offset += 1
            }
            guard offset < total else { break }
            let marker = data[offset]
            offset += 1

            // Start of Scan (0xDA) or End of Image (0xD9) -> stop parsing metadata headers
            if marker == 0xDA || marker == 0xD9 {
                break
            }
            // Standalone markers without length
            if (0xD0...0xD7).contains(marker) || marker == 0x01 {
                continue
            }

            guard offset + 2 <= total else { break }
            let segmentLength = Int(readUInt16BE(data, at: offset))
            guard segmentLength >= 2, offset + segmentLength <= total else { break }

            let payloadStart = offset + 2
            let payloadEnd = offset + segmentLength
            let payload = Data(data[payloadStart..<payloadEnd])

            if marker == 0xFE { // COM (Comment)
                let comment = decodeBestString(payload).trimmingCharacters(in: .whitespacesAndNewlines)
                if !comment.isEmpty {
                    result.jpegComments.append(comment)
                    result.rawEntries.append(
                        RawMetadataEntry(
                            source: "JPEG COM",
                            key: "Comment",
                            value: comment,
                            isJSON: looksLikeJSON(comment)
                        )
                    )
                }
            } else if marker == 0xE1 { // APP1 (EXIF or XMP)
                let exifHeader: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00] // "Exif\0\0"
                let xmpHeader = "http://ns.adobe.com/xap/1.0/\0"
                if payload.count > 6 && Array(payload.prefix(6)) == exifHeader {
                    parseEXIFBlock(Data(payload.dropFirst(6)), into: &result, sourcePrefix: "JPEG EXIF")
                } else if let headerData = xmpHeader.data(using: .ascii),
                          payload.starts(with: headerData) {
                    let xmpData = Data(payload.dropFirst(headerData.count))
                    if let xmpString = String(data: xmpData, encoding: .utf8) {
                        parseXMP(xmpString, into: &result)
                    }
                }
            }

            offset = payloadEnd
        }
    }

    // MARK: - WebP RIFF Parser

    private static func parseWebP(data: Data, into result: inout RawContainerData) {
        var offset = 12 // skip "RIFF" + size + "WEBP"
        let total = data.count

        while offset + 8 <= total {
            let fourCC = String(bytes: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let chunkSize = Int(readUInt32LE(data, at: offset + 4))
            let payloadStart = offset + 8
            guard chunkSize >= 0, payloadStart + chunkSize <= total else { break }
            let payload = Data(data[payloadStart..<(payloadStart + chunkSize)])

            switch fourCC {
            case "EXIF":
                let exifHeader: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]
                if payload.count > 6 && Array(payload.prefix(6)) == exifHeader {
                    parseEXIFBlock(Data(payload.dropFirst(6)), into: &result, sourcePrefix: "WebP EXIF")
                } else {
                    parseEXIFBlock(payload, into: &result, sourcePrefix: "WebP EXIF")
                }
            case "XMP ":
                if let xmpString = String(data: payload, encoding: .utf8) {
                    parseXMP(xmpString, into: &result)
                }
            default:
                break
            }

            // RIFF chunks are padded to even byte boundaries
            offset = payloadStart + chunkSize + (chunkSize % 2)
        }
    }

    // MARK: - Custom TIFF / EXIF IFD Parser

    private static func parseEXIFBlock(_ tiff: Data, into result: inout RawContainerData, sourcePrefix: String) {
        guard tiff.count >= 8 else { return }

        let isLittleEndian: Bool
        if tiff[0] == 0x49 && tiff[1] == 0x49 { // "II"
            isLittleEndian = true
        } else if tiff[0] == 0x4D && tiff[1] == 0x4D { // "MM"
            isLittleEndian = false
        } else {
            return
        }

        let magic = readUInt16(tiff, at: 2, littleEndian: isLittleEndian)
        guard magic == 42 else { return }

        let ifd0Offset = Int(readUInt32(tiff, at: 4, littleEndian: isLittleEndian))
        var visitedOffsets: Set<Int> = []
        parseIFD(tiff: tiff, offset: ifd0Offset, littleEndian: isLittleEndian, sourcePrefix: sourcePrefix, visited: &visitedOffsets, into: &result)
    }

    private static func parseIFD(
        tiff: Data,
        offset: Int,
        littleEndian: Bool,
        sourcePrefix: String,
        visited: inout Set<Int>,
        into result: inout RawContainerData
    ) {
        guard offset >= 0, offset + 2 <= tiff.count, !visited.contains(offset) else { return }
        visited.insert(offset)

        let entryCount = Int(readUInt16(tiff, at: offset, littleEndian: littleEndian))
        var cursor = offset + 2

        for _ in 0..<entryCount {
            guard cursor + 12 <= tiff.count else { break }
            let tag = readUInt16(tiff, at: cursor, littleEndian: littleEndian)
            let fieldType = readUInt16(tiff, at: cursor + 2, littleEndian: littleEndian)
            let count = Int(readUInt32(tiff, at: cursor + 4, littleEndian: littleEndian))
            let valueOrOffset = readUInt32(tiff, at: cursor + 8, littleEndian: littleEndian)

            // Sub-IFD pointer: ExifIFDPointer (0x8769)
            if tag == 0x8769 {
                parseIFD(
                    tiff: tiff,
                    offset: Int(valueOrOffset),
                    littleEndian: littleEndian,
                    sourcePrefix: sourcePrefix,
                    visited: &visited,
                    into: &result
                )
                cursor += 12
                continue
            }

            if let tagName = interestingEXIFTagName(tag),
               let rawBytes = readTIFFValueBytes(
                tiff: tiff,
                fieldType: fieldType,
                count: count,
                inlineOffset: cursor + 8,
                valueOffset: Int(valueOrOffset)
               ) {
                let decoded: String?
                if tag == 0x9286 { // UserComment
                    decoded = decodeEXIFUserComment(rawBytes, littleEndian: littleEndian)
                } else if tag == 0x9C9C || tag == 0x9C9E || tag == 0x9C9F { // Windows XP* UTF-16LE
                    decoded = String(data: rawBytes, encoding: .utf16LittleEndian)?
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
                } else {
                    decoded = decodeBestString(rawBytes)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
                }

                if let decoded, !decoded.isEmpty {
                    storeEXIFField(key: tagName, value: decoded, source: sourcePrefix, into: &result)
                }
            }

            cursor += 12
        }
    }

    private static func interestingEXIFTagName(_ tag: UInt16) -> String? {
        switch tag {
        case 0x010E: return "ImageDescription"
        case 0x010F: return "Make"
        case 0x0110: return "Model"
        case 0x0131: return "Software"
        case 0x0132: return "DateTime"
        case 0x013B: return "Artist"
        case 0x8298: return "Copyright"
        case 0x9286: return "UserComment"
        case 0x9C9C: return "XPComment"
        case 0x9C9E: return "XPKeywords"
        case 0x9C9F: return "XPSubject"
        default: return nil
        }
    }

    private static func readTIFFValueBytes(
        tiff: Data,
        fieldType: UInt16,
        count: Int,
        inlineOffset: Int,
        valueOffset: Int
    ) -> Data? {
        let unitSize: Int
        switch fieldType {
        case 1, 2, 6, 7: unitSize = 1 // BYTE, ASCII, SBYTE, UNDEFINED
        case 3, 8: unitSize = 2       // SHORT, SSHORT
        case 4, 9, 11: unitSize = 4   // LONG, SLONG, FLOAT
        case 5, 10, 12: unitSize = 8  // RATIONAL, SRATIONAL, DOUBLE
        default: return nil
        }

        let byteLength = count * unitSize
        guard byteLength > 0, byteLength < 50_000_000 else { return nil }

        if byteLength <= 4 {
            guard inlineOffset + byteLength <= tiff.count else { return nil }
            return Data(tiff[inlineOffset..<(inlineOffset + byteLength)])
        } else {
            guard valueOffset >= 0, valueOffset + byteLength <= tiff.count else { return nil }
            return Data(tiff[valueOffset..<(valueOffset + byteLength)])
        }
    }

    private static func decodeEXIFUserComment(_ data: Data, littleEndian: Bool) -> String? {
        guard !data.isEmpty else { return nil }

        if data.count >= 8 {
            let prefix = data.prefix(8)
            let body = Data(data.dropFirst(8))

            // "ASCII\0\0\0"
            if Array(prefix) == [0x41, 0x53, 0x43, 0x49, 0x49, 0x00, 0x00, 0x00] {
                return decodeBestString(body).trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
            }

            // "UNICODE\0"
            if Array(prefix) == [0x55, 0x4E, 0x49, 0x43, 0x4F, 0x44, 0x45, 0x00] {
                if let str = decodeUnicodeComment(body, littleEndian: littleEndian) {
                    return str.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
                }
            }

            // Undefined 8 zero bytes
            if prefix.allSatisfy({ $0 == 0 }) {
                return decodeBestString(body).trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
            }
        }

        return decodeBestString(data).trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
    }

    private static func decodeUnicodeComment(_ body: Data, littleEndian: Bool) -> String? {
        guard !body.isEmpty else { return nil }

        // Check BOM first
        if body.count >= 2 {
            if body[0] == 0xFE && body[1] == 0xFF {
                return String(data: body.dropFirst(2), encoding: .utf16BigEndian)
            }
            if body[0] == 0xFF && body[1] == 0xFE {
                return String(data: body.dropFirst(2), encoding: .utf16LittleEndian)
            }
        }

        // Heuristic: count zero bytes at even vs odd positions to distinguish UTF-16BE vs UTF-16LE vs accidental UTF-8
        let sampleLen = min(body.count, 256)
        var evenZeros = 0
        var oddZeros = 0
        for i in 0..<sampleLen {
            if body[i] == 0 {
                if i % 2 == 0 { evenZeros += 1 } else { oddZeros += 1 }
            }
        }

        if evenZeros == 0 && oddZeros == 0 {
            // Many AI tools write UTF-8 after "UNICODE\0"
            if let utf8 = String(data: body, encoding: .utf8) {
                return utf8
            }
        }

        if evenZeros > oddZeros * 2 {
            return String(data: body, encoding: .utf16BigEndian)
        } else if oddZeros > evenZeros * 2 {
            return String(data: body, encoding: .utf16LittleEndian)
        }

        let primaryEncoding: String.Encoding = littleEndian ? .utf16LittleEndian : .utf16BigEndian
        let secondaryEncoding: String.Encoding = littleEndian ? .utf16BigEndian : .utf16LittleEndian
        if let str = String(data: body, encoding: primaryEncoding), isReadableText(str) {
            return str
        }
        if let str = String(data: body, encoding: secondaryEncoding), isReadableText(str) {
            return str
        }
        return String(data: body, encoding: .utf8)
    }

    private static func isReadableText(_ text: String) -> Bool {
        let sample = text.prefix(120)
        guard !sample.isEmpty else { return false }
        let printableCount = sample.unicodeScalars.filter { scalar in
            (0x20...0x7E).contains(scalar.value) || scalar == "\n" || scalar == "\r" || scalar == "\t"
                || (0x00A0...0xD7FF).contains(scalar.value)
        }.count
        return Double(printableCount) / Double(sample.unicodeScalars.count) > 0.75
    }

    private static func storeEXIFField(key: String, value: String, source: String, into result: inout RawContainerData) {
        if let existing = result.exifFields[key], existing.count >= value.count {
            return
        }
        result.exifFields[key] = value
        if !result.rawEntries.contains(where: { $0.key == key && $0.value == value }) {
            result.rawEntries.append(
                RawMetadataEntry(
                    source: source,
                    key: key,
                    value: value,
                    isJSON: looksLikeJSON(value)
                )
            )
        }
    }

    // MARK: - XMP Parser

    private static func parseXMP(_ xml: String, into result: inout RawContainerData) {
        let trimmed = xml.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        result.xmpPackets.append(trimmed)

        // Extract common XMP tags safely via regex (handles both element text and rdf:li containers)
        let tagPatterns: [(String, String)] = [
            ("dc:description", #"<dc:description[^>]*>[\s\S]*?<rdf:li[^>]*>([\s\S]*?)</rdf:li>[\s\S]*?</dc:description>"#),
            ("exif:UserComment", #"<exif:UserComment[^>]*>[\s\S]*?<rdf:li[^>]*>([\s\S]*?)</rdf:li>[\s\S]*?</exif:UserComment>"#),
            ("exif:UserComment", #"<exif:UserComment[^>]*>([\s\S]*?)</exif:UserComment>"#),
            ("xmp:CreatorTool", #"<xmp:CreatorTool[^>]*>([\s\S]*?)</xmp:CreatorTool>"#),
            ("xmp:CreatorTool", #"xmp:CreatorTool="([^"]+)""#),
            ("dc:title", #"<dc:title[^>]*>[\s\S]*?<rdf:li[^>]*>([\s\S]*?)</rdf:li>[\s\S]*?</dc:title>"#)
        ]

        for (name, pattern) in tagPatterns {
            if result.xmpFields[name] != nil { continue }
            if let regex = try? NSRegularExpression(pattern: pattern, options: []),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let range = Range(match.range(at: 1), in: trimmed) {
                let unescaped = unescapeXML(String(trimmed[range])).trimmingCharacters(in: .whitespacesAndNewlines)
                if !unescaped.isEmpty && !unescaped.hasPrefix("<rdf:") {
                    result.xmpFields[name] = unescaped
                    result.rawEntries.append(
                        RawMetadataEntry(
                            source: "XMP",
                            key: name,
                            value: unescaped,
                            isJSON: looksLikeJSON(unescaped)
                        )
                    )
                }
            }
        }
    }

    private static func unescapeXML(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#10;", with: "\n")
            .replacingOccurrences(of: "&#xA;", with: "\n")
            .replacingOccurrences(of: "&#13;", with: "\r")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: - ImageIO Properties Fallback

    private static func extractImageIOProperties(_ props: [CFString: Any], into result: inout RawContainerData) {
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let userComment = exif[kCGImagePropertyExifUserComment] as? String, !userComment.isEmpty {
                storeEXIFField(key: "UserComment", value: userComment, source: "EXIF", into: &result)
            }
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            let mappings: [(CFString, String)] = [
                (kCGImagePropertyTIFFImageDescription, "ImageDescription"),
                (kCGImagePropertyTIFFMake, "Make"),
                (kCGImagePropertyTIFFModel, "Model"),
                (kCGImagePropertyTIFFSoftware, "Software"),
                (kCGImagePropertyTIFFArtist, "Artist"),
                (kCGImagePropertyTIFFDateTime, "DateTime")
            ]
            for (cfKey, name) in mappings {
                if let val = tiff[cfKey] as? String, !val.isEmpty {
                    storeEXIFField(key: name, value: val, source: "TIFF", into: &result)
                }
            }
        }
        if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            let mappings: [(CFString, String)] = [
                (kCGImagePropertyPNGDescription, "Description"),
                (kCGImagePropertyPNGComment, "Comment"),
                (kCGImagePropertyPNGSoftware, "Software"),
                (kCGImagePropertyPNGTitle, "Title"),
                (kCGImagePropertyPNGAuthor, "Author")
            ]
            for (cfKey, name) in mappings {
                if let val = png[cfKey] as? String, !val.isEmpty {
                    if result.pngTextChunks[name] == nil {
                        storePNGChunk(key: name, value: val, source: "PNG", into: &result)
                    }
                }
            }
        }
    }

    // MARK: - Binary Helpers

    private static func decodeBestString(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func looksLikeJSON(_ string: String) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt16(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt16 {
        if littleEndian {
            return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
        } else {
            return readUInt16BE(data, at: offset)
        }
    }

    private static func readUInt32(_ data: Data, at offset: Int, littleEndian: Bool) -> UInt32 {
        if littleEndian {
            return readUInt32LE(data, at: offset)
        } else {
            return readUInt32BE(data, at: offset)
        }
    }
}
