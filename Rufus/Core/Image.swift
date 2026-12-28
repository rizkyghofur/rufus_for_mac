import Foundation
import CryptoKit

struct DiskImage: Equatable {
    let url: URL
    let size: Int
    let modified: Date
    let partitioned: Bool
    let vhdKind: VHD.Kind?
    let zipEntry: String?
    static let compressed = ["gz","xz","bz2","zip"]
    static let archives = ["wim","esd","swm"]
    var isWindowsArchive: Bool { Self.archives.contains(url.pathExtension.lowercased()) }
    static let extensions = ["iso","img","raw","dd","bin","dmg","vhd"] + compressed + archives
    var compressed: Bool { Self.compressed.contains(url.pathExtension.lowercased()) }
    var isISO: Bool { url.pathExtension.lowercased() == "iso" }
    var isDMG: Bool { url.pathExtension.lowercased() == "dmg" }
    var isVHD: Bool { vhdKind != nil }
    var isDynamicVHD: Bool {
        if case .dynamic = vhdKind { return true }
        return false
    }
    var diskSize: Int { vhdKind?.size ?? size }

    init(_ path: URL) throws {
        let url = path.resolvingSymlinksInPath()
        let ext = url.pathExtension.lowercased()
        let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        guard meta.isRegularFile == true, let n = meta.fileSize, n > 0, let date = meta.contentModificationDate,
              Self.extensions.contains(ext),
              n >= 512 || Self.compressed.contains(ext)
        else { throw BurnError(tr("Select a disk image of at least 512 bytes.", "Pilih image disk minimal 512 byte.")) }
        self.url = url
        size = n
        modified = date
        let head = try RawFile(reading: url).read(at: 0, count: min(n, 4096))
        var entry: String?
        if Self.compressed.contains(ext) {
            let magic: [String:[UInt8]] = ["gz":[31,139,8], "xz":[253,55,122,88,90,0], "bz2":[66,90,104], "zip":[80,75,3,4]]
            guard let prefix = magic[ext], head.starts(with: prefix) else {
                throw BurnError(tr("Choose a compressed disk image such as .img.xz or .zip.", "Pilih image disk terkompresi seperti .img.xz atau .zip."))
            }
            if ext == "zip" {
                entry = try Self.findZipEntry(url)
            } else {
                guard ["iso","img","raw","dd","bin"].contains(url.deletingPathExtension().pathExtension.lowercased()) else {
                    throw BurnError(tr("Choose a compressed disk image such as .img.xz.", "Pilih image disk terkompresi seperti .img.xz."))
                }
            }
        } else if n < 512 { throw Installer.invalid }
        zipEntry = entry
        if ext == "vhd" {
            vhdKind = try VHD.inspect(url)
        } else {
            vhdKind = nil
        }
        if Self.archives.contains(ext), !head.starts(with:"MSWIM".utf8) {
            throw WindowsToGo.unsupported
        }
        partitioned = n >= 512 && (head[510] == 0x55 && head[511] == 0xaa &&
            (0..<4).contains { head[450 + $0 * 16] != 0 }) ||
            (n >= 520 && head[512..<520].elementsEqual("EFI PART".utf8))
    }

    private static func findZipEntry(_ url: URL) throws -> String {
        let data = try Tool.run("/usr/bin/unzip", ["-Z1", url.path])
        let raw = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        let files = raw.filter { name in
            !name.hasSuffix("/") && !name.hasPrefix("__MACOSX/") && !name.hasPrefix("._") && !name.contains("/._")
        }
        let bad = CharacterSet(charactersIn: "*?[]\\")
        guard files.count == 1, let single = files.first, !single.hasPrefix("-"),
              !single.split(separator: "/").contains(".."),
              single.rangeOfCharacter(from: bad) == nil,
              ["iso","img","raw","dd","bin"].contains(URL(fileURLWithPath: single).pathExtension.lowercased()) else {
            throw BurnError(tr("ZIP archive must contain a single disk image (.iso, .img, .raw, .dd or .bin).",
                               "Arsip ZIP harus berisi satu image disk (.iso, .img, .raw, .dd atau .bin)."))
        }
        return single
    }

