import XCTest

/// The only destructive integration target is a new, sparse file created by this test.
private struct VirtualDisk: Target {
    let image: URL
    let node: String
    let size = 768 << 20
    let sector = 512

    init(_ url: URL) throws {
        image = url
        let file = try FileHandle(forWritingTo: image)
        try file.truncate(atOffset: UInt64(size))
        try file.close()
        let result = try Tool.plist(Tool.image, ["attach", "-nomount", "-imagekey", "diskimage-class=CRawDiskImage", "-plist", image.path])
        let entries = result["system-entities"] as? [[String: Any]]
        guard let path = entries?.first?["dev-entry"] as? String, path.hasPrefix("/dev/disk") else { throw Drive.changed }
        node = String(path.dropFirst(5))
        try validate()
    }

    func validate() throws {
        let info = try Tool.info(node)
        let images = try Tool.plist(Tool.image, ["info", "-plist"])["images"] as? [[String: Any]]
        let ours = images?.first { ($0["image-path"] as? String).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() } == image.resolvingSymlinksInPath() }
        let entries = ours?["system-entities"] as? [[String: Any]]
        guard entries?.contains(where: { $0["dev-entry"] as? String == "/dev/" + node }) == true, info["Size"] as? Int == size,
              info["BusProtocol"] as? String == "Disk Image", info["VirtualOrPhysical"] as? String == "Virtual",
              info["WholeDisk"] as? Bool == true else { throw Drive.changed }
    }

    func detach() {
        if (try? validate()) != nil { _ = try? Tool.run(Tool.image, ["detach", "/dev/" + node]) }
    }
}

final class VirtualDiskTests: TempCase {
    func testUEFICopyAndRemount() throws {
        _ = try make("fixture/EFI/BOOT/BOOTX64.EFI", Data(repeating: 5, count: 4096))
        _ = try make("fixture/sources/data.bin", Data(repeating: 7, count: 2000000))
        let iso = root.appendingPathComponent("test.iso")
        try Tool.run(Tool.image, ["makehybrid", "-iso", "-joliet", "-o", iso.path, root.appendingPathComponent("fixture").path])
        var o = Options()
        o.mode = .uefi
        o.image = try DiskImage(iso)
        o.eject = false
        o.cluster = 4096
        try exercise(o)
    }

    func testDDOnVirtualDisk() throws {
        var o = Options()
        o.image = try DiskImage(make("hybrid.img", Data(repeating: 9, count: (4 << 20) + 512)))
        o.eject = false
        let disk = try VirtualDisk(make("dd.img", Data()))
        defer { disk.detach() }
        try disk.validate()
        try XCTSkipUnless(access("/dev/r" + disk.node, R_OK | W_OK) == 0, "Raw disk access requires authorization")
        var steps = Set<String>()
        _ = try UsbWriter(drive: disk, options: o) { phase, _ in steps.insert(phase) }.run()
        XCTAssertTrue(steps.contains(tr("Verifying", "Memverifikasi")))
    }

    func testStagedNTFSAndFreeDOS() throws {
        for mode in [Mode.dos, .format] {
            var o = Options()
            o.choose(mode)
            if mode == .format { o.fs = "NTFS" }
            o.eject = false
            let disk = try VirtualDisk(make("\(mode).img", Data()))
            defer { disk.detach() }
            try disk.validate()
            try XCTSkipUnless(access("/dev/r" + disk.node, R_OK | W_OK) == 0)
            var steps = Set<String>()
            _ = try UsbWriter(drive: disk, options: o) { phase,_ in steps.insert(phase) }.run()
            try disk.validate()
            XCTAssertTrue(steps.contains(tr("Verifying partitions","Memverifikasi partisi")))
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath:"/dev/r" + disk.node))
            try handle.seek(toOffset:1<<20)
            let sector = try XCTUnwrap(try handle.read(upToCount:512))
            try handle.close()
            XCTAssertTrue(String(decoding:sector,as:UTF8.self).contains(mode == .dos ? "FAT32" : "NTFS"))
        }
    }

    func testExfatMBR() throws {
        var o = Options()
        o.mode = .format
        o.fs = "ExFAT"
        o.scheme = "MBR"
        o.eject = false
        try exercise(o)
    }

    private func exercise(_ options: Options) throws {
        let target = try VirtualDisk(make("disposable.img", Data()))
        defer { target.detach() }
        var steps = [String]()
        let writer = UsbWriter(drive: target, options: options) { title, _ in
            if steps.last != title { print(title); steps.append(title) }
        }
        _ = try writer.run()
        try target.validate()
        XCTAssertFalse(steps.isEmpty)
        let info = try Tool.info(target.node)
        if options.fs == "ExFAT" {
            let part = try Tool.info(target.node + "s1")
            XCTAssertEqual(part["FilesystemType"] as? String,"exfat")
        }
        XCTAssertEqual(info["Content"] as? String, options.scheme == "GPT" ? "GUID_partition_scheme" : "FDisk_partition_scheme")
    }
}
