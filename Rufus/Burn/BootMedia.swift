import Foundation

extension Tool {
    /// Long operations only target scratch images and may safely be stopped.
    static func worker(_ executable: String, _ arguments: [String], _ phase: String,
                       _ report: (String,Double) throws -> Void) throws {
        let process = Process()
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: log) }
        let output = try FileHandle(forWritingTo: log)
        let input = try FileHandle(forReadingFrom: log)
        defer { try? output.close(); try? input.close() }
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        env["WIMLIB_IMAGEX_IGNORE_CASE"] = "1"
        process.environment = env
        try report(phase,0)
        try process.run()
        var last = "", fraction = 0.0
        repeat {
            if let data = try? input.read(upToCount: 65536), !data.isEmpty {
                last = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).last.map(String.init) ?? last
                if let pct = last.split(separator: "%").first?.split(separator: "(").last.flatMap({ Double($0) }) {
                    fraction = min(0.99, max(0, pct / 100))
                }
            }
            do { try report(phase,fraction) }
            catch {
                if process.isRunning { process.terminate() }
                process.waitUntilExit()
                throw error
            }
            if process.isRunning { Thread.sleep(forTimeInterval: 0.15) }
        } while process.isRunning
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let tail = String(decoding: input.readDataToEndOfFile(), as: UTF8.self)
            let detail = String((last + tail).suffix(450))
            throw BurnError(phase + " — " + (detail.isEmpty ? "exit \(process.terminationStatus)" : detail))
        }
        try report(phase,1)
    }
}

struct BootMedia {
    let settings: Options
    let temp: URL
    let size: Int
    let sector: Int
    let report: (String,Double) throws -> Void
    private let fm = FileManager.default

    init(settings: Options, temp: URL, size: Int, sector: Int = 512, report: @escaping (String, Double) throws -> Void) {
        self.settings = settings
        self.temp = temp
        self.size = size
        self.sector = sector
        self.report = report
    }

