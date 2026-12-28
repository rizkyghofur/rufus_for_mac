import XCTest
import CryptoKit

final class ReleaseTests: TempCase {
    func stage(_ options:Options, size:Int = 128<<20) throws -> MediaLayout {
        try options.check(size)
        let folder = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        return try BootMedia(settings:options,temp:folder,size:size,report:{_,_ in}).prepare(from:nil)
    }

    func testUDFRevisions() throws {
        var o = Options()
        o.choose(.format)
        o.fs = "UDF"
        for version in Options.revisions {
            o.udf = version
            let part = try stage(o).first
            let args = ["attach","-nomount","-readonly","-plist","-imagekey","diskimage-class=CRawDiskImage",part.url.path]
            let entries = try Tool.plist(Tool.image,args)["system-entities"] as? [[String:Any]]
            let node = try XCTUnwrap(entries?.first?["dev-entry"] as? String)
            defer { _ = try? Tool.run(Tool.image,["detach",node]) }
            let info = try Tool.info(node)
            XCTAssertEqual(info["VirtualOrPhysical"] as? String,"Virtual")
            try Tool.run("/sbin/fsck_udf",["-n",node])
        }
        o.udf = "9.9"
        XCTAssertThrowsError(try stage(o))
    }

    func testMSDOSRejectsUnknownBinary() throws {
        var o = Options()
        o.choose(.msdos)
        o.msdosFile = try make("invalid.dll", Data(count:0x16ee00))
        XCTAssertThrowsError(try stage(o))
    }

    func testLocalReFS() throws {
        var o = Options()
        o.choose(.format)
        o.fs = "ReFS"
        XCTAssertThrowsError(try o.check(1<<30))
        XCTAssertThrowsError(try o.check(4<<40))
        for version in ReFS.versions {
            o.refsVersion = version
            for cluster in [4096,65536] {
                o.cluster = cluster
                let part = try stage(o,size:2<<30).first
                XCTAssertEqual(part.length,1984<<20)
                let file = try RawFile(reading:part.url)
                let vbr = try file.read(at:0,count:512)
                XCTAssertEqual(vbr[41],UInt8(version.dropFirst(2)))
                XCTAssertEqual(vbr.number32(at:36)*512,cluster)
                XCTAssertEqual(try file.read(at:part.length-512,count:512),vbr)
                XCTAssertThrowsError(try ReFS.prepare(part,options:o,report:{_,_ in}))
            }
        }
        o.refsVersion = "4.0"
        XCTAssertThrowsError(try stage(o,size:2<<30))
    }