    // macOS gzip detects gzip, bzip2 and xz; unzip streams single-image ZIP archives.
    // Finish decompression and check the exit status before touching the target drive.
    func expand(_ input: FileHandle, to url: URL, limit: Int, report: (Double) throws -> Void) throws -> FileHandle {
        let available = try url.deletingLastPathComponent().resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        guard FileManager.default.createFile(atPath:url.path, contents:nil) else { throw CocoaError(.fileWriteUnknown) }
        let out = try FileHandle(forWritingTo:url)
        defer { try? out.close() }
        let process = Process(), pipe = Pipe()
        if let zipEntry {
            process.executableURL = URL(fileURLWithPath:"/usr/bin/unzip")
            process.arguments = ["-p", self.url.path, zipEntry]
            process.standardInput = FileHandle.nullDevice
        } else {
            process.executableURL = URL(fileURLWithPath:"/usr/bin/gzip")
            process.arguments = ["-dc"]
            process.standardInput = input
        }
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            try? pipe.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        var total = 0
        while let data = try autoreleasepool(invoking: { try pipe.fileHandleForReading.read(upToCount:1<<20) }), !data.isEmpty {
            guard data.count <= limit - total else { throw Transfer.tooSmall }
            if total >> 20 != (total + data.count) >> 20 || total == 0 {
                let frac = zipEntry == nil ? Double(try input.offset()) / Double(size) : Double(total) / Double(max(1, limit))
                try report(min(0.99, frac))
            }
            total += data.count
            guard total < available - (128<<20) else { throw CocoaError(.fileWriteOutOfSpace) }
            try out.write(contentsOf:data)
        }
        process.waitUntilExit()
        guard total >= 512, process.terminationStatus == 0 else {
            throw BurnError(tr("Cannot decompress this image. Check its integrity and format.", "Gagal mengekstrak image. Periksa integritas dan formatnya."))
        }
        try validate()
        try report(1)
        return try FileHandle(forReadingFrom:url)
    }

    func validate() throws {
        guard try DiskImage(url) == self else {
            throw BurnError(tr("Image changed. Select it again.", "Image berubah. Pilih ulang."))
        }
    }

    func hashes(progress: (Double) throws -> Void) throws -> String {
        var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha = SHA256(), long = SHA512()
        let input = try FileHandle(forReadingFrom: url)
        var offset = 0
        while let data = try autoreleasepool(invoking: { try input.read(upToCount: 1 << 20) }), !data.isEmpty {
            md5.update(data: data)
            sha1.update(data: data)
            sha.update(data: data)
            long.update(data: data)
            offset += data.count
            try progress(Double(offset) / Double(size))
        }
        try validate()
        func hex<T: Digest>(_ digest: T) -> String { digest.map { String(format: "%02x", $0) }.joined() }
        return "MD5\n\(hex(md5.finalize()))\n\nSHA-1\n\(hex(sha1.finalize()))\n\nSHA-256\n\(hex(sha.finalize()))\n\nSHA-512\n\(hex(long.finalize()))"
    }
}

final class Attachment {
    let device: String
    let folder: URL?
    init(_ url: URL, mount: Bool) throws {
        let existing = try Tool.plist(Tool.image, ["info", "-plist"])["images"] as? [[String: Any]] ?? []
        guard !existing.contains(where: { ($0["image-path"] as? String) == url.path }) else {
            throw BurnError(tr("Eject this image in Finder first.", "Keluarkan image ini dulu di Finder."))
        }
        var args = ["attach", "-readonly", "-nobrowse", "-noautoopen", "-plist"]
        if !mount { args.append("-nomount") }
        let entries = try Tool.plist(Tool.image, args + [url.path])["system-entities"] as? [[String: Any]] ?? []
        guard let node = entries.compactMap({ $0["dev-entry"] as? String }).min(by: { $0.count < $1.count }) else {
            throw BurnError(tr("Cannot open image.", "Tidak dapat membuka image."))
        }
        device = node
        folder = entries.compactMap { $0["mount-point"] as? String }.first.map { URL(fileURLWithPath: $0) }
    }

    deinit { _ = try? Tool.run(Tool.image, ["detach", device]) }
}