    func prepare(from root: URL?) throws -> MediaLayout {
        let o = settings
        let m = MediaLayout.mib
        let end = size / m * m - m
        let gpt = o.scheme == "GPT"
        let compat = !gpt && o.oldBIOS
        let bootFlag: UInt8 = !gpt && o.rufusMBR ? o.biosID : 0x80
        let layout: MediaLayout
        try report(tr("Preparing partitions","Menyiapkan partisi"),0)
        switch o.mode {
        case .dos, .msdos, .grub, .syslinux, .syslinux6, .grub4dos:
            layout = try MediaLayout(in: temp, size: size, first: 0x0c, second: compat ? 0xea : nil,
                                     split: compat ? end - m : nil, sector: sector)
            try Boot.formatFAT(layout.first, label: o.label, cluster: o.cluster)
            if let extra = layout.second, extra.kind == 0xea { try extra.put([UInt8](repeating: 0, count: sector), at: 0) }
            if o.mode == .grub4dos {
                try Boot.legacy(layout.first, mode: o.mode)
                let record = try Boot.data("grldr.mbr")
                guard record.count == 8192 else { throw Transfer.mismatch }
                try layout.seal(gpt: false, active: true, boot: Array(record.prefix(440)), extra: Array(record.dropFirst(512)), bootFlag: bootFlag)
            } else if o.mode == .grub {
                try mounted(layout.first) { root in
                    let dest = root.appendingPathComponent("boot/grub")
                    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                    try Tool.run("/usr/bin/ditto", ["-x", "-k", Boot.url("grub-pc.zip").path, dest.path])
                    guard fm.fileExists(atPath: dest.appendingPathComponent("i386-pc/normal.mod").path) else { throw Transfer.mismatch }
                }
                try layout.seal(gpt: false, active: true, boot: Array(Boot.data("boot.img").prefix(440)), extra: Boot.data("core.img"), bootFlag: bootFlag)
            } else {
                let dos = o.mode == .msdos ? try MSDOS.files(o.msdosFile, temp:temp, report:report) : []
                try Boot.legacy(layout.first, mode: o.mode, msdos:dos)
                try layout.seal(gpt: false, active: true, boot: Boot.mbr(rufus: o.rufusMBR), bootFlag: bootFlag)
            }
        case .format:
            let linux = o.fs.hasPrefix("ext")
            let kind: UInt8 = linux ? 0x83 : o.fs == "FAT16" ? 0x0e : o.fs == "FAT32" ? 0x0c : 7
            let secondKind: UInt8? = compat && o.fs != "ReFS" ? 0xea : nil
            let splitAt = o.fs == "ReFS" ? m + (try ReFS.length(size)) : (secondKind != nil ? end - m : nil)
            layout = try MediaLayout(in: temp, size: size, first: kind, second: secondKind, split: splitAt, sector: sector)
            if let extra = layout.second, extra.kind == 0xea { try extra.put([UInt8](repeating: 0, count: sector), at: 0) }
            if linux { try ext(layout.first, fs: o.fs, label: o.label) }
            else if o.fs == "FAT16" { try Boot.formatFAT(layout.first, label: o.label, cluster: o.cluster, bits: 16) }
            else if o.fs == "FAT32" { try Boot.formatFAT(layout.first, label: o.label, cluster: o.cluster, bits: 32) }
            else if o.fs == "UDF" {
                guard Options.revisions.contains(o.udf) else { throw Installer.invalid }
                try Tool.worker("/sbin/newfs_udf", ["-b",String(sector),"-m","blk","-r",o.udf,"-v",o.label,layout.first.url.path],
                                tr("Creating UDF ","Membuat UDF ") + o.udf,report)
                let image = try RawFile(reading: layout.first.url)
                let tag = try image.read(at: 256 * sector, count: 512)
                let nsr = try image.read(at: 32768 + max(2048, sector) + 1, count: 5)
                guard tag.number16(at:0) == 2, tag.number32(at:12) == 256,
                      String(decoding:nsr,as:UTF8.self) == (o.udf.hasPrefix("1.") ? "NSR02" : "NSR03") else { throw Transfer.mismatch }
            }
            else if o.fs == "ReFS" { try ReFS.prepare(layout.first, options:o, report:report) }
            else if o.fs == "NTFS" { try ntfs(layout.first) }
            else { throw Installer.invalid }
            try layout.seal(gpt: gpt, active: !gpt && o.rufusMBR, boot: !gpt && o.rufusMBR ? try Boot.mbr(rufus: true) : [], bootFlag: bootFlag)
        case .portable:
            guard let root else { throw WindowsToGo.unsupported }
            let wtg = try WindowsToGo(root: root, index: o.edition, setup:o.windows, gpt:gpt)
            let split = 513 * m
            guard end - split > wtg.required else { throw Transfer.tooSmall }
            try space(wtg.required + split * 2)
            layout = try MediaLayout(in: temp, size: size, first: gpt ? 0xef : 0x0c, second: 7, split: split, sector: sector)
            guard let system = layout.second else { throw Transfer.mismatch }
            try ntfs(system)
            try Boot.formatFAT(layout.first, label: "WTGBOOT", cluster: 0)
            let bios = wtg.bios
            try layout.seal(gpt:gpt, active:bios, boot:bios ? Boot.mbr(rufus: o.rufusMBR) : [], bootFlag: bootFlag)
            try wtg.deploy(temp:temp,system:system,report:report)
            try mounted(layout.first) { boot in
                try wtg.configureBoot(temp:temp,boot:boot,layout:layout,report:report)
            }
            if bios { try Boot.fatLoader(layout.first, dos:false) }
        case .uefi:
            guard let root else { throw Installer.invalid }
            var plan = try inspect(root, limit: o.fs == "NTFS" ? Int.max : Int(UInt32.max))
            let extra = o.windows.bootEx ? try WindowsBoot.replacements(root:root,files:plan.files,work:temp) : [:]
            try plan.overlay(extra)
            let hasManager = plan.files.contains { $0.path.lowercased() == "bootmgr" }
            if o.fs == "NTFS" {
                let driver = try Boot.data(sector == 4096 ? "uefi-ntfs-4kn.img" : "uefi-ntfs.img")
                guard driver.count >= 512, driver.count.isMultiple(of:m),
                      driver.number16(at:11) == sector, driver.number16(at:19) == driver.count / sector,
                      driver.number16(at:510) == 0xaa55 else { throw Transfer.mismatch }
                layout = try MediaLayout(in: temp, size: size, first: 7, second: 0xef, split: end - driver.count, sector: sector)
                guard plan.size < layout.first.length - max(64 * m, layout.first.length / 40) else { throw Transfer.tooSmall }
                try space(plan.size * 2 + 256 * m)
                try ntfs(layout.first)
                let archive = temp.appendingPathComponent("files.wim")
                let tool = try Boot.url("wimlib-imagex").path
                try Tool.worker(tool, ["capture",root.path,archive.path,"USB","--no-acls","--compress=none"],
                                tr("Reading ISO","Membaca ISO"),report)
                try Tool.worker(tool, ["apply",archive.path,"1",layout.first.url.path],tr("Copying to NTFS","Menyalin ke NTFS"),report)
                for (path,file) in extra {
                    try Tool.run(Boot.url("ntfscp").path,[layout.first.url.path,file.path,"/"+path])
                }
                if let xml = plan.answer {
                    let file = temp.appendingPathComponent("Autounattend.xml")
                    try xml.write(to:file)
                    try Tool.run(Boot.url("ntfscp").path, [layout.first.url.path, file.path, "/Autounattend.xml"])
                }
                if hasManager && !gpt { try Boot.ntfsLoader(layout.first) }
                guard let esp = layout.second else { throw Transfer.mismatch }
                try esp.put(driver, at: 0)
            } else {
                let persistent = o.persistence > 0
                let secondKind: UInt8? = persistent ? 0x83 : (compat ? 0xea : nil)
                let splitAt = persistent ? end - (o.persistence << 30) : (compat ? end - m : nil)
                layout = try MediaLayout(in: temp, size: size, first: 0x0c, second: secondKind, split: splitAt, sector: sector)
                if let extraPart = layout.second, extraPart.kind == 0xea { try extraPart.put([UInt8](repeating: 0, count: sector), at: 0) }
                guard plan.size + plan.files.count * 32768 < layout.first.length - layout.first.length / 40 else { throw Transfer.tooSmall }
                try space(plan.size + 256 * m)
                try Boot.formatFAT(layout.first, label: o.label, cluster: o.cluster)
                try mounted(layout.first) { target in
                    var done = 0
                    try plan.transfer(target, verify: false) { count in
                        done += count
                        try report(tr("Preparing ISO files","Menyiapkan file ISO"),Double(done) / Double(max(1,plan.size)))
                    }
                    if let partition = layout.second, partition.kind == 0x83 { try persistence(target, partition) }
                }
                if hasManager && !gpt { try Boot.fatLoader(layout.first, dos: false) }
            }
            let writeMBR = !gpt && (hasManager || o.rufusMBR)
            try layout.seal(gpt: gpt, active: writeMBR, boot: writeMBR ? Boot.mbr(rufus: o.rufusMBR) : [], bootFlag: bootFlag)
        case .raw: throw Installer.invalid
        }
        for part in layout.partitions { _ = try part.ranges() }
        return layout
    }

