import Foundation

/// BIOS boot records and boot files from Rufus 4.16. See Vendor/ and Boot/*.txt.
enum Boot {
    private final class Locator: NSObject {}
    static func url(_ name: String) throws -> URL {
        guard let result = Bundle(for: Locator.self).resourceURL?.appendingPathComponent("Boot/" + name),
              FileManager.default.fileExists(atPath: result.path) else { throw BurnError("Missing boot component — " + name) }
        return result
    }
    static func data(_ name: String) throws -> [UInt8] { try Array(Data(contentsOf: url(name))) }
    static func mbr(rufus: Bool = false) throws -> [UInt8] { try data(rufus ? "mbr_rufus.bin" : "mbr_syslinux.bin") }

    static func formatFAT(_ part: Region, label: String, cluster: Int, bits: Int = 32) throws {
        var args = ["-F", String(bits), "-S", String(part.sector), "-s", String(part.sectors), "-h", "255", "-u", "63",
                    "-o", String(part.startLBA), "-v", label]
        if cluster > 0 { args += ["-b", String(cluster)] }
        // macOS 13-15 newfs_msdos queries DKIOCGETBASE via ioctl and rejects plain files.
        // Attach the sparse staging file as a virtual raw disk so formatting works on macOS 13+.
        let attach = ["attach", "-imagekey", "diskimage-class=CRawDiskImage", "-nomount", "-nobrowse", "-plist", part.url.path]
        let entities = try Tool.plist(Tool.image, attach)["system-entities"] as? [[String: Any]]
        guard let dev = entities?.compactMap({ $0["dev-entry"] as? String }).min(by: { $0.count < $1.count }),
              dev.hasPrefix("/dev/disk") else { throw Transfer.mismatch }
        do {
            guard try Tool.info(dev)["VirtualOrPhysical"] as? String == "Virtual" else { throw Transfer.mismatch }
            try Tool.run("/sbin/newfs_msdos", args + ["/dev/r" + dev.dropFirst(5)])
        } catch {
            _ = try? Tool.run(Tool.image, ["detach", dev])
            throw error
        }
        try Tool.run(Tool.image, ["detach", dev])
        let boot = try RawFile(reading: part.url).read(at: 0, count: 512)
        let total = boot.number16(at: 19) == 0 ? boot.number32(at: 32) : boot.number16(at: 19)
        guard boot.number16(at: 11) == part.sector, total == part.sectors,
              boot.number32(at: 28) == part.startLBA, boot[13] > 0, boot[16] == 2 else { throw Transfer.mismatch }
        if bits == 16 {
            guard boot[54..<62].elementsEqual("FAT16   ".utf8) else { throw Transfer.mismatch }
        } else {
            guard boot.number16(at: 14) >= 32, boot.number32(at: 44) == 2, boot.number16(at: 50) == 6 else { throw Transfer.mismatch }
        }
    }

    static func fatLoader(_ part: Region, dos: Bool, microsoft: Bool = false) throws {
        let prefix = microsoft ? "br_fat32_" : dos ? "br_fat32fd_" : "br_fat32pe_"
        for base in [0, 6 * 512] {
            try part.put(data("br_fat32_0x0.bin"), at: base)
            try part.put([0x80], at: base + 64)
            try part.put(Array(data(prefix + "0x52.bin").prefix(918)), at: base + 0x52)
            try part.put(data(prefix + "0x3f0.bin"), at: base + 0x3f0)
            if !dos && !microsoft { try part.put(data(prefix + "0x1800.bin"), at: base + 0x1800) }
        }
    }

    static func ntfsLoader(_ part: Region) throws {
        try part.put(data("br_ntfs_0x0.bin"), at: 0)
        try part.put(data("br_ntfs_0x54.bin"), at: 0x54)
        let boot = try RawFile(reading: part.url).read(at: 0, count: 512)
        try part.put(boot, at: part.length - 512)
    }

