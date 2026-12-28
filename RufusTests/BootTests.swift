import XCTest

final class BootTests: TempCase {
    func media(_ o: Options, size: Int = 256 << 20, source: URL? = nil) throws -> MediaLayout {
        try o.check(size)
        let scratch = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        return try BootMedia(settings: o, temp: scratch, size: size) { _,_ in }.prepare(from:source)
    }

    func testLegacyRecordsAndFAT() throws {
        for mode in [Mode.dos,.grub,.syslinux,.grub4dos,.syslinux6] {
            var o = Options()
            o.choose(mode)
            let layout = try media(o)
            let disk = try make("legacy.img", Data())
            let file = try FileHandle(forUpdating: disk)
            try file.truncate(atOffset: UInt64(layout.size))
            try layout.transfer(to: file.fileDescriptor, verify: true) { _,_ in }
            try file.close()
            let input = try RawFile(reading: disk)
            let mbr = try input.read(at: 0,count:512)
            XCTAssertEqual(mbr[446],128)
            XCTAssertEqual(mbr[450],12)
            XCTAssertEqual(mbr.number32(at:454),2048)
            XCTAssertEqual(mbr.number16(at:510),0xaa55)
            let bpb = try input.read(at:1<<20,count:512)
            XCTAssertEqual(bpb.number32(at:28),2048)
            let base = (1<<20) + 512 * (bpb.number16(at:14) + 2*bpb.number32(at:36))
            let dir = try input.read(at:base,count:512)
            if mode == .dos {
                XCTAssertTrue(String(decoding: dir,as:UTF8.self).contains("KERNEL  SYS"))
                XCTAssertEqual(try input.read(at:base + Int(bpb[13])*512,count:46256), try Boot.data("KERNEL.SYS"))
            } else if mode == .grub4dos {
                XCTAssertTrue(String(decoding:dir,as:UTF8.self).contains("GRLDR      "))
                XCTAssertEqual(try input.read(at:512,count:7680), Array(try Boot.data("grldr.mbr").dropFirst(512)))
            } else if mode == .syslinux || mode == .syslinux6 {
                XCTAssertTrue(String(decoding: dir,as:UTF8.self).contains("LDLINUX SYS"))
                XCTAssertEqual(bpb.number32(at:282), (base - (1<<20))/512 + Int(bpb[13]))
                let loader = try input.read(at:base + Int(bpb[13])*512,count:mode == .syslinux ? 36488 : 68120)
                let sum = stride(from:0,to:loader.count,by:4).reduce(0) { $0 + loader.number32(at:$1) }
                XCTAssertEqual(sum & 0xffff_ffff, 0x3eb202fe)
            } else {
                XCTAssertEqual(try input.read(at:512,count:42742),try Boot.data("core.img"))
            }
            _ = try Tool.run("/sbin/fsck_msdos", ["-n",layout.first.url.path])
        }
    }

    func testExtVariants() throws {
        for fs in ["ext2","ext3","ext4"] {
            var o = Options()
            o.choose(.format)
            o.fs = fs
            let part = try media(o).first
            let superblock = try RawFile(reading:part.url).read(at:1024,count:256)
            XCTAssertEqual(superblock.number16(at:56),0xef53)
            XCTAssertEqual(superblock.number32(at:92) & 4 != 0, fs != "ext2")
            XCTAssertEqual(superblock.number32(at:96) & 64 != 0, fs == "ext4")
        }
    }

