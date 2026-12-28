import Foundation

/// Build a portable system and its boot stores from one Windows edition.
struct WindowsToGo {
    let install: URL
    let index: Int
    let architecture: String
    let name: String
    let required: Int
    let setup: WindowsSetup
    let gpt: Bool
    var bios: Bool { !gpt && architecture != "arm64" }
    static var unsupported: BurnError {
        BurnError(tr("Select a Windows edition with boot files and registry hives in an ISO, WIM, ESD or SWM.",
                     "Pilih edisi Windows dengan berkas boot dan registry dalam ISO, WIM, ESD, atau SWM."))
    }

    static func metadata(_ url: URL) throws -> [XMLElement] {
        let data = try Tool.run(Boot.url("wimlib-imagex").path, ["info",url.path,"--xml"])
        guard data.count <= 16 << 20 else { throw unsupported }
        let doc = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        return doc.rootElement()?.elements(forName: "IMAGE") ?? []
    }

    static func find(_ relative: String, in root: URL) throws -> URL {
        var dir = root
        for part in relative.split(separator: "/") {
            guard let found = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .first(where: { $0.lastPathComponent.lowercased() == part.lowercased() }),
                  try found.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw unsupported }
            dir = found
        }
        return dir
    }

    static func installURL(_ root:URL) throws -> URL {
        if DiskImage.archives.contains(root.pathExtension.lowercased()),
           try root.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true { return root }
        for ext in DiskImage.archives {
            if let file = try? find("sources/install." + ext,in:root) { return file }
        }
        throw unsupported
    }

    init(root: URL, index: Int, setup:WindowsSetup = WindowsSetup(), gpt:Bool = false) throws {
        self.setup = setup
        self.gpt = gpt
        try setup.validate(portable:true)
        let wim = try Self.installURL(root)
        install = wim
        let images = try Self.metadata(wim)
        guard let edition = images.first(where: { $0.attribute(forName: "INDEX")?.stringValue == String(index) }),
              let bytes = edition.elements(forName: "TOTALBYTES").first?.stringValue.flatMap(Int.init),
              bytes > 0, bytes < 1 << 50,
              let arch = edition.elements(forName: "WINDOWS").first?.elements(forName: "ARCH").first?.stringValue,
              let cpu = ["9":"amd64","12":"arm64","0":"x86"][arch] else { throw Self.unsupported }
        self.index = index
        required = bytes + (2 << 30)
        name = edition.elements(forName: "NAME").first?.stringValue ?? "Windows"
        architecture = cpu
        let tool = try Boot.url("wimlib-imagex").path
        var paths = ["System32/config/SYSTEM","System32/config/BCD-Template","System32/winload.efi",
                     "Boot/EFI/bootmgfw.efi"]
        if bios { paths += ["System32/winload.exe","Boot/PCAT/bootmgr"] }
        if setup.bootEx { paths.append("Boot/EFI_EX/bootmgfw_EX.efi") }
        for path in paths {
            try Tool.run(tool,["dir",install.path,String(index),"--path=/Windows/" + path])
        }
    }

    func deploy(temp:URL, system:Region, report:(String,Double) throws -> Void) throws {
        let fm = FileManager.default
        let tool = try Boot.url("wimlib-imagex").path
        let hive = try Boot.url("wtg-hive").path
        let copy = try Boot.url("ntfscp").path
        var refs = [String]()
        if install.pathExtension.lowercased() == "swm" {
            let folder = install.deletingLastPathComponent()
            let base = NSRegularExpression.escapedPattern(for:install.deletingPathExtension().lastPathComponent.lowercased())
            for part in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
                guard part.lastPathComponent.lowercased().range(of:"^" + base + "[0-9]+[.]swm$",options:.regularExpression) != nil else { continue }
                let info = try part.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      part.path.rangeOfCharacter(from:CharacterSet(charactersIn:"*?[\\")) == nil else { throw Self.unsupported }
                refs.append("--ref=" + part.path)
            }
        }
        let files = temp.appendingPathComponent("assets")
        try fm.createDirectory(at:files,withIntermediateDirectories:false)
        let extract = ["extract",install.path,String(index),"/Windows/Boot","/Windows/System32/config/BCD-Template",
                       "/Windows/System32/config/SYSTEM","--no-acls","--no-attributes","--no-globs","--dest-dir=" + files.path]
        try Tool.worker(tool,extract + refs,tr("Reading Windows boot files","Membaca berkas boot Windows"),report)
        let original = try Self.find("SYSTEM",in:files)
        let updated = temp.appendingPathComponent("SYSTEM")
        try Tool.run(hive,["system",original.path,updated.path,setup.offlineDisks ? "1":"0",setup.sMode ? "1":"0"])
        let phase = tr("Applying Windows","Menerapkan Windows") + " — " + name
        try Tool.worker(tool,["apply",install.path,String(index),system.url.path,"--check"] + refs,phase,report)
        try Tool.run(copy,[system.url.path,updated.path,"/Windows/System32/config/SYSTEM"])
        if setup.hasOOBE {
            let answer = temp.appendingPathComponent("Unattend.xml")
            try setup.xml(cpus:[architecture],portable:true).write(to:answer)
            try Tool.run(hive,["panther",system.url.path])
            try Tool.run(copy,[system.url.path,answer.path,"/Windows/Panther/Unattend.xml"])
        }
    }

    func configureBoot(temp:URL, boot:URL, layout:MediaLayout, report:(String,Double) throws -> Void) throws {
        let fm = FileManager.default
        let assets = temp.appendingPathComponent("assets")
        let source = try Self.find("Boot",in:assets)
        let template = try Self.find("BCD-Template",in:assets)
        let hive = try Boot.url("wtg-hive").path
        let phase = tr("Building Windows boot configuration","Membuat konfigurasi boot Windows")
        try report(phase,0)
        let devices = try [0,1].map { index in
            try layout.windowsDevice(index).map { String(format:"%02x",$0) }.joined()
        }
        func copyTree(_ from:URL, _ to:URL, overlay:Bool = false) throws {
            let attr = try from.resourceValues(forKeys:[.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey])
            guard attr.isSymbolicLink != true else { throw Self.unsupported }
            if attr.isDirectory == true {
                try fm.createDirectory(at:to,withIntermediateDirectories:true)
                for file in try fm.contentsOfDirectory(at:from,includingPropertiesForKeys:nil) {
                    let name = file.lastPathComponent
                    guard !name.contains("\\"), !name.contains(":"), name.lowercased() != "bcd" else { throw Self.unsupported }
                    let target = overlay ? name.replacingOccurrences(of:"_EX",with:"",options:.caseInsensitive) : name
                    guard !["",".",".."].contains(target) else { throw Self.unsupported }
                    try copyTree(file,to.appendingPathComponent(target),overlay:overlay)
                }
            } else {
                guard attr.isRegularFile == true else { throw Self.unsupported }
                if overlay && fm.fileExists(atPath:to.path) { try fm.removeItem(at:to) }
                try fm.copyItem(at:from,to:to)
            }
        }
        func store(_ folder:URL, _ kind:String) throws {
            for name in ["Fonts","Resources"] {
                if let dir = try? Self.find(name,in:source) {
                    try copyTree(dir,folder.appendingPathComponent(name))
                }
            }
            if setup.bootEx && kind == "uefi" {
                try copyTree(Self.find("EFI_EX",in:source),folder,overlay:true)
                if let fonts = try? Self.find("Fonts_EX",in:source) {
                    try copyTree(fonts,folder.appendingPathComponent("Fonts"),overlay:true)
                }
            }
            let output = temp.appendingPathComponent(kind + ".bcd")
            try Tool.run(hive,["bcd",template.path,output.path,kind] + devices)
            try fm.copyItem(at:output,to:folder.appendingPathComponent("BCD"))
        }
        let efi = boot.appendingPathComponent("EFI/Microsoft/Boot")
        try copyTree(Self.find("EFI",in:source),efi)
        try store(efi,"uefi")
        let manager = try Self.find("bootmgfw.efi",in:efi)
        let raw = try RawFile(reading:manager)
        let header = try raw.read(at:0,count:64)
        let pe = try raw.read(at:header.number32(at:60),count:6)
        guard header.starts(with:[77,90]), pe.number32(at:0) == 0x4550,
              pe.number16(at:4) == ["amd64":0x8664,"arm64":0xaa64,"x86":0x14c][architecture],
              let arch = ["amd64":"x64","arm64":"aa64","x86":"ia32"][architecture] else { throw Self.unsupported }
        let fallback = boot.appendingPathComponent("EFI/Boot")
        try fm.createDirectory(at:fallback,withIntermediateDirectories:true)
        try fm.copyItem(at:manager,to:fallback.appendingPathComponent("boot\(arch).efi"))
        if bios {
            let legacy = boot.appendingPathComponent("Boot")
            try copyTree(Self.find("PCAT",in:source),legacy)
            try store(legacy,"bios")
            try fm.moveItem(at:Self.find("bootmgr",in:legacy),to:boot.appendingPathComponent("bootmgr"))
        }
        try report(phase,1)
    }
}
