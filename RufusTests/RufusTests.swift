import XCTest
import CryptoKit
import DiskArbitration

class TempCase: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func make(_ path: String, _ data: Data) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }
}

final class RufusTests: TempCase {
    func testOnlyRemovableUSB() {
        let valid: [String: Any] = ["DAMediaWhole":true, "DAMediaRemovable":true, "DAMediaWritable":true,
                                    "DADeviceInternal":false, "DAMediaKind":"IOMedia", "DADeviceProtocol":"USB"]
        XCTAssertTrue(Drive.allowed(valid))
        var fixed = valid
        fixed["DAMediaRemovable"] = false
        XCTAssertTrue(Drive.allowed(fixed,includeFixed:true))
        fixed["DADeviceInternal"] = true
        XCTAssertFalse(Drive.allowed(fixed,includeFixed:true))
        for key in valid.keys {
            var copy = valid
            copy[key] = nil
            XCTAssertFalse(Drive.allowed(copy))
        }
        for (key, value) in ["DAMediaWhole":false, "DAMediaRemovable":false, "DAMediaWritable":false, "DADeviceInternal":true] {
            var copy = valid
            copy[key] = value
            XCTAssertFalse(Drive.allowed(copy))
        }
    }

    func testInvalidOptions() throws {
        var o = Options()
        XCTAssertThrowsError(try o.check(8 << 30))
        o.mode = .format
        o.fs = "invalid"
        XCTAssertThrowsError(try o.check(8 << 30))
        o.fs = "FAT32"
        o.cluster = 32768
        XCTAssertThrowsError(try o.check(512 << 20))
        o.label = "-bad"
        XCTAssertThrowsError(try o.check(8 << 30))
        XCTAssertEqual(Options.labelFor("Win 11/x64.."), "WIN_11_X64_")
    }

    func testRawVerifyPaddingAndCancel() throws {
        let n = (1 << 20) + 3
        let source = try FileHandle(forReadingFrom: make("input.img", Data(repeating: 7, count: n)))
        let out = try FileHandle(forUpdating: make("test", Data()))
        let fd = out.fileDescriptor
        func transfer(_ action: Transfer.Action) throws {
            try Transfer.run(action, source: source.fileDescriptor, disk: fd, size: n, sector: 4096) { _ in }
        }
        try transfer(.write)
        XCTAssertEqual(try out.seekToEnd(), (1 << 20) + 4096)
        try transfer(.verify)
        XCTAssertThrowsError(try Transfer.run(.zero, disk: fd, size: n, sector: 4096) { _ in throw CancellationError() })
        try transfer(.verify)
        try transfer(.zero)
        XCTAssertThrowsError(try transfer(.verify))
    }

    func testOldBackupHeaderOnly() throws {
        var image = Data(repeating: 4, count: 2048)
        let path = try make("old.img", image)
        let out = try FileHandle(forUpdating: path)
        try Transfer.clearBackupGPT(disk: out.fileDescriptor, size: image.count, sector: 512)
        XCTAssertEqual(try Data(contentsOf: path), image)
        try out.seek(toOffset: 1536)
        try out.write(contentsOf: Data("EFI PART".utf8))
        try Transfer.clearBackupGPT(disk: out.fileDescriptor, size: image.count, sector: 512)
        image.replaceSubrange(1536..<2048, with: Data(count: 512))
        XCTAssertEqual(try Data(contentsOf: path), image)
    }

    func testImageAndHash() throws {
        var data = Data(count: 1024)
        let file = try make("source.iso", data)
        let image = try DiskImage(file)
        XCTAssertFalse(image.partitioned)
        XCTAssertTrue(try image.hashes { _ in }.contains("5f70bf18a086007016e948b04aed3b82103a36bea41755b6cddfaf10ace3c6ef"))
        data[450] = 0xee
        data[510] = 0x55
        data[511] = 0xaa
        try data.write(to: file)
        XCTAssertTrue(try DiskImage(file).partitioned)
        XCTAssertThrowsError(try image.validate())
        XCTAssertThrowsError(try DiskImage(make("empty.img", Data())))
    }

    func testInstallerRejectsLinksAndMissingEFI() throws {
        _ = try make("files/data", Data([1]))
        let dir = root.appendingPathComponent("files")
        XCTAssertThrowsError(try Installer(dir))
        _ = try make("files/EFI/BOOT/BOOTAA64.EFI", Data([2]))
        let plan = try Installer(dir)
        let out = root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try plan.transfer(out, verify: false) { _ in }
        try plan.transfer(out, verify: true) { _ in }
        _ = try make("output/data", Data([8]))
        XCTAssertThrowsError(try plan.transfer(out, verify: true) { _ in })
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link"), withDestinationURL: out)
        XCTAssertThrowsError(try Installer(dir))
    }