    func testWindowsSetup() throws {
        let files = root.appendingPathComponent("win")
        for name in ["sources/boot.wim","sources/install.wim","setup.exe","EFI/BOOT/BOOTX64.EFI"] {
            _ = try make("win/" + name,Data([1]))
        }
        var o = Options()
        o.choose(.uefi)
        o.image = try DiskImage(make("win.iso",Data(count:2048)))
        o.windows.computer = "PC</Name>"
        XCTAssertThrowsError(try o.check(256<<20))
        o.windows = WindowsSetup(computer:"USER-PC", region:"id-ID",zone:"SE Asia Standard Time",noExpress:true)
        let plan = try Installer(files,windows:o.windows)
        let xml = try XCTUnwrap(plan.answer)
        let doc = try XMLDocument(data:xml)
        XCTAssertEqual(doc.rootElement()?.name,"unattend")
        let text = String(decoding:xml,as:UTF8.self)
        XCTAssertFalse(text.contains("Optional("))
        for part in ["processorArchitecture=\"amd64\"","USER-PC","id-ID","SE Asia Standard Time","<ProtectYourPC>3"] { XCTAssertTrue(text.contains(part)) }
        let fat = root.appendingPathComponent("fat")
        try FileManager.default.createDirectory(at:fat,withIntermediateDirectories:false)
        for verify in [false,true] { try plan.transfer(fat,verify:verify) { _ in } }
        XCTAssertEqual(try Data(contentsOf:fat.appendingPathComponent("Autounattend.xml")),xml)
        o.scheme = "MBR"
        let layout = try media(o,source:files)
        let volume = try Attachment(layout.first.url,mount:true)
        defer { withExtendedLifetime(volume) {} }
        let file = try XCTUnwrap(volume.folder).appendingPathComponent("Autounattend.xml")
        XCTAssertEqual(try Data(contentsOf:file), xml)
        o.fs = "NTFS"
        let ntfs = try media(o,source:files).first
        let tool = try Boot.url("wimlib-imagex").path
        let snapshot = root.appendingPathComponent("windows.wim")
        try Tool.run(tool,["capture",ntfs.url.path,snapshot.path,"test","--compress=none"])
        let content = try Tool.run(tool,["extract",snapshot.path,"1","/Autounattend.xml","--to-stdout"])
        XCTAssertEqual(content,xml)
        _ = try make("win/AUTOUNATTEND.XML",Data([1]))
        XCTAssertThrowsError(try Installer(files,windows:o.windows))
        o.choose(.raw)
        XCTAssertFalse(o.windows.enabled)
    }

    func testNTFSAndUEFI() throws {
        var o = Options()
        o.choose(.uefi)
        o.image = try DiskImage(make("test.iso",Data(count:2048)))
        o.fs = "NTFS"
        _ = try make("source/efi/boot/bootx64.efi",Data("testEFI".utf8))
        _ = try make("source/bootmgr",Data("mgr".utf8))
        let layout = try media(o,source:root.appendingPathComponent("source"))
        let device = try make("ntfs-gpt.img",Data())
        let handle = try FileHandle(forUpdating: device)
        try handle.truncate(atOffset: UInt64(layout.size))
        try layout.transfer(to:handle.fileDescriptor,verify:true) { _,_ in }
        try handle.close()
        let input = try RawFile(reading:device)
        XCTAssertEqual(try input.read(at:512,count:8),Array("EFI PART".utf8))
        XCTAssertEqual(try input.read(at:layout.size-512,count:8),Array("EFI PART".utf8))
        XCTAssertEqual(try input.read(at:(1<<20)+3,count:8),Array("NTFS    ".utf8))
        let esp = try XCTUnwrap(layout.second)
        XCTAssertEqual(try input.read(at:esp.offset,count:esp.length),try Boot.data("uefi-ntfs.img"))
        let snapshot = root.appendingPathComponent("result.wim")
        let tool = try Boot.url("wimlib-imagex").path
        try Tool.run(tool,["capture",layout.first.url.path,snapshot.path,"test","--compress=none"])
        let content = try Tool.run(tool,["extract",snapshot.path,"1","/efi/boot/bootx64.efi","--to-stdout"])
        XCTAssertEqual(content,Data("testEFI".utf8))
        let entities = try Tool.plist(Tool.image,["attach","-readonly","-nomount","-imagekey","diskimage-class=CRawDiskImage","-plist",device.path])["system-entities"] as? [[String:Any]]
        let node = try XCTUnwrap(entities?.compactMap { $0["dev-entry"] as? String }.min { $0.count < $1.count })
        defer { _ = try? Tool.run(Tool.image,["detach",node]) }
        let info = try Tool.info(node)
        XCTAssertEqual(info["Content"] as? String,"GUID_partition_scheme")
        XCTAssertEqual(entities?.count,3)
    }

