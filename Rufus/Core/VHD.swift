import Foundation

/// Microsoft Virtual Hard Disk (VHD 1.0) fixed and dynamic image support.
enum VHD {
    enum Kind: Equatable {
        case fixed(size: Int)
        case dynamic(size: Int)
        var size: Int {
            switch self {
            case .fixed(let n), .dynamic(let n): return n
            }
        }
    }

    static var invalid: BurnError {
        BurnError(tr("Unsupported or corrupt VHD image. Use a fixed or dynamic VHD.",
                     "Image VHD rusak atau tidak didukung. Gunakan VHD tipe fixed atau dynamic."))
    }

    static let maxBytes = 2 << 40

    private struct Layout {
        let kind: Kind
        var blockSize = 0
        var bitmapBytes = 0
        var offsets: [Int] = []
    }

    static func inspect(_ url: URL) throws -> Kind {
        try layout(RawFile(reading:url)).kind
    }

    private static func layout(_ file: RawFile) throws -> Layout {
        guard file.length >= 1024, file.length % 512 == 0 else { throw invalid }
        let footer = try file.read(at: file.length - 512, count: 512)
        guard footer[0..<8].elementsEqual("conectix".utf8),
              be32(footer, at: 12) == 0x0001_0000,
              verifyChecksum(footer, at: 64) else { throw invalid }
        let current = be64(footer, at: 48)
        let type = be32(footer, at: 60)
        guard current >= 512, current % 512 == 0, current <= maxBytes else { throw invalid }
        switch type {
        case 2:
            guard file.length == current + 512 else { throw invalid }
            return Layout(kind:.fixed(size:current))
        case 3:
            let offset = be64(footer, at: 16)
            guard offset >= 512, offset % 512 == 0, offset <= file.length - 1536 else { throw invalid }
            let header = try file.read(at: offset, count: 1024)
            guard header[0..<8].elementsEqual("cxsparse".utf8),
                  be32(header, at: 24) == 0x0001_0000,
                  verifyChecksum(header, at: 36) else { throw invalid }
            let block = be32(header, at: 32)
            let entries = be32(header, at: 28)
            let table = be64(header, at: 16)
            guard block >= 512, block <= 64 << 20, block & (block - 1) == 0,
                  entries > 0, entries <= 1_048_576,
                  entries >= (current + block - 1) / block,
                  table >= offset + 1024, table % 512 == 0 else { throw invalid }
            // Validate the complete block allocation table before accepting the
            // image. A missing entry is different from an unallocated block.
            let tableBytes = (entries * 4 + 511) / 512 * 512
            let bitmap = ((block / 512 + 7) / 8 + 511) / 512 * 512
            let end = file.length - 512
            guard table <= end - tableBytes else { throw invalid }
            let bat = try file.read(at:table,count:entries * 4)
            var offsets = [Int]()
            offsets.reserveCapacity(entries)
            for index in 0..<entries {
                let sector = be32(bat,at:index * 4)
                if sector == 0xffff_ffff { offsets.append(0); continue }
                let start = sector * 512
                guard start >= table + tableBytes, start <= end - bitmap - block else { throw invalid }
                offsets.append(start)
            }
            var next = table + tableBytes
            for start in offsets.filter({ $0 != 0 }).sorted() {
                guard start >= next else { throw invalid }
                next = start + bitmap + block
            }
            return Layout(kind:.dynamic(size:current),blockSize:block,bitmapBytes:bitmap,offsets:offsets)
        default:
            throw invalid
        }
    }

    static func footer(size: Int, timestamp: Int? = nil) throws -> [UInt8] {
        guard size >= 512, size <= maxBytes, size % 512 == 0 else { throw invalid }
        var f = [UInt8](repeating: 0, count: 512)
        f.replaceSubrange(0..<8, with: "conectix".utf8)
        putBE(&f, 2, at: 8, count: 4)
        putBE(&f, 0x0001_0000, at: 12, count: 4)
        putBE(&f, UInt64.max, at: 16, count: 8)
        let epoch = max(0, timestamp ?? (Int(Date().timeIntervalSince1970) - 946_684_800))
        putBE(&f, UInt64(UInt32(clamping: epoch)), at: 24, count: 4)
        f.replaceSubrange(28..<32, with: "rufs".utf8)
        putBE(&f, 0x0001_0004, at: 32, count: 4)
        f.replaceSubrange(36..<40, with: "Mac ".utf8)
        putBE(&f, UInt64(size), at: 40, count: 8)
        putBE(&f, UInt64(size), at: 48, count: 8)
        let (cyls, heads, spt) = geometry(sectors: size / 512)
        putBE(&f, UInt64(cyls), at: 56, count: 2)
        f[58] = UInt8(heads)
        f[59] = UInt8(spt)
        putBE(&f, 2, at: 60, count: 4)
        f.replaceSubrange(68..<84, with: withUnsafeBytes(of: UUID().uuid) { Array($0) })
        putBE(&f, UInt64(checksum(f, skip: 64)), at: 64, count: 4)
        return f
    }