    func testSplitAndRejectCorruptWIM() throws {
        var buf = [UInt8](repeating: 0, count: 508)
        buf.replaceSubrange(0..<5, with: "MSWIM".utf8)
        buf.put(208, at: 8, count: 4)
        buf.put(1, at: 42, count: 2)
        buf.put(100, at: 48, count: 7)
        buf.put(408, at: 56, count: 8)
        for i in 0...1 {
            buf.put(100, at: 408 + i * 50, count: 7)
            buf.put(208 + i * 100, at: 416 + i * 50, count: 8)
        }
        let url = try make("sources/install.wim", Data(buf))
        _ = try make("EFI/BOOT/BOOTX64.EFI", Data([1]))
        let plan = try Installer(root, limit: 400, partSize: 400)
        XCTAssertEqual(Set(plan.files.map(\.path)), ["EFI/BOOT/BOOTX64.EFI","sources/install.swm","sources/install2.swm"])
        let splitter = try WimSplitter(url, limit: 400)
        var part = [UInt8]()
        try splitter.write(part: 1) { part += $0 }
        XCTAssertEqual(part.count, 358)
        XCTAssertEqual(part.number16(at: 40), 2)
        XCTAssertEqual(part.number16(at: 42), 2)
        buf.put(-1, at: 56, count: 8)
        try Data(buf).write(to: url)
        XCTAssertThrowsError(try WimSplitter(url, limit: 400))
    }

    func testSaveAndInspectVHD() throws {
        var raw = Data(repeating: 0x3a, count: 65536)
        raw[450] = 0x0c
        raw[510] = 0x55
        raw[511] = 0xaa
        let disk = try make("src.img", raw)
        let input = try FileHandle(forReadingFrom: disk)
        defer { try? input.close() }

        let imgOut = root.appendingPathComponent("backup.img")
        FileManager.default.createFile(atPath: imgOut.path, contents: nil)
        let imgHandle = try FileHandle(forUpdating: imgOut)
        let imgHash = try Transfer.save(disk: input.fileDescriptor, to: imgHandle.fileDescriptor, size: raw.count, sector: 512, vhd: false) { _ in }
        try imgHandle.close()
        XCTAssertEqual(try Data(contentsOf: imgOut), raw)
        XCTAssertEqual(imgHash, SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined())

        let vhdOut = root.appendingPathComponent("backup.vhd")
        FileManager.default.createFile(atPath: vhdOut.path, contents: nil)
        let vhdHandle = try FileHandle(forUpdating: vhdOut)
        let vhdHash = try Transfer.save(disk: input.fileDescriptor, to: vhdHandle.fileDescriptor, size: raw.count, sector: 512, vhd: true) { _ in }
        try vhdHandle.close()
        let vhdData = try Data(contentsOf: vhdOut)
        XCTAssertEqual(vhdData.count, raw.count + 512)
        XCTAssertEqual(vhdHash, SHA256.hash(data: vhdData).map { String(format: "%02x", $0) }.joined())
        let parsed = try DiskImage(vhdOut)
        XCTAssertTrue(parsed.isVHD)
        XCTAssertFalse(parsed.isDynamicVHD)
        XCTAssertEqual(parsed.diskSize, raw.count)
        XCTAssertTrue(parsed.partitioned)

        // Corrupt checksum must be rejected.
        var bad = vhdData
        bad[bad.count - 10] ^= 0xff
        let badUrl = try make("bad.vhd", bad)
        XCTAssertThrowsError(try DiskImage(badUrl))

        // Differencing VHD (type 4) with valid checksum must be rejected.
        var diff = [UInt8](vhdData)
        let base = diff.count - 512
        VHD.putBE(&diff, 4, at: base + 60, count: 4)
        let sum = VHD.checksum(Array(diff[base..<diff.count]), skip: 64)
        VHD.putBE(&diff, UInt64(sum), at: base + 64, count: 4)
        let diffUrl = try make("diff.vhd", Data(diff))
        XCTAssertThrowsError(try DiskImage(diffUrl))
    }

    func testBackupReadbackRejectsCorruption() throws {
        let size = 2 << 20
        let input = try FileHandle(forReadingFrom:make("src.img",Data(repeating:19,count:size)))
        defer { try? input.close() }
        for vhd in [false,true] {
            let output = try FileHandle(forUpdating:make(vhd ? "bad.vhd" : "bad.img",Data()))
            defer { try? output.close() }
            var changed = false
            XCTAssertThrowsError(try Transfer.save(disk:input.fileDescriptor,to:output.fileDescriptor,
                                                   size:size,sector:512,vhd:vhd) { progress in
                if progress == 0.5 {
                    // Change an already flushed byte in the data or VHD footer.
                    try output.seek(toOffset:vhd ? UInt64(size) : 0)
                    try output.write(contentsOf:Data([1]))
                    changed = true
                }
            }) { error in
                XCTAssertEqual(error.localizedDescription,Transfer.mismatch.localizedDescription)
            }
            XCTAssertTrue(changed)
        }
        XCTAssertEqual(try VHD.footer(size:2 << 40).count,512)
        XCTAssertThrowsError(try VHD.footer(size:(2 << 40) + 512))
    }