    private func space(_ required: Int) throws {
        let free = try temp.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        guard free > required else {
            throw BurnError(tr("Temporary space needed on this Mac","Ruang sementara yang diperlukan di Mac") + " — " + bytes(required))
        }
    }

    private func inspect(_ root: URL, limit: Int) throws -> Installer {
        let phase = tr("Checking source files","Memeriksa file sumber")
        return try Installer(root, limit: limit, allowBIOS: settings.scheme == "MBR" && settings.persistence == 0,
                             windows: settings.windows, solidWork: temp, solidReport: report) { try report(phase,0) }
    }

    private func ntfs(_ part: Region) throws {
        let args = ["-Q","-F","-L",settings.label,"-p",String(part.startLBA),"-H","255","-S","63","-s",String(part.sector),
                    "-c",String(settings.cluster == 0 ? 4096 : settings.cluster),part.url.path]
        try Tool.worker(Boot.url("mkntfs").path, args, tr("Creating NTFS","Membuat NTFS"),report)
        let b = try RawFile(reading: part.url).read(at: 0,count: 512)
        guard b[3..<11].elementsEqual("NTFS    ".utf8), b.number32(at: 28) == part.startLBA,
              b.number64(at: 40) == part.sectors - 1 else { throw Transfer.mismatch }
    }

