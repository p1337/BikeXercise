import Foundation
import zlib

enum WeatherGzip {
    static func decode(_ data: Data, maximumBytes: Int) throws -> Data {
        guard maximumBytes > 0 else { throw HistoricalWeatherError.oversized }
        // URLSession can already decode an HTTP Content-Encoding. The caller's
        // JSON/CSV decoder still validates such an uncompressed response.
        guard data.starts(with: [0x1f, 0x8b]) else {
            guard data.count <= maximumBytes else { throw HistoricalWeatherError.oversized }
            return data
        }
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw HistoricalWeatherError.compression
        }
        defer { inflateEnd(&stream) }
        var output = Data()
        try data.withUnsafeBytes { input in
            guard let base = input.bindMemory(to: Bytef.self).baseAddress, data.count <= Int(UInt32.max) else {
                throw HistoricalWeatherError.oversized
            }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(data.count)
            var chunk = [UInt8](repeating: 0, count: 32 * 1024)
            while true {
                try Task.checkCancellation()
                let capacity = chunk.count
                let status = chunk.withUnsafeMutableBytes { destination -> Int32 in
                    stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress!
                    stream.avail_out = uInt(capacity)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = capacity - Int(stream.avail_out)
                guard output.count <= maximumBytes - produced else { throw HistoricalWeatherError.oversized }
                output.append(contentsOf: chunk.prefix(produced))
                if status == Z_STREAM_END {
                    // Reject trailing/concatenated members rather than hiding
                    // unvalidated data behind the first valid gzip stream.
                    guard stream.avail_in == 0 else { throw HistoricalWeatherError.compression }
                    break
                }
                guard status == Z_OK, produced > 0 || stream.avail_in > 0 else { throw HistoricalWeatherError.compression }
            }
        }
        return output
    }
}
