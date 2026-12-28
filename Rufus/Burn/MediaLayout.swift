import Foundation

/// Every new layout is prepared in private, sparse files. No external tool
/// in this path gets a physical device name or an authorization token.
struct Region {
    let offset: Int
    let length: Int
    let kind: UInt8
    let sector: Int
    let url: URL
    var end: Int { offset + length }
    var startLBA: Int { offset / sector }
    var sectors: Int { length / sector }

    init(_ url: URL, _ start: Int, _ length: Int, _ type: UInt8, sector: Int = 512) throws {
        guard [512, 4096].contains(sector), start >= 0, length > 0, length % sector == 0, start % sector == 0 else {
            throw Transfer.tooSmall
        }
        self.url = url
        offset = start
        self.length = length
        kind = type
        self.sector = sector
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(length))
        try handle.close()
    }

    func put(_ bytes: [UInt8], at address: Int) throws {
        guard address >= 0, address <= length - bytes.count else { throw Transfer.tooSmall }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: UInt64(address))
        try handle.write(contentsOf: bytes)
        try handle.close()
    }

    // APFS reports holes through SEEK_DATA/SEEK_HOLE. Fail closed on
    // unsupported volumes, rather than guessing which metadata to skip.
    func ranges() throws -> [Range<Int>] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.seekToEnd() == UInt64(length) else { throw Transfer.mismatch }
        let fd = file.fileDescriptor
        var ranges: [Range<Int>] = []
        var at = 0
        while at < length {
            let data = lseek(fd, off_t(at), SEEK_DATA)
            if data < 0 && errno == ENXIO { break }
            guard data >= at else { throw BurnError("SEEK_DATA — " + String(cString: strerror(errno))) }
            let hole = lseek(fd, data, SEEK_HOLE)
            guard hole > data, data % off_t(sector) == 0, hole % off_t(sector) == 0 else { throw Transfer.mismatch }
            at = min(length, Int(hole))
            ranges.append(Int(data)..<at)
        }
        guard !ranges.isEmpty else { throw Transfer.mismatch }
        return ranges
    }
}

struct MediaLayout {
    static let mib = 1 << 20
    let size: Int
    let sector: Int
    let first: Region
    let second: Region?
    private let head: Region
    private let tail: Region

    init(in dir: URL, size: Int, first kind: UInt8, second other: UInt8? = nil,
         split: Int? = nil, sector: Int = 512) throws {
        let m = Self.mib
        guard [512, 4096].contains(sector), size % sector == 0, size >= 80 * m else { throw Transfer.tooSmall }
        let end = size / m * m - m
        let divide = split ?? end
        guard divide <= end, divide >= 65 * m, divide % m == 0 else { throw Transfer.tooSmall }
        self.size = size
        self.sector = sector
        head = try Region(dir.appendingPathComponent("head"), 0, m, 0, sector: sector)
        tail = try Region(dir.appendingPathComponent("tail"), end, size - end, 0, sector: sector)
        first = try Region(dir.appendingPathComponent("first.img"), m, divide - m, kind, sector: sector)
        second = try other.map { try Region(dir.appendingPathComponent("second.img"), divide, end - divide, $0, sector: sector) }
    }

    var partitions: [Region] { [first] + (second.map { [$0] } ?? []) }

    private func checksum(_ bytes: [UInt8]) -> Int { Int(crc32(0, bytes, UInt32(bytes.count))) }