    private func ext(_ part: Region, fs: String, label: String, seed: URL? = nil) throws {
        let args = ["-F","-t",fs,"-b","4096","-L",label,"-m","0","-E","nodiscard,lazy_itable_init=0,lazy_journal_init=0"]
            + (seed.map { ["-d",$0.path] } ?? []) + [part.url.path]
        try Tool.worker(Boot.url("mke2fs").path, args, tr("Creating ","Membuat ") + fs,report)
        let b = try RawFile(reading: part.url).read(at: 1024,count: 128)
        guard b.number16(at: 56) == 0xef53 else { throw Transfer.mismatch }
    }

    private func mounted(_ part: Region, body: (URL) throws -> Void) throws {
        let args = ["attach","-imagekey","diskimage-class=CRawDiskImage","-nobrowse","-noautoopen","-plist",part.url.path]
        let entities = try Tool.plist(Tool.image,args)["system-entities"] as? [[String:Any]]
        guard let first = entities?.first, let dev = first["dev-entry"] as? String else { throw Transfer.mismatch }
        do {
            guard let path = first["mount-point"] as? String, path.hasPrefix("/Volumes/"),
                  try Tool.info(dev)["VirtualOrPhysical"] as? String == "Virtual" else { throw Transfer.mismatch }
            try body(URL(fileURLWithPath:path))
        } catch {
            _ = try? Tool.run(Tool.image, ["detach",dev])
            throw error
        }
        try Tool.run(Tool.image, ["detach",dev])
    }

    private func persistence(_ root: URL, _ part: Region) throws {
        let ubuntu = fm.fileExists(atPath: root.appendingPathComponent("casper").path)
        let debian = fm.fileExists(atPath: root.appendingPathComponent("live").path)
        let config = root.appendingPathComponent("boot/grub/grub.cfg")
        let error = BurnError(tr("Persistence needs a supported Ubuntu or Debian Live GRUB menu.",
                                 "Persistensi memerlukan menu GRUB Ubuntu atau Debian Live yang didukung."))
        guard ubuntu != debian, let source = try? String(contentsOf: config, encoding: .utf8) else { throw error }
        let flag = ubuntu ? "persistent" : "persistence"
        var changed = 0
        let updated = source.components(separatedBy: "\n").map { line -> String in
            let fields = line.split { $0 == " " || $0 == "\t" }
            guard let first = fields.first, ["linux","linuxefi"].contains(String(first)), fields.count > 1,
                  line.contains(ubuntu ? "/casper/" : "boot=live"), !fields.contains("nopersistent"),
                  !fields.contains("nopersistence") else { return line }
            changed += 1
            if fields.contains(Substring(flag)) { return line }
            if let sep = line.range(of: " ---") { return String(line[..<sep.lowerBound]) + " " + flag + String(line[sep.lowerBound...]) }
            return line + " " + flag
        }.joined(separator: "\n")
        guard changed > 0 else { throw error }
        try updated.write(to: config, atomically: true, encoding: .utf8)
        let seed = temp.appendingPathComponent("seed")
        try fm.createDirectory(at: seed, withIntermediateDirectories: false)
        if debian { try Data("/ union\n".utf8).write(to: seed.appendingPathComponent("persistence.conf")) }
        try ext(part, fs: "ext3", label: ubuntu ? "casper-rw" : "persistence", seed: seed)
    }
}