    func testReFSPartitionTransfer() throws {
        var o = Options()
        o.choose(.format)
        o.fs = "ReFS"
        let basicData: [UInt8] = [0xa2,0xa0,0xd0,0xeb,0xe5,0xb9,0x33,0x44,0x87,0xc0,0x68,0xb6,0xb7,0x26,0x99,0xc7]
        for (scheme, version, cluster) in [("GPT","3.4",4096), ("MBR","3.14",65536)] {
            o.scheme = scheme
            o.refsVersion = version
            o.cluster = cluster
            let layout = try stage(o,size:2<<30)
            let disk = try make("disk-" + scheme,Data())
            let output = try FileHandle(forUpdating:disk)
            try output.truncate(atOffset:UInt64(layout.size))
            try layout.transfer(to:output.fileDescriptor,verify:true) { _,_ in }
            try output.close()
            let file = try RawFile(reading:disk)
            let head = try file.read(at:0,count:1536)
            XCTAssertEqual(head.number16(at:510),0xaa55)
            let start = scheme == "GPT" ? head.number64(at:1056) : head.number32(at:454)
            let last = scheme == "GPT" ? head.number64(at:1064) : start + head.number32(at:458) - 1
            if scheme == "GPT" {
                XCTAssertEqual(Array(head[512..<520]),Array("EFI PART".utf8))
                XCTAssertEqual(try file.read(at:layout.size-512,count:8),Array("EFI PART".utf8))
                XCTAssertEqual(Array(head[1024..<1040]),basicData)
            } else {
                XCTAssertEqual(head[450],7)
            }
            XCTAssertEqual(start,2048)
            XCTAssertEqual(last+1-start,layout.first.sectors)
            let base = start * 512
            let vbr = try file.read(at:base,count:512)
            XCTAssertTrue(vbr[3..<7].elementsEqual("ReFS".utf8))
            XCTAssertTrue(vbr[16..<20].elementsEqual("FSRS".utf8))
            XCTAssertEqual(vbr.number64(at:24),layout.first.sectors)
            XCTAssertEqual(vbr.number32(at:36)*512,cluster)
            XCTAssertEqual("\(vbr[40]).\(vbr[41])",version)
            XCTAssertEqual(try file.read(at:last*512,count:512),vbr)
            let clusters = layout.first.length / cluster
            let primary = try file.read(at:base + 0x1e * cluster,count:512)
            XCTAssertTrue(primary[0..<4].elementsEqual("SUPB".utf8))
            XCTAssertEqual(primary.number64(at:0x20),0x1e)
            let volsig = primary.number32(at:0x0c)
            let guid = Array(primary[0x50..<0x60])
            let listOff = primary.number32(at:0x70)
            XCTAssertEqual(primary.number32(at:0x74),2)
            let ckpts = [primary.number64(at:listOff), primary.number64(at:listOff + 8)]
            for lcn in [clusters - 2, clusters - 3] {
                let copy = try file.read(at:base + lcn * cluster,count:512)
                XCTAssertTrue(copy[0..<4].elementsEqual("SUPB".utf8))
                XCTAssertEqual(copy.number64(at:0x20),lcn)
                XCTAssertEqual(copy.number32(at:0x0c),volsig)
                XCTAssertEqual(Array(copy[0x50..<0x60]),guid)
                XCTAssertEqual([copy.number64(at:listOff), copy.number64(at:listOff + 8)],ckpts)
            }
            for ckpt in ckpts {
                XCTAssertGreaterThan(ckpt,0x1e)
                XCTAssertLessThan(ckpt,clusters - 3)
                let block = try file.read(at:base + ckpt * cluster,count:512)
                XCTAssertTrue(block[0..<4].elementsEqual("CHKP".utf8))
                XCTAssertEqual(block.number32(at:0x0c),volsig)
                XCTAssertEqual(block.number64(at:0x20),ckpt)
                XCTAssertEqual(block.number16(at:0x54),3)
                XCTAssertEqual(block.number16(at:0x56),Int(version.dropFirst(2)))
                XCTAssertEqual(block.number32(at:0x90),13)
            }
            let entities = try Tool.plist(Tool.image,["attach","-readonly","-nomount","-imagekey","diskimage-class=CRawDiskImage","-plist",disk.path])["system-entities"] as? [[String:Any]]
            let node = try XCTUnwrap(entities?.compactMap { $0["dev-entry"] as? String }.min { $0.count < $1.count })
            defer { _ = try? Tool.run(Tool.image,["detach",node]) }
            XCTAssertEqual(try Tool.info(node)["Content"] as? String,scheme == "GPT" ? "GUID_partition_scheme" : "FDisk_partition_scheme")
            XCTAssertEqual(entities?.count,2)
        }
    }

    func testWindowsExperience() throws {
        var w = WindowsSetup(computer:"DESKTOP", region:"id-ID",zone:"SE Asia Standard Time",noExpress:true)
        w.user = "Alice"
        w.initialPassword = WindowsSetup.password()
        w.offlineAccount = true
        w.cleanup = true
        w.preventEncryption = true
        w.policy = true
        w.relaxRequirements = true
        w.keyboard = "en-US"
        w.automatic = true
        XCTAssertThrowsError(try w.validate())
        w.disk = "2"; w.partition = "4"; w.index = "3"; w.acceptTerms = true
        let xml = try w.xml(cpus:["amd64"],portable:false,language:"en-US")
        let doc = try XMLDocument(data:xml)
        let text = String(decoding:xml,as:UTF8.self)
        XCTAssertEqual(doc.rootElement()?.name,"unattend")
        for fragment in ["<UILanguage>en-US","HideFirstRunExperience","<DiskID>2","<PartitionID>4","/IMAGE/INDEX","ProtectYourPC","BypassTPMCheck",
                         "BypassSecureBootCheck","BypassRAMCheck","<Name>Alice","LocalAccounts","<InputLocale>en-US",
                         "BypassNRO","SkuSiPolicy.p7b","PreventDeviceEncryption","DisableFileSyncNGSC"] {
            XCTAssertTrue(text.contains(fragment),fragment)
        }
        for bad in ["WillWipeDisk","Optional(","#(",w.initialPassword] { XCTAssertFalse(text.contains(bad)) }
        XCTAssertThrowsError(try w.validate(portable:true))
        w.sMode = true
        XCTAssertThrowsError(try w.validate())
        w = WindowsSetup()
        w.sMode = true
        let portable = String(decoding:try w.xml(cpus:["arm64"],portable:true),as:UTF8.self)
        XCTAssertTrue(portable.contains("SkuPolicyRequired"))
        XCTAssertTrue(portable.contains("<SanPolicy>4"))
        w.sMode = false
        w.user = "<bad>"
        XCTAssertThrowsError(try w.validate())
    }