    func testLegacyWindowsISO() throws {
        var o = Options()
        o.choose(.uefi)
        o.image = try DiskImage(make("win.iso",Data(count:2048)))
        _ = try make("files/bootmgr",Data([1]))
        _ = try make("files/boot/BCD",Data([1]))
        let files = root.appendingPathComponent("files")
        XCTAssertThrowsError(try media(o,source:files))
        o.scheme = "MBR"
        for fs in ["NTFS","FAT32"] {
            o.fs = fs
            let layout = try media(o,source:files)
            let boot = try RawFile(reading:layout.first.url).read(at:0,count:8192)
            XCTAssertEqual(boot.number32(at:28),2048)
            XCTAssertEqual(boot.number16(at:510),0xaa55)
            if fs == "FAT32" { try Tool.run("/sbin/fsck_msdos", ["-n",layout.first.url.path]) }
        }
    }

    func testCompressedDD() throws {
        let xz = try make("small.img.xz",XCTUnwrap(Data(base64Encoded:"/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4A//ABldABVv+7/+o7Fe5fg/sqomVfhocEFwFQ4kGM8AAAAAdP6SrHrVy6cAATWAIAAAAG9dNoaxxGf7AgAAAAAEWVo=")))
        let result = try DiskImage(xz).expand(FileHandle(forReadingFrom:xz),to:root.appendingPathComponent("tiny.img"),limit:4096) { _ in }
        XCTAssertEqual(try result.readToEnd(), Data(repeating:42,count:4096))
        let data = Data(repeating:42,count:3<<20)
        let raw = try make("test.img",data)
        for ext in ["gz","bz2"] {
            let encoded = try Tool.run("/usr/bin/" + (ext == "gz" ? "gzip" : "bzip2"), ["-c",raw.path])
            let url = try make("image.img." + ext,encoded)
            let image = try DiskImage(url)
            let output = root.appendingPathComponent("output.img")
            let h = try image.expand(FileHandle(forReadingFrom:url),to:output,limit:data.count) { _ in }
            XCTAssertEqual(try h.readToEnd(),data)
            try h.close()
            XCTAssertThrowsError(try image.expand(FileHandle(forReadingFrom:url),to:output,limit:512) { _ in })
            let bad = try make("broken.img." + ext,encoded.dropLast(6))
            XCTAssertThrowsError(try DiskImage(bad).expand(FileHandle(forReadingFrom:bad),to:output,limit:data.count) { _ in })
        }
    }

    func testPortablePreflight() throws {
        var o = Options()
        o.choose(.portable)
        o.image = try DiskImage(make("win.iso",Data(count:2048)))
        XCTAssertThrowsError(try o.check(8<<30))
        try o.check(64<<30)
        XCTAssertThrowsError(try media(o,size:64<<30,source:root))
        o.scheme = "GPT"
        try o.check(64<<30)
        o.fs = "FAT32"
        XCTAssertThrowsError(try o.check(64<<30))
    }

    func testLivePersistence() throws {
        var o = Options()
        o.choose(.uefi)
        o.image = try DiskImage(make("linux.iso", Data(count: 2048)))
        o.persistence = 1
        _ = try make("live/efi/boot/bootx64.efi",Data([1]))
        _ = try make("live/boot/grub/grub.cfg",Data("linux /live/vmlinuz boot=live quiet ---\n".utf8))
        _ = try make("live/live/vmlinuz",Data([1]))
        let layout = try media(o,size:1536<<20,source:root.appendingPathComponent("live"))
        let ext = try XCTUnwrap(layout.second)
        let superblock = try RawFile(reading: ext.url).read(at: 1024,count: 256)
        XCTAssertEqual(String(decoding:superblock[120..<131],as:UTF8.self),"persistence")
        let mounted = try Attachment(layout.first.url, mount:true)
        defer { withExtendedLifetime(mounted) {} }
        let cfg = try XCTUnwrap(mounted.folder).appendingPathComponent("boot/grub/grub.cfg")
        XCTAssertTrue(try String(contentsOf:cfg,encoding:.utf8).contains("persistence ---"))
    }