    func seal(gpt: Bool, active: Bool, boot: [UInt8] = [], extra: [UInt8] = [], bootFlag: UInt8 = 0x80) throws {
        var mbr = [UInt8](repeating: 0, count: 512)
        guard boot.count <= 440, !gpt || extra.isEmpty else { throw Transfer.mismatch }
        mbr.replaceSubrange(0..<boot.count, with: boot)
        mbr.put(Int.random(in: 1...Int(UInt32.max)), at: 440, count: 4)
        mbr.put(0xaa55, at: 510, count: 2)
        let lastLBA = size / sector - 1
        if gpt {
            mbr[448] = 2
            mbr[450] = 0xee
            mbr.put(0xffffff, at: 451, count: 3)
            mbr.put(1, at: 454, count: 4)
            mbr.put(min(lastLBA, Int(UInt32.max)), at: 458, count: 4)
            var entries = [UInt8](repeating: 0, count: 16384)
            for (i, part) in partitions.enumerated() {
                let base = i * 128
                let type: [UInt8]
                switch part.kind {
                case 0xef: type = [0x28,0x73,0x2a,0xc1,0x1f,0xf8,0xd2,0x11,0xba,0x4b,0,0xa0,0xc9,0x3e,0xc9,0x3b]
                case 0x83: type = [0xaf,0x3d,0xc6,0x0f,0x83,0x84,0x72,0x47,0x8e,0x79,0x3d,0x69,0xd8,0x47,0x7d,0xe4]
                default: type = [0xa2,0xa0,0xd0,0xeb,0xe5,0xb9,0x33,0x44,0x87,0xc0,0x68,0xb6,0xb7,0x26,0x99,0xc7]
                }
                entries.replaceSubrange(base..<(base + 16), with: type)
                entries.replaceSubrange((base + 16)..<(base + 32), with: withUnsafeBytes(of: UUID().uuid) { Array($0) })
                entries.put(part.startLBA, at: base + 32, count: 8)
                entries.put(part.end / sector - 1, at: base + 40, count: 8)
                let name = part.kind == 0xef ? "EFI System Partition" : part.kind == 0x83 ? "Linux filesystem" : "Basic data partition"
                for (j, code) in name.utf16.enumerated() { entries.put(Int(code), at: base + 56 + j * 2, count: 2) }
            }
            let uuid = withUnsafeBytes(of: UUID().uuid) { Array($0) }
            let tableSectors = entries.count / sector
            for backup in [false, true] {
                let region = backup ? tail : head
                let table = backup ? lastLBA - tableSectors : 2
                let here = backup ? lastLBA : 1
                var h = [UInt8](repeating: 0, count: sector)
                h.replaceSubrange(0..<8, with: "EFI PART".utf8)
                h.put(65536, at: 8, count: 4)
                h.put(92, at: 12, count: 4)
                h.put(here, at: 24, count: 8)
                h.put(backup ? 1 : lastLBA, at: 32, count: 8)
                h.put(2 + tableSectors, at: 40, count: 8)
                h.put(lastLBA - tableSectors - 1, at: 48, count: 8)
                h.replaceSubrange(56..<72, with: uuid)
                h.put(table, at: 72, count: 8)
                h.put(128, at: 80, count: 4)
                h.put(128, at: 84, count: 4)
                h.put(checksum(entries), at: 88, count: 4)
                h.put(checksum(Array(h.prefix(92))), at: 16, count: 4)
                try region.put(entries, at: table * sector - region.offset)
                try region.put(h, at: here * sector - region.offset)
            }
        } else {
            guard lastLBA <= UInt32.max else { throw Transfer.tooSmall }
            for (i, part) in partitions.enumerated() {
                let base = 446 + 16 * i
                mbr[base] = active && i == 0 ? bootFlag : 0
                mbr[base+4] = part.kind
                for (off, lba) in [(1, part.startLBA), (5, part.end / sector - 1)] {
                    let c = lba / (255 * 63)
                    let chs: [UInt8] = c >= 1024 ? [254,255,255] :
                        [UInt8(lba / 63 % 255), UInt8(lba % 63 + 1 | (c >> 2 & 192)), UInt8(c & 255)]
                    mbr.replaceSubrange((base+off)..<(base+off+3), with: chs)
                }
                mbr.put(part.startLBA, at: base + 8, count: 4)
                mbr.put(part.sectors, at: base + 12, count: 4)
            }
            if !extra.isEmpty { try head.put(extra, at: sector) }
        }
        try head.put(mbr, at: 0)
    }

    // BCD qualified partition device. Read IDs from the exact bytes that will
    // be written to disk, including the on-disk byte order of GPT GUIDs.
    func windowsDevice(_ index: Int) throws -> [UInt8] {
        guard partitions.indices.contains(index) else { throw Transfer.mismatch }
        let table = try RawFile(reading:head.url).read(at:0,count:1536)
        guard table.number16(at:510) == 0xaa55 else { throw Transfer.mismatch }
        var device = [UInt8](repeating:0,count:88)
        device[16] = 6
        device[24] = 72
        if table[450] == 0xee {
            let entry = 1024 + index * 128
            guard table[512..<520].elementsEqual("EFI PART".utf8),
                  table.number64(at:entry+32) == partitions[index].startLBA else { throw Transfer.mismatch }
            device.replaceSubrange(32..<48,with:table[entry+16..<entry+32])
            device.replaceSubrange(56..<72,with:table[568..<584])
        } else {
            guard table.number32(at:454 + index*16) == partitions[index].startLBA else { throw Transfer.mismatch }
            device.put(partitions[index].offset,at:32,count:8)
            device[52] = 1
            device.replaceSubrange(56..<60,with:table[440..<444])
        }
        return device
    }

    /// Write the partition table last. All disk I/O uses the same checked descriptor.
    func transfer(to disk: Int32, verify: Bool, report: (String, Double) throws -> Void) throws {
        let plans = try partitions.map { ($0, try $0.ranges()) } + [(tail,[0..<tail.length]), (head,[0..<head.length])]
        let total = plans.flatMap { $0.1 }.reduce(0) { $0 + $1.count }
        let block = Self.mib
        let src = UnsafeMutableRawPointer.allocate(byteCount: block, alignment: 4096)
        let dst = UnsafeMutableRawPointer.allocate(byteCount: block, alignment: 4096)
        defer { src.deallocate(); dst.deallocate() }
        for compare in verify ? [false,true] : [false] {
            let phase = compare ? tr("Verifying partitions","Memverifikasi partisi") : tr("Writing partitions","Menulis partisi")
            var done = 0
            for (region, ranges) in plans {
                let input = try FileHandle(forReadingFrom: region.url)
                defer { try? input.close() }
                for range in ranges {
                    for pos in stride(from: range.lowerBound, to: range.upperBound, by: block) {
                        try report(phase, Double(done) / Double(total))
                        let n = min(block, range.upperBound - pos)
                        try Transfer.io(input.fileDescriptor, src, n, pos, write: false)
                        try Transfer.io(disk, compare ? dst : src, n, region.offset + pos, write: !compare)
                        if compare && memcmp(src, dst, n) != 0 { throw Transfer.mismatch }
                        done += n
                    }
                }
            }
            if !compare && DiskFlush(disk) == 0 { throw Transfer.mismatch }
            try report(phase, 1)
        }
    }
}