    func testDynamicVHDExpansion() throws {
        let virtualSize = 16384
        let blockSize = 4096 // 8 sectors per block
        // Layout: 0..512 footer copy, 512..1536 dynamic header, 1536..2048 BAT,
        // 2048..6656 block 0 (512 bitmap + 4096 data), 6656..11264 block 2, 11264..11776 footer.
        var footer = try VHD.footer(size: virtualSize, timestamp: 123456)
        VHD.putBE(&footer, 512, at: 16, count: 8)
        VHD.putBE(&footer, 3, at: 60, count: 4)
        VHD.putBE(&footer, UInt64(VHD.checksum(footer, skip: 64)), at: 64, count: 4)

        var header = [UInt8](repeating: 0, count: 1024)
        header.replaceSubrange(0..<8, with: "cxsparse".utf8)
        VHD.putBE(&header, UInt64.max, at: 8, count: 8)
        VHD.putBE(&header, 1536, at: 16, count: 8)
        VHD.putBE(&header, 0x0001_0000, at: 24, count: 4)
        VHD.putBE(&header, 4, at: 28, count: 4)
        VHD.putBE(&header, UInt64(blockSize), at: 32, count: 4)
        VHD.putBE(&header, UInt64(VHD.checksum(header, skip: 36)), at: 36, count: 4)

        var bat = [UInt8](repeating: 0xff, count: 512)
        VHD.putBE(&bat, 2048 / 512, at: 0, count: 4)  // block 0
        VHD.putBE(&bat, 6656 / 512, at: 8, count: 4)  // block 2

        var blk0Bmp = [UInt8](repeating: 0, count: 512)
        blk0Bmp[0] = 0b1010_0100 // sectors 0, 2, 5
        var blk0Data = [UInt8](repeating: 0xee, count: blockSize)
        blk0Data.replaceSubrange(0..<512, with: repeatElement(UInt8(0x11), count: 512))
        blk0Data.replaceSubrange(1024..<1536, with: repeatElement(UInt8(0x22), count: 512))
        blk0Data.replaceSubrange(2560..<3072, with: repeatElement(UInt8(0x33), count: 512))

        var blk2Bmp = [UInt8](repeating: 0, count: 512)
        blk2Bmp[0] = 0b0000_0001 // sector 7
        var blk2Data = [UInt8](repeating: 0xdd, count: blockSize)
        blk2Data.replaceSubrange(3584..<4096, with: repeatElement(UInt8(0x44), count: 512))

        let vhdBytes = Data(footer + header + bat + blk0Bmp + blk0Data + blk2Bmp + blk2Data + footer)
        let vhdUrl = try make("dynamic.vhd", vhdBytes)
        let img = try DiskImage(vhdUrl)
        XCTAssertTrue(img.isDynamicVHD)
        XCTAssertEqual(img.diskSize, virtualSize)

        let outUrl = root.appendingPathComponent("expanded.img")
        let handle = try VHD.expand(vhdUrl, to: outUrl, limit: virtualSize) { _ in }
        let expanded = try XCTUnwrap(try handle.readToEnd())
        try handle.close()
        var expected = Data(count: virtualSize)
        expected.replaceSubrange(0..<512, with: Data(repeating: 0x11, count: 512))
        expected.replaceSubrange(1024..<1536, with: Data(repeating: 0x22, count: 512))
        expected.replaceSubrange(2560..<3072, with: Data(repeating: 0x33, count: 512))
        expected.replaceSubrange((2 * blockSize + 3584)..<(2 * blockSize + 4096), with: Data(repeating: 0x44, count: 512))
        XCTAssertEqual(expanded, expected)
        XCTAssertThrowsError(try VHD.expand(vhdUrl, to: root.appendingPathComponent("small.img"), limit: 8192) { _ in })

        // Syntactically valid checksums cannot compensate for impossible geometry.
        func reject(_ bytes: [UInt8]) throws {
            let url = try make("invalid.vhd",Data(bytes))
            let out = root.appendingPathComponent("should-not-exist.img")
            XCTAssertThrowsError(try DiskImage(url))
            XCTAssertThrowsError(try VHD.expand(url,to:out,limit:virtualSize) { _ in })
            XCTAssertFalse(FileManager.default.fileExists(atPath:out.path))
        }
        var broken = header
        VHD.putBE(&broken,2,at:28,count:4)
        VHD.putBE(&broken,UInt64(VHD.checksum(broken,skip:36)),at:36,count:4)
        var bytes = Array(vhdBytes)
        bytes.replaceSubrange(512..<1536,with:broken)
        try reject(bytes)
        for invalidSector in [3,4,5,22] {
            bytes = Array(vhdBytes)
            VHD.putBE(&bytes,UInt64(invalidSector),at:1544,count:4)
            try reject(bytes)
        }
        VHD.putBE(&footer,UInt64(Int.max - 511),at:16,count:8)
        VHD.putBE(&footer,UInt64(VHD.checksum(footer,skip:64)),at:64,count:4)
        bytes = Array(vhdBytes)
        bytes.replaceSubrange((bytes.count-512)..<bytes.count,with:footer)
        try reject(bytes)
    }

