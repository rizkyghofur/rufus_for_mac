import Foundation

/// Memecah install.wim menjadi beberapa file .swm. ISO Windows butuh ini di flashdisk, karena
/// FAT32 (satu-satunya format yang bisa di-boot semua komputer UEFI) menolak file 4 GB ke atas.
///
/// Isinya disalin apa adanya tanpa dibuka kompresinya. Susunan formatnya dari wimlib.
struct WimSplitter {
    private struct Resource {
        /// Catatan 50 byte dari daftar isi WIM.
        var entry: [UInt8]
        var size: Int
        var offset: Int
        var isMetadata: Bool
    }

    private let file: RawFile
    private var header: [UInt8]
    private let xml: [UInt8]
    private var parts: [[Resource]] = [[]]

    private static let headerSize = 208, entrySize = 50
    private static let isMetadata: UInt8 = 2, isCompressed: UInt8 = 4, isSolid: UInt8 = 16
    /// Penanda di header: bagian dari WIM yang dipecah.
    private static let isSpanned = 8

    /// - Parameter limit: ukuran terbesar setiap bagian.
    init(_ url: URL, limit: Int) throws {
        file = try RawFile(reading: url)
        header = try file.read(at: 0, count: Self.headerSize)
        let table = (size: Self.size(header, at: 0x30), offset: header.number64(at: 0x38), flags: header[0x37])
        let info = (size: Self.size(header, at: 0x48), offset: header.number64(at: 0x50))
        guard String(decoding: header[0..<5], as: UTF8.self) == "MSWIM", header.number16(at: 0x2A) == 1,
              header.number32(at: 8) == Self.headerSize, table.size > 0,
              table.size <= 64 << 20, info.size <= 16 << 20, table.offset >= Self.headerSize,
              table.flags & Self.isCompressed == 0, table.size % Self.entrySize == 0 else { throw Self.unsupported(url) }
        xml = try file.read(at: info.offset, count: info.size)

        let entries = try file.read(at: table.offset, count: table.size)
        var all = stride(from: 0, to: entries.count, by: Self.entrySize).map { start -> Resource in
            let entry = Array(entries[start..<(start + Self.entrySize)])
            return Resource(entry: entry, size: Self.size(entry, at: 0), offset: entry.number64(at: 8),
                            isMetadata: entry[7] & Self.isMetadata != 0)
        }
        // Blok solid tidak bisa dipisah tanpa mengompres ulang.
        let length = file.length
        guard all.allSatisfy({ $0.entry[7] & Self.isSolid == 0 && $0.offset >= 0 &&
            $0.size <= length && $0.offset <= length - $0.size }) else { throw Self.unsupported(url) }
        // Keterangan setiap edisi Windows harus ada di bagian pertama.
        all = all.filter(\.isMetadata) + all.filter { !$0.isMetadata }.sorted { $0.offset < $1.offset }

        var room = limit - Self.headerSize - xml.count
        for resource in all {
            if room < resource.size + Self.entrySize, !resource.isMetadata, !parts[parts.count - 1].isEmpty {
                guard parts.count < Int(UInt16.max) else { throw Self.unsupported(url) }
                parts.append([])
                room = limit - Self.headerSize - xml.count
            }
            parts[parts.count - 1].append(resource)
            room -= resource.size + Self.entrySize
            guard room >= 0 else { throw Self.unsupported(url) }
        }
    }

    private static func unsupported(_ url: URL) -> BurnError {
        BurnError(tr("Cannot split this WIM for FAT32.", "WIM ini tidak bisa dipecah untuk FAT32."))
    }

    var count: Int { parts.count }
    func size(of part: Int) -> Int {
        parts[part].reduce(Self.headerSize + xml.count) { $0 + $1.size + Self.entrySize }
    }

    /// install.swm, install2.swm, dan seterusnya, seperti nama yang dicari Windows.
    static func partName(_ index: Int) -> String { index == 0 ? "install.swm" : "install\(index + 1).swm" }

    /// Converts a solid WIM or ESD to a non-solid LZX WIM and splits it into FAT32-sized SWM files.
    static func splitSolid(_ source: URL, into directory: URL, partMB: Int = 3800,
                           report: (String, Double) throws -> Void) throws -> [URL] {
        let fm = FileManager.default
        let tool = try Boot.url("wimlib-imagex").path
        let stage = directory.appendingPathComponent("swm-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        let exported = stage.appendingPathComponent("converted.wim")
        defer { try? fm.removeItem(at: exported) }
        try Tool.worker(tool, ["export", source.path, "all", exported.path, "--compress=LZX"],
                        tr("Converting solid Windows image", "Mengonversi image Windows solid"), report)
        let first = stage.appendingPathComponent("install.swm")
        try Tool.worker(tool, ["split", exported.path, first.path, String(max(1, partMB))],
                        tr("Splitting Windows image for FAT32", "Memecah image Windows untuk FAT32"), report)
        let items = try fm.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "swm" }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedAscending }
        guard !items.isEmpty else { throw unsupported(source) }
        return items
    }

    /// Mengirim isi satu bagian ke `write`, berurutan dari awal file.
    func write(part index: Int, to write: ([UInt8]) throws -> Void) throws {
        var offset = Self.headerSize, table: [UInt8] = [], boot = [UInt8](repeating: 0, count: 24)
        for resource in parts[index] {
            var entry = resource.entry
            if resource.isMetadata, resource.offset == header.number64(at: 0x68), Self.size(header, at: 0x60) > 0 {
                boot = Array(entry[0..<24])
                boot.put(offset, at: 8, count: 8)
            }
            entry.put(offset, at: 8, count: 8)
            entry.put(index + 1, at: 24, count: 2)
            table += entry
            offset += resource.size
        }
        var start = header
        start.put(header.number32(at: 0x10) | Self.isSpanned, at: 0x10, count: 4)
        start.put(index + 1, at: 0x28, count: 2)
        start.put(count, at: 0x2A, count: 2)
        Self.describe(&start, at: 0x30, offset: offset, count: table.count)
        Self.describe(&start, at: 0x48, offset: offset + table.count, count: xml.count)
        start.replaceSubrange(0x60..<0x78, with: boot)
        // Daftar checksum lama tidak berlaku lagi, dan sifatnya opsional.
        start.replaceSubrange(0x7C..<0x94, with: [UInt8](repeating: 0, count: 24))
        try write(start)

        for resource in parts[index] {
            var done = 0
            while done < resource.size {
                let piece = try file.read(at: resource.offset + done, count: min(resource.size - done, 1 << 20))
                try write(piece)
                done += piece.count
            }
        }
        try write(table)
        try write(xml)
    }

    /// Ukuran 7 byte, lalu satu byte penanda.
    private static func size(_ bytes: [UInt8], at offset: Int) -> Int { bytes.number64(at: offset) & 0xFF_FFFF_FFFF_FFFF }

    /// Letak dan ukuran satu bagian di header.
    private static func describe(_ header: inout [UInt8], at field: Int, offset: Int, count: Int) {
        header.put(count, at: field, count: 7)
        header.put(offset, at: field + 8, count: 8)
        header.put(count, at: field + 16, count: 8)
    }
}