    func testPortableSyntheticWIM() throws {
        let tool = try Boot.url("wimlib-imagex").path
        let source = root.appendingPathComponent("iso")
        let hive = try Data(contentsOf:URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("MockHive"))
        for name in ["BCD-Template","SYSTEM"] {
            _ = try make("windows/Windows/System32/config/" + name,hive)
        }
        for path in ["System32/winload.efi","System32/winload.exe","Boot/PCAT/bootmgr","Boot/Fonts/test.ttf"] {
            _ = try make("windows/Windows/" + path,Data("fixture".utf8))
        }
        var pe = [UInt8](repeating:0,count:512)
        pe.put(0x5a4d,at:0,count:2)
        pe.put(128,at:60,count:4)
        pe.put(0x4550,at:128,count:4)
        pe.put(0x8664,at:132,count:2)
        _ = try make("windows/Windows/Boot/EFI/bootmgfw.efi",Data(pe))
        pe[200] = 1
        _ = try make("windows/Windows/Boot/EFI_EX/bootmgfw_EX.efi",Data(pe))
        try FileManager.default.createDirectory(at:source.appendingPathComponent("sources"),withIntermediateDirectories:true)
        let install = source.appendingPathComponent("sources/install.wim")
        try Tool.run(tool, ["capture",root.appendingPathComponent("windows").path,install.path,"Test","--compress=none"])
        try Tool.run(tool, ["info",install.path,"1","--image-property=WINDOWS/ARCH=9"])
        XCTAssertThrowsError(try WindowsToGo(root:source,index:2))
        var o = Options()
        o.image = try DiskImage(install)
        XCTAssertThrowsError(try o.check(32<<30))
        o.choose(.portable)
        o.windows.noExpress = true
        for gpt in [true,false] {
            o.scheme = gpt ? "GPT":"MBR"
            o.windows.bootEx = gpt
            o.windows.offlineDisks = gpt
            let layout = try media(o,size:32<<30,source:gpt ? install : source)
            let system = try XCTUnwrap(layout.second)
            XCTAssertEqual(layout.first.kind,gpt ? 0xef : 0x0c)
            XCTAssertEqual(system.kind,7)
            let volume = try Attachment(layout.first.url,mount:true)
            defer { withExtendedLifetime(volume) {} }
            let boot = try XCTUnwrap(volume.folder)
            let fallback = try Data(contentsOf:boot.appendingPathComponent("EFI/Boot/bootx64.efi"))
            XCTAssertEqual(fallback[200],gpt ? 1:0)
            XCTAssertFalse(FileManager.default.fileExists(atPath:boot.appendingPathComponent("sources/boot.wim").path))
            let head = try RawFile(reading:layout.first.url.deletingLastPathComponent().appendingPathComponent("head")).read(at:0,count:1536)
            for path in gpt ? ["EFI/Microsoft/Boot/BCD"] : ["EFI/Microsoft/Boot/BCD","Boot/BCD"] {
                let bcd = try Data(contentsOf:boot.appendingPathComponent(path))
                XCTAssertEqual(bcd.prefix(4),Data("regf".utf8))
                let loader = path.hasPrefix("EFI") ? "winload.efi" : "winload.exe"
                XCTAssertNotNil(bcd.range(of:try XCTUnwrap(loader.data(using:.utf16LittleEndian))))
                for index in 0...1 {
                    let device = try layout.windowsDevice(index)
                    XCTAssertNotNil(bcd.range(of:Data(device)))
                    if gpt {
                        let pos = 1040 + index*128
                        XCTAssertEqual(device[32..<48],head[pos..<pos+16])
                        XCTAssertEqual(device[56..<72],head[568..<584])
                    } else {
                        XCTAssertEqual(device[52],1)
                        XCTAssertEqual(device.number64(at:32),layout.partitions[index].offset)
                        XCTAssertEqual(device[56..<60],head[440..<444])
                    }
                }
            }
            let snap = root.appendingPathComponent(o.scheme + ".wim").path
            try Tool.run(tool,["capture",system.url.path,snap,"OS","--compress=none"])
            let file = try Tool.run(tool,["extract",snap,"1","/Windows/System32/config/SYSTEM","--to-stdout"])
            XCTAssertNotNil(file.range(of:Data("PortableOperatingSystem".utf8)))
            XCTAssertEqual(file.range(of:Data("SanPolicy".utf8)) != nil,gpt)
            let xml = try Tool.run(tool,["extract",snap,"1","/Windows/Panther/Unattend.xml","--to-stdout"])
            XCTAssertTrue(String(decoding:xml,as:UTF8.self).contains("ProtectYourPC"))
        }

        // Split archives must resolve all resources, including the second part.
        let split = source.appendingPathComponent("sources/install.swm")
        try Tool.run(tool,["split",install.path,split.path,"0.01"])
        XCTAssertTrue(FileManager.default.fileExists(atPath:split.deletingLastPathComponent().appendingPathComponent("install2.swm").path))
        o.image = try DiskImage(split)
        o.scheme = "GPT"
        let swm = try media(o,size:32<<30,source:split)
        XCTAssertEqual(swm.first.kind,0xef)

        // ARM64 builds are UEFI only and use the fallback path for AArch64.
        pe.put(0xaa64,at:132,count:2)
        _ = try make("windows/Windows/Boot/EFI/bootmgfw.efi",Data(pe))
        let esd = root.appendingPathComponent("install.esd")
        try Tool.run(tool,["capture",root.appendingPathComponent("windows").path,esd.path,"Test ARM","--solid"])
        try Tool.run(tool,["info",esd.path,"1","--image-property=WINDOWS/ARCH=12"])
        o.image = try DiskImage(esd)
        let arm = try media(o,size:32<<30,source:esd)
        let mounted = try Attachment(arm.first.url,mount:true)
        defer { withExtendedLifetime(mounted) {} }
        let folder = try XCTUnwrap(mounted.folder)
        XCTAssertEqual(try Data(contentsOf:folder.appendingPathComponent("EFI/Boot/bootaa64.efi")),Data(pe))
        XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("bootmgr").path))
    }

    func testFAT16And4KnStagedLayouts() throws {
        var o = Options()
        o.choose(.format)
        o.fs = "FAT16"
        o.scheme = "MBR"
        XCTAssertThrowsError(try o.check(4 << 30))
        let f16 = try media(o, size: 128 << 20)
        XCTAssertEqual(f16.first.kind, 0x0e)
        _ = try Tool.run("/sbin/fsck_msdos", ["-n", f16.first.url.path])

        // 4096-byte logical sectors (4Kn) for GPT FAT16, ext4, UDF, and ReFS 3.14.
        func stage4K(_ opts: Options, size: Int) throws -> MediaLayout {
            try opts.check(size)
            let scratch = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
            return try BootMedia(settings: opts, temp: scratch, size: size, sector: 4096) { _, _ in }.prepare(from: nil)
        }
        o.scheme = "GPT"
        for fs in ["FAT16", "ext4", "UDF"] {
            o.fs = fs
            let layout = try stage4K(o, size: 128 << 20)
            let disk = try make("4k-\(fs).img", Data())
            let h = try FileHandle(forUpdating: disk)
            try h.truncate(atOffset: UInt64(layout.size))
            try layout.transfer(to: h.fileDescriptor, verify: true) { _, _ in }
            try h.close()
            let file = try RawFile(reading: disk)
            XCTAssertEqual(try file.read(at: 4096, count: 8), Array("EFI PART".utf8))
            XCTAssertEqual(try file.read(at: layout.size - 4096, count: 8), Array("EFI PART".utf8))
            let gptHdr = try file.read(at: 4096, count: 92)
            XCTAssertEqual(gptHdr.number64(at: 40), 6) // firstUsableLBA on 4Kn
            let entry0 = try file.read(at: 8192, count: 128)
            XCTAssertEqual(entry0.number64(at: 32), 256) // 1 MiB / 4096
        }
        o.fs = "ReFS"
        o.refsVersion = "3.4"
        XCTAssertThrowsError(try stage4K(o, size: 2 << 30))
        o.refsVersion = "3.14"
        let refs4k = try stage4K(o, size: 2 << 30)
        let vbr = try RawFile(reading: refs4k.first.url).read(at: 0, count: 512)
        XCTAssertEqual(vbr.number32(at: 32), 4096)
        XCTAssertEqual(try RawFile(reading: refs4k.first.url).read(at: refs4k.first.length - 4096, count: 512), vbr)
    }

    func testExFATNeverFallsThroughToNTFS() throws {
        var o = Options()
        o.choose(.format)
        o.scheme = "MBR"
        o.oldBIOS = true
        o.rufusMBR = true
        o.biosID = 0x82
        o.fs = "ExFAT"
        XCTAssertFalse(o.staged || o.oldBIOS || o.rufusMBR)
        XCTAssertEqual(o.biosID,0x80)
        try o.check(256 << 20)
        for key in [\Options.oldBIOS,\Options.rufusMBR] {
            var invalid = o
            invalid[keyPath:key] = true
            XCTAssertThrowsError(try invalid.check(256 << 20))
            let work = root.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:work,withIntermediateDirectories:false)
            XCTAssertThrowsError(try BootMedia(settings:invalid,temp:work,size:256<<20) { _,_ in }.prepare(from:nil))
        }
    }

    func testNTFSInstallerOn4Kn() throws {
        var o = Options()
        o.choose(.uefi)
        o.fs = "NTFS"
        o.image = try DiskImage(make("test.iso",Data(count:2048)))
        _ = try make("source/efi/boot/bootx64.efi",Data("testEFI".utf8))
        let size = 512 << 20
        try o.check(size)
        let layout = try BootMedia(settings:o,temp:root,size:size,sector:4096) { _,_ in }
            .prepare(from:root.appendingPathComponent("source"))
        let esp = try XCTUnwrap(layout.second)
        XCTAssertEqual(esp.kind,0xef)
        let disk = try make("4kn-installer.img",Data())
        let out = try FileHandle(forUpdating:disk)
        try out.truncate(atOffset:UInt64(size))
        try layout.transfer(to:out.fileDescriptor,verify:true) { _,_ in }
        try out.close()
        let image = try RawFile(reading:disk)
        let entry = try image.read(at:8192+128,count:128)
        XCTAssertEqual(entry.number64(at:32),esp.startLBA)
        XCTAssertEqual(entry.number64(at:40),esp.end / 4096 - 1)
        let fat = try image.read(at:esp.offset,count:512)
        XCTAssertEqual(fat.number16(at:11),4096)
        XCTAssertEqual(fat.number16(at:19),esp.sectors)
        let ntfs = try image.read(at:layout.first.offset,count:512)
        XCTAssertEqual(ntfs.number16(at:11),4096)
        try Tool.run("/sbin/fsck_msdos",["-n",esp.url.path])
    }

    func testOldBIOSAndRufusMBR() throws {
        var o = Options()
        o.choose(.dos)
        o.oldBIOS = true
        o.rufusMBR = true
        o.biosID = 0x81
        let layout = try media(o, size: 128 << 20)
        XCTAssertEqual(layout.second?.kind, 0xea)
        let disk = try make("oldbios.img", Data())
        let h = try FileHandle(forUpdating: disk)
        try h.truncate(atOffset: UInt64(layout.size))
        try layout.transfer(to: h.fileDescriptor, verify: true) { _, _ in }
        try h.close()
        let mbr = try RawFile(reading: disk).read(at: 0, count: 512)
        XCTAssertEqual(Array(mbr[0..<440]), try Boot.data("mbr_rufus.bin"))
        XCTAssertEqual(mbr[446], 0x81)
        XCTAssertEqual(mbr[462 + 4], 0xea)
    }

    func testUEFIDBXAndAuthenticode() throws {
        XCTAssertEqual(try UEFIVerify.parseDBX(Boot.data("dbx_x64.efiauth2")).count, 291)
        XCTAssertEqual(try UEFIVerify.parseDBX(Boot.data("dbx_aarch64.efiauth2")).count, 22)
        XCTAssertEqual(try UEFIVerify.parseDBX(Boot.data("dbx_ia32.efiauth2")).count, 47)
        XCTAssertEqual(try UEFIVerify.parseDBX(Boot.data("dbx_arm.efiauth2")).count, 16)

        // Minimal valid PE32+ x64 image with 1 section.
        var pe = [UInt8](repeating: 0, count: 1024)
        pe[0] = 0x4d; pe[1] = 0x5a
        pe.put(128, at: 60, count: 4)        // e_lfanew = 128
        pe.put(0x4550, at: 128, count: 4)    // PE\0\0
        pe.put(0x8664, at: 132, count: 2)    // AMD64
        pe.put(1, at: 134, count: 2)         // 1 section
        pe.put(240, at: 148, count: 2)       // SizeOfOptionalHeader = 240
        let opt = 152
        pe.put(0x20b, at: opt, count: 2)     // PE32+
        pe.put(512, at: opt + 60, count: 4)  // SizeOfHeaders = 512
        pe.put(16, at: opt + 108, count: 4)  // NumberOfRvaAndSizes = 16
        let sec = opt + 240
        pe.put(512, at: sec + 16, count: 4)  // SizeOfRawData = 512
        pe.put(512, at: sec + 20, count: 4)  // PointerToRawData = 512
        pe.replaceSubrange(512..<1024, with: repeatElement(UInt8(0x90), count: 512))

        let unsigned = try UEFIVerify.authenticodeSHA256(of: pe)
        XCTAssertEqual(unsigned.machine, 0x8664)
        XCTAssertFalse(unsigned.signed)

        // Adding CheckSum + Authenticode certificate table must NOT change Authenticode SHA-256.
        var signedPE = pe + [UInt8](repeating: 0xab, count: 64)
        signedPE.put(0x1234_5678, at: opt + 64, count: 4)   // CheckSum
        signedPE.put(1024, at: opt + 144, count: 4)         // Cert table offset
        signedPE.put(64, at: opt + 148, count: 4)           // Cert table size
        let signed = try UEFIVerify.authenticodeSHA256(of: signedPE)
        XCTAssertTrue(signed.signed)
        XCTAssertEqual(signed.digest, unsigned.digest)

        let isoRoot = root.appendingPathComponent("uefi-iso")
        _ = try make("uefi-iso/EFI/BOOT/BOOTX64.EFI", Data(pe))
        let report = UEFIVerify.inspect(root: isoRoot)
        XCTAssertEqual(report.loaders, ["efi/boot/bootx64.efi"])
        XCTAssertEqual(report.unsigned, ["efi/boot/bootx64.efi"])
        XCTAssertTrue(report.revoked.isEmpty)
        XCTAssertFalse(report.incomplete)
        _ = try make("uefi-iso/EFI/BOOT/BOOTAA64.EFI",Data(count:12))
        XCTAssertTrue(UEFIVerify.inspect(root:isoRoot).incomplete)
    }

    func testSolidESDSplitForFAT32() throws {
        let tool = try Boot.url("wimlib-imagex").path
        var rng = SystemRandomNumberGenerator()
        for name in ["a.bin", "b.bin", "c.bin"] {
            var blob = [UInt8](repeating: 0, count: 900_000)
            for i in stride(from: 0, to: blob.count, by: 8) {
                let v = rng.next()
                for b in 0..<8 where i + b < blob.count { blob[i + b] = UInt8(truncatingIfNeeded: v >> (b * 8)) }
            }
            _ = try make("esd-src/" + name, Data(blob))
        }
        _ = try make("esd-iso/EFI/BOOT/BOOTX64.EFI", Data([1, 2, 3]))
        let esd = root.appendingPathComponent("esd-iso/sources/install.esd")
        try FileManager.default.createDirectory(at: esd.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Tool.run(tool, ["capture", root.appendingPathComponent("esd-src").path, esd.path, "Solid", "--solid"])
        let esdSize = try XCTUnwrap(try esd.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertGreaterThan(esdSize, 2 << 20)

        let work = root.appendingPathComponent("solid-work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let plan = try Installer(root.appendingPathComponent("esd-iso"), limit: 2 << 20, partSize: 1 << 20, solidWork: work)
        XCTAssertTrue(plan.files.contains { $0.path == "sources/install.swm" })
        XCTAssertTrue(plan.files.contains { $0.path == "sources/install2.swm" })
        XCTAssertFalse(plan.files.contains { $0.path.lowercased().hasSuffix(".esd") })
        let out = root.appendingPathComponent("fat-esd")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
        try plan.transfer(out, verify: false) { _ in }
        try plan.transfer(out, verify: true) { _ in }
        let header = try RawFile(reading: out.appendingPathComponent("sources/install.swm")).read(at: 0, count: 8)
        XCTAssertTrue(header[0..<5].elementsEqual("MSWIM".utf8))
    }
}
