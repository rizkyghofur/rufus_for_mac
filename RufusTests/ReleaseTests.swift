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

    func testGitHubReleaseUpdateParsing() throws {
        let dmgSHA = String(repeating: "a", count: 64)
        let zipSHA = String(repeating: "b", count: 64)
        let srcSHA = String(repeating: "c", count: 64)
        let repo = AppUpdate.defaultRepository
        let json = Data("""
        {
          "tag_name": "v1.10",
          "name": "Rufus for Mac 1.10",
          "html_url": "https://github.com/\(repo)/releases/tag/v1.10",
          "draft": false,
          "prerelease": false,
          "body": "## Highlights\\n- Native GitHub OTA\\n- Universal arm64 + x86_64",
          "assets": [
            {"name": "Rufus-1.10-Source.zip", "browser_download_url": "https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10-Source.zip", "digest": "sha256:\(srcSHA)"},
            {"name": "Rufus-1.10.zip", "browser_download_url": "https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.zip", "digest": "sha256:\(zipSHA)"},
            {"name": "Rufus-1.10.dmg", "browser_download_url": "https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.dmg", "digest": "sha256:\(dmgSHA)"}
          ]
        }
        """.utf8)
        let update = try AppUpdate.parseGitHubRelease(json)
        XCTAssertEqual(update.version, "1.10")
        XCTAssertEqual(update.file, "Rufus-1.10.dmg")
        XCTAssertEqual(update.sha256, dmgSHA)
        XCTAssertEqual(update.downloadURL.absoluteString, "https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.dmg")
        XCTAssertEqual(update.releaseURL.absoluteString, "https://github.com/\(repo)/releases/tag/v1.10")
        XCTAssertTrue(update.isNewer(than: "1.5"))
        XCTAssertFalse(update.isNewer(than: "1.10"))
        XCTAssertFalse(update.isNewer(than: "1.11"))
        XCTAssertFalse(update.summary.isEmpty)

        // Falls back to .zip when .dmg is absent, and parses SHA-256 from release body when digest is missing.
        let zipOnly = Data("""
        {
          "tag_name": "v1.6",
          "html_url": "https://github.com/\(repo)/releases/tag/v1.6",
          "draft": false,
          "prerelease": false,
          "body": "Checksums:\\n\(zipSHA)  Rufus-1.6.zip",
          "assets": [
            {"name": "Rufus-1.6-Source.zip", "browser_download_url": "https://github.com/\(repo)/releases/download/v1.6/Rufus-1.6-Source.zip", "digest": "sha256:\(srcSHA)"},
            {"name": "Rufus-1.6.zip", "browser_download_url": "https://github.com/\(repo)/releases/download/v1.6/Rufus-1.6.zip"}
          ]
        }
        """.utf8)
        let fallback = try AppUpdate.parseGitHubRelease(zipOnly)
        XCTAssertEqual(fallback.version, "1.6")
        XCTAssertEqual(fallback.file, "Rufus-1.6.zip")
        XCTAssertEqual(fallback.sha256, zipSHA)

        // Rejects draft, prerelease, missing SHA-256, wrong host, and source-only releases.
        for bad in [
            """
            {"tag_name":"v1.10","html_url":"https://github.com/\(repo)/releases/tag/v1.10","draft":true,"prerelease":false,"assets":[{"name":"Rufus-1.10.dmg","browser_download_url":"https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.dmg","digest":"sha256:\(dmgSHA)"}]}
            """,
            """
            {"tag_name":"v1.10","html_url":"https://github.com/\(repo)/releases/tag/v1.10","draft":false,"prerelease":true,"assets":[{"name":"Rufus-1.10.dmg","browser_download_url":"https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.dmg","digest":"sha256:\(dmgSHA)"}]}
            """,
            """
            {"tag_name":"v1.10","html_url":"https://github.com/\(repo)/releases/tag/v1.10","draft":false,"prerelease":false,"body":"No hashes here","assets":[{"name":"Rufus-1.10.dmg","browser_download_url":"https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.dmg"}]}
            """,
            """
            {"tag_name":"v1.10","html_url":"https://github.com/\(repo)/releases/tag/v1.10","draft":false,"prerelease":false,"assets":[{"name":"Rufus-1.10.dmg","browser_download_url":"https://evil.invalid/Rufus-1.10.dmg","digest":"sha256:\(dmgSHA)"}]}
            """,
            """
            {"tag_name":"v1.10","html_url":"https://github.com/\(repo)/releases/tag/v1.10","draft":false,"prerelease":false,"assets":[{"name":"Rufus-1.10-Source.zip","browser_download_url":"https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10-Source.zip","digest":"sha256:\(srcSHA)"}]}
            """
        ] {
            XCTAssertThrowsError(try AppUpdate.parseGitHubRelease(Data(bad.utf8)), bad)
        }
    }

    func testGitHubOTADownloadAndStageVerification() throws {
        func makeStubApp(bundleID: String, version: String, folder: URL) throws -> URL {
            let app = folder.appendingPathComponent("Rufus.app")
            let macos = app.appendingPathComponent("Contents/MacOS")
            try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
            let plist: [String: Any] = [
                "CFBundleIdentifier": bundleID,
                "CFBundleName": "Rufus",
                "CFBundleExecutable": "Rufus",
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": version,
                "CFBundleVersion": "10"
            ]
            let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try plistData.write(to: app.appendingPathComponent("Contents/Info.plist"))
            let bin = macos.appendingPathComponent("Rufus")
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: bin)
            try Tool.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
            return app
        }

        let validDir = root.appendingPathComponent("valid-src")
        let validApp = try makeStubApp(bundleID: "com.ridadev.rufus", version: "1.10", folder: validDir)
        let zipFile = root.appendingPathComponent("Rufus-1.10.zip")
        try Tool.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", validApp.path, zipFile.path])
        let zipData = try Data(contentsOf: zipFile)
        let zipSHA = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()

        let dmgFile = root.appendingPathComponent("Rufus-1.10.dmg")
        try Tool.run("/usr/bin/hdiutil", ["create", "-volname", "Rufus 1.10", "-srcfolder", validDir.path, "-fs", "HFS+", "-format", "UDZO", "-ov", dmgFile.path])
        let dmgData = try Data(contentsOf: dmgFile)
        let dmgSHA = SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined()

        let repo = AppUpdate.defaultRepository
        let releaseURL = try XCTUnwrap(URL(string: "https://github.com/\(repo)/releases/tag/v1.10"))

        // Allowed redirect github.com -> objects.githubusercontent.com + valid SHA-256 + staging (both .zip and .dmg).
        for (name, payload, sha) in [("Rufus-1.10.zip", zipData, zipSHA), ("Rufus-1.10.dmg", dmgData, dmgSHA)] {
            OTAFixture.payload = payload
            OTAFixture.redirectTo = URL(string: "https://objects.githubusercontent.com/github-production-release-asset/\(name)")
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [OTAFixture.self]
            let update = AppUpdate(
                version: "1.10",
                file: name,
                sha256: sha,
                summary: "Test release",
                downloadURL: try XCTUnwrap(URL(string: "https://github.com/\(repo)/releases/download/v1.10/\(name)")),
                releaseURL: releaseURL
            )
            let work = root.appendingPathComponent("work-" + name)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let downloaded = try AppUpdate.downloadVerified(update, into: work, configuration: config) { _ in }
            let staged = try AppUpdate.stageApp(from: downloaded, expectedVersion: "1.10", workDir: work)
            XCTAssertTrue(FileManager.default.fileExists(atPath: staged.appendingPathComponent("Contents/MacOS/Rufus").path))
        }

        // Untrusted redirect host is rejected.
        OTAFixture.payload = zipData
        OTAFixture.redirectTo = URL(string: "https://evil.invalid/Rufus-1.10.zip")
        let badRedirectConfig = URLSessionConfiguration.ephemeral
        badRedirectConfig.protocolClasses = [OTAFixture.self]
        let badRedirectUpdate = AppUpdate(
            version: "1.10", file: "Rufus-1.10.zip", sha256: zipSHA, summary: "",
            downloadURL: try XCTUnwrap(URL(string: "https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.zip")),
            releaseURL: releaseURL
        )
        let badRedirWork = root.appendingPathComponent("bad-redir")
        try FileManager.default.createDirectory(at: badRedirWork, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AppUpdate.downloadVerified(badRedirectUpdate, into: badRedirWork, configuration: badRedirectConfig) { _ in })

        // SHA-256 mismatch is rejected and leaves no unverified package behind.
        OTAFixture.redirectTo = nil
        let badHashUpdate = AppUpdate(
            version: "1.10", file: "Rufus-1.10.zip", sha256: String(repeating: "0", count: 64), summary: "",
            downloadURL: try XCTUnwrap(URL(string: "https://github.com/\(repo)/releases/download/v1.10/Rufus-1.10.zip")),
            releaseURL: releaseURL
        )
        let badHashWork = root.appendingPathComponent("bad-hash")
        try FileManager.default.createDirectory(at: badHashWork, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AppUpdate.downloadVerified(badHashUpdate, into: badHashWork, configuration: badRedirectConfig) { _ in })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: badHashWork.path), [])

        // Wrong bundle ID or mismatched version in downloaded app is rejected.
        let wrongIDDir = root.appendingPathComponent("wrong-id")
        let wrongIDApp = try makeStubApp(bundleID: "com.evil.fake", version: "1.10", folder: wrongIDDir)
        let wrongIDZip = root.appendingPathComponent("wrong-id.zip")
        try Tool.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", wrongIDApp.path, wrongIDZip.path])
        let wrongWork = root.appendingPathComponent("wrong-work")
        try FileManager.default.createDirectory(at: wrongWork, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AppUpdate.stageApp(from: wrongIDZip, expectedVersion: "1.10", workDir: wrongWork))
        XCTAssertThrowsError(try AppUpdate.stageApp(from: zipFile, expectedVersion: "9.9", workDir: wrongWork))
    }

    func testOTAInPlaceSwapAndReadOnlyCheck() throws {
        XCTAssertFalse(AppUpdate.canReplaceInPlace(URL(fileURLWithPath: "/Volumes/Rufus for Mac 1.5/Rufus.app")))
        XCTAssertFalse(AppUpdate.canReplaceInPlace(URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/123/d/Rufus.app")))
        XCTAssertFalse(AppUpdate.canReplaceInPlace(root.appendingPathComponent("NotAnApp")))

        let apps = root.appendingPathComponent("Applications")
        let oldApp = apps.appendingPathComponent("Rufus.app")
        let newApp = root.appendingPathComponent("staged/Rufus.app")
        try FileManager.default.createDirectory(at: oldApp, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newApp, withIntermediateDirectories: true)
        try Data("1.5".utf8).write(to: oldApp.appendingPathComponent("version.txt"))
        try Data("1.10".utf8).write(to: newApp.appendingPathComponent("version.txt"))

        XCTAssertTrue(AppUpdate.canReplaceInPlace(oldApp))
        try AppUpdate.replaceBundle(stagedApp: newApp, targetApp: oldApp)
        XCTAssertEqual(try String(contentsOf: oldApp.appendingPathComponent("version.txt"), encoding: .utf8), "1.10")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: apps.path), ["Rufus.app"])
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

private final class OTAFixture: URLProtocol {
    static var payload = Data()
    static var redirectTo: URL?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        if let dest = Self.redirectTo, url.host?.lowercased() == "github.com" {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": dest.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: dest), redirectResponse: response)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Length": String(Self.payload.count),
                                                      "Content-Type": "application/octet-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.payload)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