    func testISOTransfer() throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ISOFixture.self]
        let hash = SHA256.hash(data:ISOFixture.data).map { String(format:"%02x",$0) }.joined()
        let base = try XCTUnwrap(URL(string:"https://example.invalid/"))
        let entry = try ISOChoice.catalog("\(hash) *ubuntu-24.04.9-desktop-amd64.iso\n\(hash) *ubuntu-24.04.12-desktop-amd64.iso",base:base,suffix:"-desktop-amd64.iso")
        XCTAssertEqual(entry.url.lastPathComponent,"ubuntu-24.04.12-desktop-amd64.iso")
        XCTAssertThrowsError(try ISOChoice("http://example.invalid/boot.iso"))
        let output = root.appendingPathComponent("test.iso")
        let invalid = try ISOChoice(entry.url.absoluteString,String(repeating:"0",count:64))
        XCTAssertThrowsError(try ISODownload().save(invalid,to:output,configuration:config) { _,_ in })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        XCTAssertEqual(try ISODownload().save(entry,to:output,configuration:config) { _,_ in },hash)
        XCTAssertEqual(try Data(contentsOf:output),ISOFixture.data)
        XCTAssertThrowsError(try ISODownload().save(entry,to:output,configuration:config) { _,_ in })

        let gh = Data("""
        {"assets":[
          {"name":"UEFI-Shell-2.2-26H2-RELEASE.Original.iso","browser_download_url":"https://github.com/pbatard/UEFI-Shell/releases/download/26H2/UEFI-Shell-2.2-26H2-RELEASE.Original.iso","digest":"sha256:\(hash)"},
          {"name":"UEFI-Shell-2.2-26H2-RELEASE.iso","browser_download_url":"https://github.com/pbatard/UEFI-Shell/releases/download/26H2/UEFI-Shell-2.2-26H2-RELEASE.iso","digest":"sha256:\(hash)"}
        ]}
        """.utf8)
        let shell = try ISOChoice.githubRelease(gh, suffix: "-RELEASE.iso")
        XCTAssertEqual(shell.url.lastPathComponent, "UEFI-Shell-2.2-26H2-RELEASE.iso")
        XCTAssertEqual(shell.checksum, hash)
        let badHost = Data("""
        {"assets":[{"name":"UEFI-Shell-2.2-RELEASE.iso","browser_download_url":"https://evil.invalid/UEFI-Shell-2.2-RELEASE.iso"}]}
        """.utf8)
        XCTAssertThrowsError(try ISOChoice.githubRelease(badHost, suffix: "-RELEASE.iso"))
    }

    @MainActor func testDBXBeforeConfirmation() async throws {
        let iso = try make("sample.iso",Data(count:2048))
        for failed in [false,true] {
            let gate = DispatchSemaphore(value:0)
            let model = Model { _ in
                guard gate.wait(timeout:.now()+5) == .success, !failed else { throw Installer.invalid }
                return UEFIVerify.Report(revoked:["efi/boot/bootx64.efi"])
            }
            model.drives = [Drive(name:"Test USB",node:"disk99",id:1,size:8<<30,sector:512)]
            model.selected = 1
            model.select(iso)
            XCTAssertEqual(model.dbx,.checking)
            XCTAssertFalse(model.ready)
            gate.signal()
            for _ in 0..<200 where model.dbx == .checking {
                try await Task.sleep(nanoseconds:10_000_000)
            }
            XCTAssertTrue(model.ready)
            XCTAssertFalse(model.dbxWarning.isEmpty)
            if failed { XCTAssertEqual(model.dbx,.unavailable) }
            else { XCTAssertTrue(model.dbxWarning.contains("bootx64.efi")) }
            model.select(try make("next.img",Data(count:2048)))
            XCTAssertEqual(model.dbx,.idle)
            XCTAssertTrue(model.dbxWarning.isEmpty)
        }
    }

    func testAppUpdateManifest() throws {
        let sha = String(repeating: "a", count: 64)
        let page = Data("""
        <!doctype html><html><head>
        <script type="application/json" id="update">
        {"version":"1.10","file":"Rufus-1.10.zip","sha256":"\(sha)","minimum":"13.0","notes":{"en":["New"],"id":["Baru"]}}
        </script></head></html>
        """.utf8)
        let base = try XCTUnwrap(URL(string: "https://example.invalid/rufus/index.html"))
        let update = try AppUpdate.parse(page, base: base)
        XCTAssertEqual(update.version, "1.10")
        XCTAssertEqual(update.downloadURL.absoluteString, "https://example.invalid/rufus/Rufus-1.10.zip")
        XCTAssertTrue(update.isNewer(than: "1.4"))
        XCTAssertFalse(update.isNewer(than: "1.10"))
        XCTAssertEqual(update.localizedNotes(language: "id"), ["Baru"])

        let badFile = Data("""
        {"version":"1.5","file":"../evil.zip","sha256":"\(sha)","minimum":"13.0"}
        """.utf8)
        XCTAssertThrowsError(try AppUpdate.parse(badFile, base: base))
        XCTAssertThrowsError(try AppUpdate.parse(page, base: try XCTUnwrap(URL(string: "http://example.invalid/"))))
    }

    func testBootExFromWIM() throws {
        let tool = try Boot.url("wimlib-imagex").path
        var data = [UInt8](repeating:0,count:1024)
        data.put(128,at:60,count:4)
        data.put(0x4550,at:128,count:4)
        data.put(0x8664,at:132,count:2)
        let source = root.appendingPathComponent("ISO")
        _ = try make("PE/Windows/Boot/EFI_EX/bootmgfw_EX.efi",Data(data))
        _ = try make("PE/Windows/Boot/Fonts_EX/a_EX.ttf",Data([123]))
        for name in ["efi/boot/bootx64.efi","efi/microsoft/boot/fonts/a.ttf","setup.exe","sources/install.wim"] {
            _ = try make("ISO/"+name,Data([7]))
        }
        let pe = source.appendingPathComponent("sources/boot.wim")
        try Tool.run(tool, ["capture",root.appendingPathComponent("PE").path,pe.path,"PE","--boot","--compress=none"])
        var o = Options()
        o.choose(.uefi)
        o.image = try DiskImage(make("fake.iso",Data(count:2048)))
        o.windows.bootEx = true
        let entries = try Installer(source)
        let original = try Data(contentsOf:pe)
        let bad = root.appendingPathComponent("invalid")
        try FileManager.default.createDirectory(at:bad,withIntermediateDirectories:false)
        let noLoader = entries.files.filter { !$0.path.contains("bootx64") }
        XCTAssertThrowsError(try WindowsBoot.replacements(root:source,files:noLoader,work:bad))
        defer { XCTAssertEqual(try? Data(contentsOf:pe),original) }
        for fs in ["FAT32","NTFS"] {
            o.fs = fs
            try o.check(256<<20)
            let dest = root.appendingPathComponent(fs)
            try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:false)
            let layout = try BootMedia(settings:o,temp:dest,size:256<<20,report:{_,_ in}).prepare(from:source)
            if fs == "FAT32" {
                let mounted = try Attachment(layout.first.url,mount:true)
                defer { withExtendedLifetime(mounted) {} }
                let volume = try XCTUnwrap(mounted.folder)
                XCTAssertEqual(try Data(contentsOf:volume.appendingPathComponent("efi/boot/bootx64.efi")),Data(data))
                XCTAssertEqual(try Data(contentsOf:volume.appendingPathComponent("efi/microsoft/boot/fonts/a.ttf")),Data([123]))
            } else {
                let snap = dest.appendingPathComponent("result.wim")
                try Tool.run(tool,["capture",layout.first.url.path,snap.path,"result","--compress=none"])
                XCTAssertEqual(try Tool.run(tool,["extract",snap.path,"1","/efi/boot/bootx64.efi","--to-stdout"]),Data(data))
            }
        }
    }
}

private final class ISOFixture: URLProtocol {
    static let data:Data = {
        var d = Data(count:64<<10)
        d.replaceSubrange(32769..<32774,with:"CD001".utf8)
        return d
    }()
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Length":String(Self.data.count)])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Self.data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