    func testZipDiskImage() throws {
        let payload = Data(repeating: 0x5c, count: 8192)
        let imgFile = try make("zipsrc/boot.img", payload)
        let zipUrl = root.appendingPathComponent("disk.zip")
        try Tool.run("/usr/bin/zip", ["-j", "-q", zipUrl.path, imgFile.path])
        let img = try DiskImage(zipUrl)
        XCTAssertTrue(img.compressed)
        XCTAssertEqual(img.zipEntry, "boot.img")
        let out = root.appendingPathComponent("unzipped.img")
        let h = try img.expand(FileHandle(forReadingFrom: zipUrl), to: out, limit: payload.count) { _ in }
        XCTAssertEqual(try h.readToEnd(), payload)
        try h.close()
        XCTAssertThrowsError(try img.expand(FileHandle(forReadingFrom: zipUrl), to: root.appendingPathComponent("tiny.img"), limit: 4096) { _ in })

        let txt = try make("zipsrc/readme.txt", Data("hi".utf8))
        let multiZip = root.appendingPathComponent("multi.zip")
        try Tool.run("/usr/bin/zip", ["-j", "-q", multiZip.path, imgFile.path, txt.path])
        XCTAssertThrowsError(try DiskImage(multiZip))

        let txtZip = root.appendingPathComponent("txt.zip")
        try Tool.run("/usr/bin/zip", ["-j", "-q", txtZip.path, txt.path])
        XCTAssertThrowsError(try DiskImage(txtZip))
    }

    func testBadBlocksAndFakeCapacityDetection() throws {
        let size = 2 << 20
        let path = try make("usb.img", Data(count: size))
        let h = try FileHandle(forUpdating: path)
        defer { try? h.close() }
        let fd = h.fileDescriptor
        var sawWrite = false, sawVerify = false
        try Transfer.badBlocks(disk: fd, size: size, sector: 512, seed: 42, flush: { _ in true }) { verifying, _ in
            if verifying { sawVerify = true } else { sawWrite = true }
        }
        XCTAssertTrue(sawWrite && sawVerify)

        // Simulate fake drive wrap-around: tail sector overwrote sector 0.
        XCTAssertThrowsError(try Transfer.badBlocks(disk: fd, size: size, sector: 512, seed: 99, flush: { _ in true }, afterWrite: {
            try h.seek(toOffset: UInt64(size - 512))
            let tail = try XCTUnwrap(try h.read(upToCount: 512))
            try h.seek(toOffset: 0)
            try h.write(contentsOf: tail)
        }) { _, _ in })

        // Simulate silent write drop past 1 MiB (zeroed sector).
        XCTAssertThrowsError(try Transfer.badBlocks(disk: fd, size: size, sector: 4096, seed: 77, flush: { _ in true }, afterWrite: {
            try h.seek(toOffset: UInt64(1 << 20))
            try h.write(contentsOf: Data(count: 4096))
        }) { _, _ in })

        // Cancellation mid-write must abort cleanly.
        XCTAssertThrowsError(try Transfer.badBlocks(disk: fd, size: size, sector: 512, seed: 11, flush: { _ in true }) { _, _ in
            throw CancellationError()
        })
    }

    func testMultilanguageLookup() {
        let prefs = UserDefaults.standard
        let saved = prefs.string(forKey: "language")
        defer { prefs.set(saved, forKey: "language") }
        let expected: [(String, String)] = [
            ("en", "START"),
            ("id", "MULAI"),
            ("ms", "MULA"),
            ("de", "START"),
            ("ja", "スタート"),
            ("zh-Hans", "开始")
        ]
        for (code, want) in expected {
            prefs.set(code, forKey: "language")
            XCTAssertEqual(tr("START", "MULAI"), want, code)
            XCTAssertFalse(tr("Drive Properties", "Properti Drive").isEmpty)
        }
        prefs.set("xx-invalid", forKey: "language")
        XCTAssertNotEqual(AppLanguage.current(), "xx-invalid")
    }
}
