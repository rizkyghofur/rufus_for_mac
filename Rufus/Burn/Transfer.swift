import Foundation
import CryptoKit

enum Transfer {
    static var mismatch: BurnError { BurnError(tr("Verification failed. Data differs.", "Verifikasi gagal. Data berbeda.")) }
    static var tooSmall: BurnError { BurnError(tr("The USB drive is too small.", "Kapasitas USB tidak cukup.")) }

    enum Action { case write, verify, zero, scan }

    static func run(_ action: Action, source: Int32 = -1, disk: Int32, size: Int, sector: Int,
                    progress: (Double) throws -> Void) throws {
        let chunk = 1 << 20
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        let other = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { buffer.deallocate(); other.deallocate() }
        memset(buffer, 0, chunk)
        for offset in stride(from: 0, to: size, by: chunk) {
            try progress(Double(offset) / Double(size))
            let length = min(chunk, size - offset)
            let count = (length + sector - 1) / sector * sector
            if action == .write || action == .verify {
                if count > length { memset(buffer + length, 0, count - length) }
                try io(source, buffer, length, offset, write: false)
            }
            if action == .write || action == .zero {
                try io(disk, buffer, count, offset, write: true)
            } else {
                try io(disk, other, count, offset, write: false)
                if action == .verify && memcmp(buffer, other, count) != 0 { throw mismatch }
            }
        }
        try progress(1)
    }

    static func save(disk: Int32, to output: Int32, size: Int, sector: Int, vhd: Bool,
                     progress: (Double) throws -> Void) throws -> String {
        guard sector > 0, size >= sector, size % sector == 0 else { throw Transfer.tooSmall }
        guard !vhd || size <= VHD.maxBytes else { throw VHD.invalid }
        let chunk = 1 << 20
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { buffer.deallocate() }
        var digest = SHA256()
        for offset in stride(from: 0, to: size, by: chunk) {
            try progress(0.5 * Double(offset) / Double(size))
            let length = min(chunk, size - offset)
            try io(disk, buffer, length, offset, write: false)
            try io(output, buffer, length, offset, write: true)
            digest.update(bufferPointer: UnsafeRawBufferPointer(start: buffer, count: length))
        }
        if vhd {
            var footer = try VHD.footer(size: size)
            try footer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { throw VHD.invalid }
                try io(output, base, raw.count, size, write: true)
            }
            digest.update(data: footer)
        }
        let length = size + (vhd ? 512 : 0)
        guard fsync(output) == 0, lseek(output,0,SEEK_END) == length else { throw mismatch }
        _ = fcntl(output,F_NOCACHE,1)
        var readback = SHA256()
        for offset in stride(from:0,to:length,by:chunk) {
            try progress(0.5 + 0.5 * Double(offset) / Double(length))
            let count = min(chunk, length - offset)
            try io(output,buffer,count,offset,write:false)
            readback.update(bufferPointer: UnsafeRawBufferPointer(start:buffer,count:count))
        }
        let result = digest.finalize()
        guard result == readback.finalize(), lseek(output,0,SEEK_END) == length else { throw mismatch }
        try progress(1)
        return result.map { String(format: "%02x", $0) }.joined()
    }

    static func fillPattern(_ pointer: UnsafeMutableRawPointer, count: Int, startSector: Int, sector: Int, seed: UInt64) {
        let words = pointer.bindMemory(to: UInt64.self, capacity: count / 8)
        let perSector = sector / 8
        let sectors = count / sector
        for s in 0..<sectors {
            var state = seed &+ UInt64(startSector + s) &* 0x9e37_79b9_7f4a_7c15
            let base = s * perSector
            for w in 0..<perSector {
                state &+= 0x9e37_79b9_7f4a_7c15
                var z = state
                z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
                z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
                words[base + w] = (z ^ (z >> 31)).littleEndian
            }
        }
    }

    /// Writes a unique deterministic pattern to every sector, flushes, then reads back
    /// the entire volume to detect both bad sectors and fake-capacity wrap-around/drop.
    static func badBlocks(disk: Int32, size: Int, sector: Int,
                          seed: UInt64 = UInt64.random(in: 1...UInt64.max),
                          flush: (Int32) -> Bool = { DiskFlush($0) != 0 },
                          afterWrite: (() throws -> Void)? = nil,
                          progress: (Bool, Double) throws -> Void) throws {
        guard size >= sector, size % sector == 0, sector >= 512, sector % 8 == 0 else { throw tooSmall }
        let chunk = max(sector, (1 << 20) / sector * sector)
        let expected = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        let actual = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { expected.deallocate(); actual.deallocate() }

        for offset in stride(from: 0, to: size, by: chunk) {
            try progress(false, Double(offset) / Double(size))
            let length = min(chunk, size - offset)
            fillPattern(expected, count: length, startSector: offset / sector, sector: sector, seed: seed)
            try io(disk, expected, length, offset, write: true)
        }
        guard flush(disk) else { throw mismatch }
        try progress(false, 1)
        try afterWrite?()

        for offset in stride(from: 0, to: size, by: chunk) {
            try progress(true, Double(offset) / Double(size))
            let length = min(chunk, size - offset)
            fillPattern(expected, count: length, startSector: offset / sector, sector: sector, seed: seed)
            try io(disk, actual, length, offset, write: false)
            if memcmp(expected, actual, length) != 0 {
                var badOffset = offset
                for s in stride(from: 0, to: length, by: sector) {
                    if memcmp(expected + s, actual + s, sector) != 0 {
                        badOffset = offset + s
                        break
                    }
                }
                throw BurnError(tr("Bad block or fake capacity detected at ",
                                   "Blok rusak atau kapasitas palsu terdeteksi di ") + bytes(badOffset) + ".")
            }
        }
        try progress(true, 1)
    }

    static func clearBackupGPT(disk: Int32, size: Int, sector: Int) throws {
        let block = UnsafeMutableRawPointer.allocate(byteCount: sector, alignment: 4096)
        defer { block.deallocate() }
        try io(disk, block, sector, size - sector, write: false)
        guard memcmp(block, "EFI PART", 8) == 0 else { return }
        memset(block, 0, sector)
        try io(disk, block, sector, size - sector, write: true)
    }

    static func io(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ n: Int, _ offset: Int, write: Bool) throws {
        var done = 0
        while done < n {
            let pos = off_t(offset + done)
            let got = write ? pwrite(fd, p + done, n - done, pos) : pread(fd, p + done, n - done, pos)
            if got < 0 && errno == EINTR { continue }
            guard got > 0 else { throw BurnError("I/O @ \(pos) — " + (got == 0 ? "EOF" : String(cString: strerror(errno)))) }
            done += got
        }
    }
}
