import Foundation
import zlib

public enum ZlibHelper {
    /// Decompresses zlib (RFC 1950), gzip (RFC 1952), or raw deflate data.
    /// Passing `windowBits = MAX_WBITS + 32` auto-detects both zlib and gzip headers.
    public static func decompress(_ data: Data, maxOutputBytes: Int = 64 * 1024 * 1024) -> Data? {
        guard !data.isEmpty else { return nil }

        // First try automatic zlib + gzip detection (MAX_WBITS + 32)
        if let result = inflate(data, windowBits: MAX_WBITS + 32, maxOutputBytes: maxOutputBytes) {
            return result
        }
        // Fallback: raw deflate (-MAX_WBITS)
        return inflate(data, windowBits: -MAX_WBITS, maxOutputBytes: maxOutputBytes)
    }

    /// Compresses data in gzip format (used by tests and utilities).
    public static func gzipCompress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }

        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            MAX_WBITS + 16,
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data(capacity: max(64, data.count / 2))
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var ret: Int32 = Z_OK
            repeat {
                ret = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
            } while ret == Z_OK
            return ret
        }

        return status == Z_STREAM_END ? output : nil
    }

    /// Compresses data in standard zlib format (used by PNG zTXt/iTXt tests).
    public static func zlibCompress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return Data() }

        var stream = z_stream()
        let initStatus = deflateInit_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        var output = Data(capacity: max(64, data.count / 2))
        let chunkSize = 16_384
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var ret: Int32 = Z_OK
            repeat {
                ret = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return deflate(&stream, Z_FINISH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
            } while ret == Z_OK
            return ret
        }

        return status == Z_STREAM_END ? output : nil
    }

    private static func inflate(_ data: Data, windowBits: Int32, maxOutputBytes: Int) -> Data? {
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            windowBits,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 32_768
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let result: Int32 = data.withUnsafeBytes { rawInput in
            guard let basePtr = rawInput.bindMemory(to: Bytef.self).baseAddress else {
                return Z_DATA_ERROR
            }
            stream.next_in = UnsafeMutablePointer(mutating: basePtr)
            stream.avail_in = uInt(data.count)

            var status: Int32 = Z_OK
            while status == Z_OK {
                status = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        return Z_MEM_ERROR
                    }
                    output.append(contentsOf: buffer[0..<produced])
                }
                if status == Z_BUF_ERROR && produced == 0 {
                    break
                }
            }
            return status
        }

        if result == Z_STREAM_END || (!output.isEmpty && result == Z_OK) {
            return output
        }
        return nil
    }
}
