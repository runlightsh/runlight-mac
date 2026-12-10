import Compression
import Foundation

/// Reads the text files in a ZIP, as an export from another analytics service comes: entries stored as they are or
/// deflated (the two ways ZIP tools write), as the dashboard's unzip.ts reads them. Folders and other kinds are left out.
enum Unzip {
    enum Failure: Error { case notZip, damaged, tooBig }

    /// `limit` caps the files' total size once unpacked, so a small ZIP that unpacks to gigabytes is turned away
    /// before it is unpacked rather than after the phone runs out of memory.
    static func textFiles(_ data: Data, limit: Int = ImportFile.limit) throws -> [String: String] {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        guard bytes.count >= 22 else { throw Failure.notZip }
        // The end of central directory record sits in the last 22 bytes, or before a comment of up to 64 KB.
        var end = -1
        var at = bytes.count - 22
        while at >= max(0, bytes.count - 22 - 0xFFFF) {
            if u32(at) == 0x0605_4B50 { end = at; break }
            at -= 1
        }
        guard end >= 0 else { throw Failure.notZip }
        let count = u16(end + 10)
        var entry = u32(end + 16)
        var files: [String: String] = [:]
        var total = 0
        for _ in 0..<count {
            guard entry + 46 <= bytes.count, u32(entry) == 0x0201_4B50, entry + 46 + u16(entry + 28) <= bytes.count else { throw Failure.damaged }
            let method = u16(entry + 10)
            let size = u32(entry + 20)
            let plainSize = u32(entry + 24)
            let nameLength = u16(entry + 28)
            let extraLength = u16(entry + 30)
            let commentLength = u16(entry + 32)
            let local = u32(entry + 42)
            let name = String(decoding: bytes[(entry + 46)..<(entry + 46 + nameLength)], as: UTF8.self)
            entry += 46 + nameLength + extraLength + commentLength
            if name.hasSuffix("/") || (method != 0 && method != 8) { continue }
            // The data starts after the entry's local header, whose name and extra field can differ in length.
            guard local + 30 <= bytes.count else { throw Failure.damaged }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + size <= bytes.count else { throw Failure.damaged }
            total += method == 0 ? size : plainSize
            guard total <= limit else { throw Failure.tooBig }
            let stored = Data(bytes[start..<(start + size)])
            let plain = method == 0 ? stored : try inflate(stored, size: plainSize)
            files[String(name.split(separator: "/").last ?? "")] = String(decoding: plain, as: UTF8.self)
        }
        return files
    }

    /// Raw deflate, which is what Apple's COMPRESSION_ZLIB reads.
    private static func inflate(_ data: Data, size: Int) throws -> Data {
        // A size past what any export holds is a damaged or hostile file, not one to set aside memory for.
        guard !data.isEmpty, size <= 256 << 20 else { throw Failure.damaged }
        // One byte more than claimed, so data that runs on past its size shows rather than being cut to fit.
        let capacity = size + 1
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { target in
            data.withUnsafeBytes { source in
                compression_decode_buffer(target.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        // Anything other than the size the entry claims means the data was cut short or runs on past it.
        guard written == size else { throw Failure.damaged }
        return out.prefix(written)
    }
}

/// A small CSV reader, as the dashboard's: quoted fields, doubled quotes, and commas and newlines inside quotes.
/// Each row comes back keyed by its header, lowercased and trimmed.
enum CSV {
    static func rows(_ text: String) -> [[String: String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        // The scalars one at a time, with one put back after a look ahead, rather than an array of them all, which
        // takes four bytes for every character of a file that may be large.
        var scalars = text.unicodeScalars.makeIterator()
        var held: Unicode.Scalar?
        func next() -> Unicode.Scalar? {
            if let scalar = held { held = nil; return scalar }
            return scalars.next()
        }
        /// Takes the next scalar if it is `expected`.
        func take(_ expected: Unicode.Scalar) -> Bool {
            guard let scalar = next() else { return false }
            if scalar == expected { return true }
            held = scalar
            return false
        }
        while let c = next() {
            if quoted {
                if c == "\"" {
                    if take("\"") { field.unicodeScalars.append("\"") } else { quoted = false }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == "," {
                row.append(field)
                field = ""
            } else if c == "\n" || c == "\r" {
                if c == "\r" { _ = take("\n") }
                row.append(field)
                field = ""
                if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
                row = []
            } else {
                field.unicodeScalars.append(c)
            }
        }
        row.append(field)
        if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
        guard let header = rows.first else { return [] }
        let keys = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "\u{FEFF}", with: "") }
        return rows.dropFirst().map { cells in
            var record: [String: String] = [:]
            for (index, key) in keys.enumerated() { record[key] = index < cells.count ? cells[index].trimmingCharacters(in: .whitespaces) : "" }
            return record
        }
    }
}
