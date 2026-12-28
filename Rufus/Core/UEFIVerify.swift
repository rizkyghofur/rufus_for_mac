import Foundation
import CryptoKit

/// Computes PE/COFF Authenticode SHA-256 digests and checks UEFI bootloaders
/// against Microsoft's bundled Secure Boot DBX revocation lists (.efiauth2).
enum UEFIVerify {
    struct Report: Equatable {
        var loaders: [String] = []
        var revoked: [String] = []
        var unsigned: [String] = []
        var incomplete = false
    }

    static let sha256SignatureGUID: [UInt8] = [
        0x26, 0x16, 0xc4, 0xc1, 0x4c, 0x50, 0x92, 0x40,
        0xac, 0xa9, 0x41, 0xf9, 0x36, 0x93, 0x43, 0x28
    ]

    static func parseDBX(_ data: [UInt8]) throws -> Set<Data> {
        guard data.count >= 20 else { throw Transfer.mismatch }
        let authLength = data.number32(at: 16)
        var pos = 16 + authLength
        guard authLength >= 8, pos <= data.count else { throw Transfer.mismatch }
        var hashes = Set<Data>()
        while pos + 28 <= data.count {
            let listSize = data.number32(at: pos + 16)
            let headerSize = data.number32(at: pos + 20)
            let sigSize = data.number32(at: pos + 24)
            guard listSize >= 28, pos + listSize <= data.count else { throw Transfer.mismatch }
            if data[pos..<(pos + 16)].elementsEqual(sha256SignatureGUID), sigSize == 48 {
                var cur = pos + 28 + headerSize
                let end = pos + listSize
                while cur + 48 <= end {
                    hashes.insert(Data(data[(cur + 16)..<(cur + 48)]))
                    cur += 48
                }
            }
            pos += listSize
        }
        return hashes
    }

    /// Standard Microsoft PE/COFF Authenticode SHA-256 digest (excluding CheckSum,
    /// Certificate Table directory entry, and the trailing attribute certificate table).
    static func authenticodeSHA256(of data: [UInt8]) throws -> (machine: UInt16, digest: Data, signed: Bool) {
        guard data.count >= 128, data[0] == 0x4d, data[1] == 0x5a else { throw Transfer.mismatch }
        let pe = data.number32(at: 60)
        guard pe >= 64, pe + 24 <= data.count, data.number32(at: pe) == 0x4550 else { throw Transfer.mismatch }
        let machine = UInt16(data.number16(at: pe + 4))
        let sectionCount = data.number16(at: pe + 6)
        let optSize = data.number16(at: pe + 20)
        let opt = pe + 24
        guard opt + optSize <= data.count, optSize >= 96 else { throw Transfer.mismatch }
        let magic = data.number16(at: opt)
        guard magic == 0x10b || magic == 0x20b else { throw Transfer.mismatch }
        let checksumOff = opt + 64
        let dataDirOffset = magic == 0x20b ? 112 : 96
        guard optSize >= dataDirOffset else { throw Transfer.mismatch }
        let rvaCount = data.number32(at: opt + dataDirOffset - 4)
        let certDirOff = opt + dataDirOffset + 4 * 8
        let hasCertDir = rvaCount > 4 && certDirOff + 8 <= opt + optSize
        let certAddr = hasCertDir ? data.number32(at: certDirOff) : 0
        let certSize = hasCertDir ? data.number32(at: certDirOff + 4) : 0
        let headersSize = data.number32(at: opt + 60)
        guard headersSize >= opt + optSize, headersSize <= data.count else { throw Transfer.mismatch }
        let tableEnd = certAddr > 0 ? certAddr : data.count
        guard tableEnd >= headersSize, tableEnd <= data.count, certAddr + certSize <= data.count else {
            throw Transfer.mismatch
        }

        var hash = SHA256()
        hash.update(data: data[0..<checksumOff])
        if hasCertDir {
            hash.update(data: data[(checksumOff + 4)..<certDirOff])
            hash.update(data: data[(certDirOff + 8)..<headersSize])
        } else {
            hash.update(data: data[(checksumOff + 4)..<headersSize])
        }

        let secBase = opt + optSize
        guard secBase + sectionCount * 40 <= headersSize else { throw Transfer.mismatch }
        var sections: [(raw: Int, size: Int)] = []
        for i in 0..<sectionCount {
            let s = secBase + i * 40
            let rawSize = data.number32(at: s + 16)
            let rawPtr = data.number32(at: s + 20)
            if rawSize > 0 {
                guard rawPtr >= headersSize, rawPtr + rawSize <= tableEnd else { throw Transfer.mismatch }
                sections.append((rawPtr, rawSize))
            }
        }
        sections.sort { $0.raw < $1.raw }
        var hashedEnd = headersSize
        for sec in sections {
            hash.update(data: data[sec.raw..<(sec.raw + sec.size)])
            hashedEnd = max(hashedEnd, sec.raw + sec.size)
        }
        if hashedEnd < tableEnd {
            hash.update(data: data[hashedEnd..<tableEnd])
        }
        return (machine, Data(hash.finalize()), certSize > 0)
    }

    static func dbxName(for machine: UInt16) -> String? {
        switch machine {
        case 0x8664: return "dbx_x64.efiauth2"
        case 0xaa64: return "dbx_aarch64.efiauth2"
        case 0x014c: return "dbx_ia32.efiauth2"
        case 0x01c2, 0x01c4: return "dbx_arm.efiauth2"
        default: return nil
        }
    }

    static func inspectImage(_ url: URL) throws -> Report {
        let image = try Attachment(url,mount:true)
        defer { withExtendedLifetime(image) {} }
        guard let root = image.folder else { throw Installer.invalid }
        return inspect(root:root)
    }

    static func inspect(root: URL) -> Report {
        var report = Report()
        let candidates = ["efi/boot/bootx64.efi", "efi/boot/bootaa64.efi", "efi/boot/bootia32.efi", "efi/boot/bootarm.efi"]
        var cache: [String: Set<Data>] = [:]
        for rel in candidates {
            guard let file = try? WindowsToGo.find(rel, in: root) else { continue }
            report.loaders.append(rel)
            guard let raw = try? RawFile(reading:file), raw.length <= 32 << 20,
                  let info = try? authenticodeSHA256(of:raw.read(at:0,count:raw.length)) else {
                report.incomplete = true
                continue
            }
            if !info.signed { report.unsigned.append(rel) }
            if let dbxFile = dbxName(for: info.machine) {
                let revoked: Set<Data>
                if let cached = cache[dbxFile] {
                    revoked = cached
                } else if let dbxBytes = try? Boot.data(dbxFile), let parsed = try? parseDBX(dbxBytes) {
                    cache[dbxFile] = parsed
                    revoked = parsed
                } else {
                    report.incomplete = true
                    continue
                }
                if revoked.contains(info.digest) { report.revoked.append(rel) }
            } else { report.incomplete = true }
        }
        return report
    }
}