    // Allocate 8.3 files only on a freshly generated blank FAT32 image,
    // where the root is cluster 2. Keep both FAT copies in sync.
    static func legacy(_ part: Region, mode: Mode, msdos: [(String,[UInt8])] = []) throws {
        let input = try RawFile(reading: part.url)
        let boot = try input.read(at: 0, count: 512)
        let cluster = Int(boot[13]) * 512, fat = boot.number16(at: 14) * 512
        let fatBytes = boot.number32(at: 36) * 512, root = fat + 2 * fatBytes
        let dir = try input.read(at: root, count: cluster)
        guard cluster >= 512, dir[32] == 0, dir[0] == 0 || dir[11] & 0x18 == 8 else { throw Transfer.mismatch }
        var next = 3
        var slot = dir[0] == 0 ? 0 : 1
        func add(_ name: String, _ body: [UInt8], flags: UInt8 = 0x20) throws {
            let count = (body.count + cluster - 1) / cluster
            guard (slot + 1) * 32 <= cluster, name.utf8.count == 11, count > 0, (next + count) * 4 < fatBytes else { throw Transfer.mismatch }
            var record = [UInt8](repeating: 0, count: 32)
            record.replaceSubrange(0..<11, with: name.utf8)
            record[11] = flags
            record.put(0x5821, at: 24, count: 2)
            record.put(next, at: 26, count: 2)
            record.put(body.count, at: 28, count: 4)
            try part.put(record, at: root + slot * 32)
            var chain = [UInt8](repeating: 0, count: count * 4)
            for i in 0..<count {
                chain.put(i == count - 1 ? 0x0fff_ffff : next + i + 1, at: i * 4, count: 4)
            }
            for base in [fat, fat + fatBytes] { try part.put(chain, at: base + next * 4) }
            try part.put(body, at: root + (next - 2) * cluster)
            next += count
            slot += 1
        }
        if mode == .msdos {
            guard msdos.count == 13 else { throw Transfer.mismatch }
            for (name, data) in msdos { try add(name, data, flags: name == "IO      SYS" || name == "MSDOS   SYS" ? 7 : 0x20) }
            try add("AUTOEXECBAT", Array("@echo off\r\nprompt $p$g\r\nver\r\n".utf8))
            try fatLoader(part, dos: false, microsoft: true)
        } else if mode == .dos {
            try add("KERNEL  SYS", data("KERNEL.SYS"), flags: 7)
            try add("COMMAND COM", data("COMMAND.COM"))
            try add("AUTOEXECBAT", Array("@echo off\r\nprompt $p$g\r\nver\r\n".utf8))
            try fatLoader(part, dos: true)
        } else if mode == .grub4dos {
            try add("GRLDR      ", data("grldr"))
        } else if mode == .syslinux || mode == .syslinux6 {
            let (loader, sector) = try syslinux(start: (root + cluster) / 512, v6: mode == .syslinux6)
            try add("LDLINUX SYS", loader, flags: 7)
            if mode == .syslinux6 { try add("LDLINUX C32", data("ldlinux.c32")) }
            try add("SYSLINUXCFG", Array("PROMPT 1\r\nTIMEOUT 0\r\n".utf8))
            for off in [0,3072] {
                try part.put(Array(sector.prefix(11)), at: off)
                try part.put([0x80], at: off + 64)
                try part.put(Array(sector[90..<512]), at: off + 90)
            }
        }
        for base in [512, 3584] {
            try part.put([UInt8](repeating: 255, count: 8), at: base + 488)
        }
    }

    // Port of SYSLINUX's libinstaller/syslxmod.c for a contiguous LDLINUX.SYS.
    private static func syslinux(start: Int, v6: Bool) throws -> ([UInt8],[UInt8]) {
        let name = v6 ? "ldlinux_v6" : "ldlinux_v4"
        var loader = try data(name + ".sys"), boot = try data(name + ".bss")
        let advOffset = v6 ? 5848 : 14232
        let magic = 0x3eb202fe
        guard loader.count == (v6 ? 68121 : 36488), boot.count == 512, loader.number32(at: 24) == magic,
              loader.number16(at: 46) == (v6 ? 5190 : 12454) else { throw Transfer.mismatch }
        let sectors = (loader.count + 511) / 512, words = loader.count / 4
        boot.put(start, at: 282, count: 4)
        boot.put(0, at: 288, count: 4)
        loader.put(sectors, at: 32, count: 2)
        loader.put(2, at: 34, count: 2)
        loader.put(words, at: 36, count: 4)
        loader.put(0, at: 40, count: 4)
        loader.replaceSubrange(494..<(494 + 1920), with: repeatElement(UInt8(0), count: 1920))
        for i in 1..<sectors {
            loader.put(start + i, at: 494 + (i - 1) * 10, count: 8)
            loader.put(1, at: 502 + (i - 1) * 10, count: 2)
        }
        loader.put(start + sectors, at: advOffset, count: 8)
        loader.put(start + sectors + 1, at: advOffset + 8, count: 8)
        var checksum = magic
        for i in 0..<words { checksum -= loader.number32(at: i * 4) }
        loader.put(checksum, at: 40, count: 4)
        loader += repeatElement(UInt8(0), count: sectors * 512 - loader.count)
        var adv = [UInt8](repeating: 0, count: 512)
        adv.put(0x5a2d2fa5, at: 0, count: 4)
        adv.put(0xa3041767, at: 4, count: 4)
        adv.put(0xdd28bf64, at: 508, count: 4)
        return (loader + adv + adv, boot)
    }
}
