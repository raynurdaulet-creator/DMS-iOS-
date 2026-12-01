import Foundation
import CryptoKit
import zlib

/// Reads the data member in the website's export ZIP without extracting the web project.
enum FleetArchive {
    private enum ArchiveError: LocalizedError {
        case format, dataFile, integrity
        var errorDescription: String? {
            switch self {
            case .format: return "Не удалось прочитать ZIP-архив автопарка."
            case .dataFile: return "В экспорте должен быть один файл data/autopark-…json."
            case .integrity: return "Содержимое архива не прошло проверку целостности."
            }
        }
    }

    private struct Entry {
        let name: String
        let method, flags, crc, size, compressed, offset: Int
    }

    private struct Manifest: Decodable {
        struct File: Decodable { let path: String; let bytes: Int; let sha256: String }
        let files: [File]
    }

    static func exportJSON(in data: Data) throws -> Data {
        // ZIP32 central-directory sizes are authoritative even with a local data descriptor.
        guard data.count >= 22 else { throw ArchiveError.format }
        let minEOCD = max(0, data.count - 22 - 65_535)
        var end: Int?
        for i in stride(from: data.count - 22, through: minEOCD, by: -1) {
            if data[i] == 0x50, try word(data, i, 4) == 0x06054b50,
               try i + 22 + word(data, i + 20, 2) == data.count { end = i; break }
        }
        guard let end, try word(data, end + 4, 2) == 0, try word(data, end + 6, 2) == 0 else {
            throw ArchiveError.format
        }
        let entries = try word(data, end + 10, 2)
        let directory = try word(data, end + 16, 4)
        guard try word(data, end + 8, 2) == entries,
              try directory + word(data, end + 12, 4) == end else { throw ArchiveError.format }

        var offset = directory
        var candidates: [Entry] = []
        var manifest: Entry?
        for _ in 0..<entries {
            guard offset + 46 <= end, try word(data, offset, 4) == 0x02014b50 else { throw ArchiveError.format }
            let nameEnd = try offset + 46 + word(data, offset + 28, 2)
            let next = try nameEnd + word(data, offset + 30, 2) + word(data, offset + 32, 2)
            guard next <= end else { throw ArchiveError.format }
            let name = String(decoding: data[(offset + 46)..<nameEnd], as: UTF8.self)
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            let isExport = parts.count == 2 && parts[0] == "data" && parts[1].hasPrefix("autopark-") && parts[1].hasSuffix(".json")
            if isExport || name == "manifest.json" {
                let entry = try Entry(name: name, method: word(data, offset + 10, 2),
                                      flags: word(data, offset + 8, 2), crc: word(data, offset + 16, 4),
                                      size: word(data, offset + 24, 4), compressed: word(data, offset + 20, 4),
                                      offset: word(data, offset + 42, 4))
                if isExport { candidates.append(entry) }
                else if manifest == nil { manifest = entry }
                else { throw ArchiveError.format }
            }
            offset = next
        }
        guard offset == end else { throw ArchiveError.format }
        guard candidates.count == 1, let entry = candidates.first else { throw ArchiveError.dataFile }
        let document = try contents(of: entry, in: data, before: directory)
        if let manifest {
            let manifestBytes = try contents(of: manifest, in: data, before: directory)
            let records = try JSONDecoder().decode(Manifest.self, from: manifestBytes).files
            let expected = records.filter { $0.path == entry.name }
            let hash = SHA256.hash(data: document).map { String(format: "%02x", $0) }.joined()
            guard expected.count == 1, expected[0].bytes == document.count,
                  expected[0].sha256.lowercased() == hash else { throw ArchiveError.integrity }
        }
        return document
    }

    private static func contents(of e: Entry, in data: Data, before directory: Int) throws -> Data {
        let offset = e.offset
        guard offset + 30 <= directory, try word(data, offset, 4) == 0x04034b50,
              try word(data, offset + 6, 2) == e.flags, (e.flags & 1) == 0,
              try word(data, offset + 8, 2) == e.method, e.size > 0, e.size <= 128 * 1024 * 1024 else {
            throw ArchiveError.format
        }
        let nameEnd = try offset + 30 + word(data, offset + 26, 2)
        let start = try nameEnd + word(data, offset + 28, 2)
        guard start + e.compressed <= directory,
              data[(offset + 30)..<nameEnd].elementsEqual(e.name.utf8) else { throw ArchiveError.format }
        let payload = data[start..<(start + e.compressed)]
        let out: Data
        switch e.method {
        case 0:
            guard e.compressed == e.size else { throw ArchiveError.integrity }
            out = Data(payload)
        case 8:
            var inflated = Data(count: e.size)
            try inflated.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                try payload.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                    var stream = z_stream()
                    guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                        throw ArchiveError.format
                    }
                    defer { inflateEnd(&stream) }
                    stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                    stream.avail_in = uInt(source.count)
                    stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(buffer.count)
                    guard inflate(&stream, Z_FINISH) == Z_STREAM_END,
                          stream.total_out == e.size, stream.total_in == e.compressed else { throw ArchiveError.integrity }
                }
            }
            out = inflated
        default: throw ArchiveError.format
        }
        let checksum = out.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        guard checksum == e.crc else { throw ArchiveError.integrity }
        return out
    }

    private static func word(_ data: Data, _ offset: Int, _ width: Int) throws -> Int {
        guard offset >= 0, offset + width <= data.count else { throw ArchiveError.format }
        var value = 0
        for n in 0..<width { value |= Int(data[offset + n]) << (n * 8) }
        return value
    }
}