    static func expand(_ source: URL, to destination: URL, limit: Int,
                       report: (Double) throws -> Void) throws -> FileHandle {
        let raw = try RawFile(reading:source)
        let plan = try layout(raw)
        guard case .dynamic(let size) = plan.kind else { throw invalid }
        guard size <= limit else { throw Transfer.tooSmall }
        let available = try destination.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        guard available > size + (128 << 20) else { throw CocoaError(.fileWriteOutOfSpace) }
        let blockSize = plan.blockSize
        let sectorsPerBlock = blockSize / 512
        let bitmapBytes = plan.bitmapBytes

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let out = try FileHandle(forWritingTo: destination)
        defer { try? out.close() }
        try out.truncate(atOffset: UInt64(size))

        for (i, offset) in plan.offsets.enumerated() {
            let blockStart = i * blockSize
            if blockStart >= size { break }
            try report(Double(blockStart) / Double(size))
            if offset == 0 { continue }
            let bitmap = try raw.read(at: offset, count: bitmapBytes)
            let dataBase = offset + bitmapBytes
            let limitSectors = min(sectorsPerBlock, (size - blockStart) / 512)
            var s = 0
            while s < limitSectors {
                let bit = (bitmap[s / 8] >> (7 - (s % 8))) & 1
                if bit == 0 { s += 1; continue }
                var end = s + 1
                while end < limitSectors && ((bitmap[end / 8] >> (7 - (end % 8))) & 1) == 1 { end += 1 }
                let count = (end - s) * 512
                let bytes = try raw.read(at: dataBase + s * 512, count: count)
                try out.seek(toOffset: UInt64(blockStart + s * 512))
                try out.write(contentsOf: bytes)
                s = end
            }
        }
        try report(1)
        return try FileHandle(forReadingFrom: destination)
    }

    static func geometry(sectors: Int) -> (Int, Int, Int) {
        let total = min(sectors, 65535 * 16 * 255)
        if total > 65535 * 16 * 63 {
            let spt = 255, heads = 16
            return (min(65535, total / (heads * spt)), heads, spt)
        }
        var spt = 17
        var cth = total / spt
        var heads = max(4, (cth + 1023) / 1024)
        if cth >= heads * 1024 || heads > 16 {
            spt = 31; heads = 16; cth = total / spt
        }
        if cth >= heads * 1024 {
            spt = 63; heads = 16; cth = total / spt
        }
        return (min(65535, cth / heads), heads, spt)
    }

    static func checksum(_ bytes: [UInt8], skip: Int) -> UInt32 {
        var sum: UInt32 = 0
        for (i, b) in bytes.enumerated() where i < skip || i >= skip + 4 {
            sum &+= UInt32(b)
        }
        return ~sum
    }

    static func verifyChecksum(_ bytes: [UInt8], at offset: Int) -> Bool {
        checksum(bytes, skip: offset) == UInt32(be32(bytes, at: offset))
    }

    static func be32(_ bytes: [UInt8], at offset: Int) -> Int {
        Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
    }

    static func be64(_ bytes: [UInt8], at offset: Int) -> Int {
        let hi = UInt64(be32(bytes, at: offset))
        let lo = UInt64(be32(bytes, at: offset + 4))
        return Int(exactly: (hi << 32) | lo) ?? -1
    }

    static func putBE(_ bytes: inout [UInt8], _ value: UInt64, at offset: Int, count: Int) {
        for i in 0..<count {
            bytes[offset + count - 1 - i] = UInt8(truncatingIfNeeded: value >> (8 * i))
        }
    }
}
