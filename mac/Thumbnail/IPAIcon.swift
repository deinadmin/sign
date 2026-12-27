import Compression
import Foundation

/// Reads the icon out of an IPA without unpacking it. Same choice as `App._icon` in signcli/ipa.py.
/// The file is untrusted: every offset and size is checked before use.
struct IPAIcon {
    private struct Entry { let method: UInt16, packed: Int, size: Int, offset: Int }

    private let file: FileHandle
    private let length: Int
    private var entries: [String: Entry] = [:]

    static func read(_ url: URL) throws -> Data? { try IPAIcon(url).icon() }

    private func icon() throws -> Data? {
        let infos = entries.keys.filter { $0.wholeMatch(of: /Payload\/[^\/]+\.app\/Info\.plist/) != nil }
        guard let path = infos.min(), let data = try content(path),
              let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let bases = ["CFBundleIcons", "CFBundleIcons~ipad"].flatMap { key in
            let icons = info[key] as? [String: Any]
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
            return primary?["CFBundleIconFiles"] as? [String] ?? []
        }.map { $0.replacing(".png", with: "") }
        let root = path.dropLast("Info.plist".count)
        let found = entries.filter { name, _ in
            guard name.hasPrefix(root), name.lowercased().hasSuffix(".png") else { return false }
            let file = name.dropFirst(root.count)
            return !file.contains("/") && bases.contains { file.hasPrefix($0) }
        }
        return try found.max { $0.value.size < $1.value.size }.flatMap { try content($0.key) }
    }

    // MARK: ZIP

    private init(_ url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        length = Int(try file.seekToEnd())
        // The end record is followed by a comment of at most 64 KB.
        let start = max(0, length - 65_557)
        let tail = try bytes(start, length - start)
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { tail.number($0, 4) == 0x0605_4b50 }) else { return }
        var (size, offset) = (tail.number(end + 12, 4) ?? 0, tail.number(end + 16, 4) ?? 0)
        if offset == 0xffff_ffff || size == 0xffff_ffff || tail.number(end + 10, 2) == 0xffff,  // ZIP64
           tail.number(end - 20, 4) == 0x0706_4b50, let position = tail.number(end - 12, 8) {
            let record = try bytes(position, 56)
            (size, offset) = (record.number(40, 8) ?? 0, record.number(48, 8) ?? 0)
        }
        guard size <= 128 << 20 else { return }
        let directory = try bytes(offset, size)
        var at = 0
        while directory.number(at, 4) == 0x0201_4b50,
              let method = directory.number(at + 10, 2), let packed = directory.number(at + 20, 4),
              let size = directory.number(at + 24, 4), let name = directory.number(at + 28, 2),
              let extra = directory.number(at + 30, 2), let comment = directory.number(at + 32, 2),
              let offset = directory.number(at + 42, 4), at + 46 + name <= directory.count {
            // Only files directly inside the app matter. Icons are far too small for ZIP64 sizes,
            // but in a huge archive their offset can be a ZIP64 one.
            let path = String(decoding: directory[(at + 46)..<(at + 46 + name)], as: UTF8.self)
            if path.hasPrefix("Payload/"), path.count(where: { $0 == "/" }) == 2 {
                let position = offset != 0xffff_ffff ? offset
                    : directory.zip64Offset(from: at + 46 + name, count: extra, skipping: (size == 0xffff_ffff ? 1 : 0) + (packed == 0xffff_ffff ? 1 : 0))
                if let position { entries[path] = Entry(method: UInt16(method), packed: packed, size: size, offset: position) }
            }
            at += 46 + name + extra + comment
        }
    }

    private func content(_ path: String) throws -> Data? {
        guard let entry = entries[path], entry.size > 0, entry.size <= 16 << 20, entry.packed <= 16 << 20 else { return nil }
        let header = try bytes(entry.offset, 30)
        guard header.number(0, 4) == 0x0403_4b50, let name = header.number(26, 2), let extra = header.number(28, 2) else { return nil }
        let packed = try bytes(entry.offset + 30 + name + extra, entry.packed)
        switch entry.method {
        case 0: return Data(packed)
        case 8:
            guard !packed.isEmpty else { return nil }
            var output = [UInt8](repeating: 0, count: entry.size)
            let written = compression_decode_buffer(&output, output.count, packed, packed.count, nil, COMPRESSION_ZLIB)
            return written == entry.size ? Data(output) : nil
        default: return nil
        }
    }

    private func bytes(_ offset: Int, _ count: Int) throws -> [UInt8] {
        guard offset >= 0, count > 0, offset <= length, count <= length - offset else { return [] }
        try file.seek(toOffset: UInt64(offset))
        return try file.read(upToCount: count).map(Array.init) ?? []
    }
}

private extension [UInt8] {
    /// A little-endian number, or nil outside of the data.
    func number(_ at: Int, _ width: Int) -> Int? {
        guard at >= 0, at <= count - width else { return nil }
        return Int(exactly: self[at..<(at + width)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }

    func zip64Offset(from start: Int, count: Int, skipping: Int) -> Int? {
        var at = start
        while at + 4 <= start + count, let id = number(at, 2), let size = number(at + 2, 2) {
            if id == 1 { return skipping * 8 + 8 <= size ? number(at + 4 + skipping * 8, 8) : nil }
            at += 4 + size
        }
        return nil
    }
}
