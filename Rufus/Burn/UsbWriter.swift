import Foundation

enum Mode {
    case raw, uefi, format, portable, dos, msdos, syslinux, syslinux6, grub, grub4dos
    var legacy: Bool { self == .dos || self == .msdos || self == .grub || self == .syslinux || self == .syslinux6 || self == .grub4dos }
    var needsImage: Bool { !legacy && self != .format }
    var title: String {
        switch self {
        case .raw: return "DD"
        case .uefi: return tr("Standard installation (ISO mode)", "Instalasi standar (mode ISO)")
        case .format: return tr("Non bootable", "Tanpa boot")
        case .portable: return "Windows To Go"
        case .msdos: return "MS-DOS 8.0"
        case .dos: return "FreeDOS 1.4"
        case .grub: return "GRUB 2.14"
        case .grub4dos: return "Grub4DOS 0.4.6a"
        case .syslinux6: return "Syslinux 6.04-pre1"
        case .syslinux: return "Syslinux 4.07"
        }
    }
}

struct Options {
    var mode = Mode.raw
    var image: DiskImage?
    var scheme = "GPT"
    var label = "RUFUS"
    var fs = "FAT32" {
        didSet {
            if fs == "ExFAT" {
                oldBIOS = false
                rufusMBR = false
                biosID = 0x80
            }
        }
    }
    var msdosFile: URL?
    static let revisions = ["1.02","1.50","2.00","2.01","2.50","2.60"]
    var udf = "2.01"
    var refsVersion = "3.4"
    var cluster = 0
    var quick = true
    var verify = true
    var scan = false
    var fakeCheck = false
    var passes = 1
    var eject = true
    var windows = WindowsSetup()
    var edition = 1
    var persistence = 0
    var oldBIOS = false
    var rufusMBR = false
    var biosID: UInt8 = 0x80
    var staged: Bool {
        mode != .raw && (mode.legacy || mode == .portable || fs == "FAT16" || fs == "UDF" || fs == "ReFS" || fs == "NTFS" || fs.hasPrefix("ext") ||
        (scheme == "MBR" && (oldBIOS || rufusMBR)) ||
        (mode == .uefi && (scheme == "MBR" || persistence > 0 || windows.bootEx)))
    }
    var target: String {
        if mode.legacy { return "BIOS (CSM)" }
        if mode == .format { return mode.title }
        if mode == .portable { return scheme == "GPT" ? "UEFI" : "UEFI / BIOS (x86)" }
        return scheme == "MBR" && persistence == 0 ? "UEFI / BIOS (bootmgr)" : "UEFI (non CSM)"
    }
    mutating func choose(_ newMode: Mode) {
        mode = newMode
        msdosFile = nil
        windows = WindowsSetup()
        persistence = 0
        cluster = 0
        edition = 1
        oldBIOS = false
        rufusMBR = false
        biosID = 0x80
        scheme = newMode.legacy || newMode == .portable ? "MBR" : "GPT"
        fs = newMode == .portable ? "NTFS" : "FAT32"
        if newMode.legacy || newMode == .format {
            label = newMode == .dos ? "FREEDOS" : newMode == .msdos ? "MSDOS" : "RUFUS"
        } else if let image {
            label = Self.labelFor(image.url.deletingPathExtension().lastPathComponent)
        }
    }

    static func labelFor(_ name: String) -> String {
        String(name.uppercased().map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "_" }.prefix(11))
    }

    func check(_ size: Int) throws {
        guard (1...4).contains(passes) else { throw Installer.invalid }
        guard !mode.needsImage || image != nil else { throw BurnError(tr("Select an image.", "Pilih image.")) }
        if mode == .raw {
            guard image?.isWindowsArchive != true else { throw WindowsToGo.unsupported }
            if let image, !image.isDMG, !image.compressed, image.diskSize > size { throw Transfer.tooSmall }
            return
        }
        guard !label.isEmpty, label == Self.labelFor(label), label.first != "-" else {
            throw BurnError(tr("Use 1–11 letters, numbers, _ or - for the label. Start with a letter, number or _.",
                               "Pakai 1–11 huruf, angka, _ atau - untuk label. Jangan awali dengan -."))
        }
        if windows.enabled {
            guard (mode == .uefi || mode == .portable), persistence == 0 else {
                throw BurnError(tr("Windows settings require ISO mode or Windows To Go without Linux persistence.",
                                   "Pengaturan Windows memerlukan mode ISO atau Windows To Go tanpa persistensi Linux."))
            }
            try windows.validate(portable:mode == .portable)
        }
        guard (0...1024).contains(persistence), (1...999).contains(edition),
              (0x80...0x83).contains(biosID),
              (!oldBIOS && !rufusMBR) || (scheme == "MBR" && fs != "ExFAT"),
              persistence == 0 || (mode == .uefi && fs == "FAT32"),
              !mode.legacy || (fs == "FAT32" && scheme == "MBR"),
              mode != .portable || (fs == "NTFS" && cluster == 0),
              mode == .format || mode.legacy || image?.isISO == true || (mode == .portable && image?.isWindowsArchive == true),
              ["GPT", "MBR"].contains(scheme), ["NTFS","FAT32"].contains(fs) || (["FAT16","ReFS","UDF","ExFAT","ext2","ext3","ext4"].contains(fs) && mode == .format),
              fs != "FAT16" || size <= 2 << 30,
              fs != "UDF" || (Self.revisions.contains(udf) && cluster == 0 && size < 2 << 40),
              (fs == "ReFS" ? [0,4096,65536] : [0, 4096, 8192, 16384, 32768]).contains(cluster) else { throw Installer.invalid }
        if fs == "ReFS" {
            guard ReFS.versions.contains(refsVersion) else { throw Installer.invalid }
            _ = try ReFS.length(size)
        }
        if mode == .portable && size < 32_000_000_000 {
            throw BurnError(tr("Windows To Go needs a USB drive of at least 32 GB.", "Windows To Go memerlukan USB minimal 32 GB."))
        }
        let available = size - (persistence << 30) - (scheme == "GPT" && !staged ? 220 << 20 : 2 << 20)
        if available < 64 << 20 || (fs == "FAT32" && cluster > 0 && available / cluster < 67000) {
            throw Transfer.tooSmall
        }
        if size >= 2 << 40 && (scheme == "MBR" || fs == "FAT32") {
            throw BurnError(tr("Use GPT and exFAT above 2 TiB.", "Gunakan GPT dan exFAT untuk 2 TiB ke atas."))
        }
    }
}

protocol Target {
    var node: String { get }
    var size: Int { get }
    var sector: Int { get }
    func validate() throws
}
extension Drive: Target {}

struct UsbWriter {
    let drive: Target
    let options: Options
    let report: (String, Double) throws -> Void

    func run() throws -> String {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "USB")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        try options.check(drive.size)
        if options.fs == "ReFS", (drive as? Drive)?.fixed != true { throw ReFS.needsFixed }
        try drive.validate()
        try report(tr("Inspecting source", "Memeriksa sumber"), 0)
        let image = options.mode.needsImage ? options.image : nil
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("rufus-" + UUID().uuidString)
        var layout: MediaLayout?
        let needsScratch = options.staged || options.mode == .uefi || image?.compressed == true || image?.isDynamicVHD == true
        if needsScratch {
            let allows4Kn = options.mode == .format && (options.fs != "ReFS" || options.refsVersion == "3.14")
                || (options.mode == .uefi && options.scheme == "GPT")
            guard !options.staged || drive.sector == 512 || (drive.sector == 4096 && allows4Kn) else {
                throw BurnError(tr("This layout requires 512-byte logical sectors.", "Mode ini memerlukan sektor logis 512 byte."))
            }
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        defer { if needsScratch { try? FileManager.default.removeItem(at: scratch) } }
        try image?.validate()
        let file = try image.map { try FileHandle(forReadingFrom: $0.url) }
        // Hold the source open across a non-forced whole-disk unmount.
        defer { try? file?.close() }
        var attachment: Attachment?
        defer { withExtendedLifetime(attachment) {} }
        var installer: Installer?
        var length = image?.size ?? 0
        var source = file
        if let image {
            if let parent = try Tool.info(image.url.deletingLastPathComponent().resolvingSymlinksInPath()
                .resourceValues(forKeys: [.volumeURLKey]).volume?.path ?? "/")["ParentWholeDisk"] as? String,
               parent == drive.node {
                throw BurnError(tr("Move the image off the target USB.", "Pindahkan image dari USB tujuan."))
            }
            if options.staged && !image.isWindowsArchive {
                attachment = try Attachment(image.url, mount: true)
                guard attachment?.folder != nil else { throw Installer.invalid }
            } else if options.mode == .uefi {
                attachment = try Attachment(image.url, mount: true)
                guard let root = attachment?.folder else { throw Installer.invalid }
                let checking = tr("Inspecting files", "Memeriksa file")
                let plan = try Installer(root, windows: options.windows, solidWork: scratch, solidReport: report) { try report(checking, 0) }
                let required = plan.size + (plan.directories.count + plan.files.count) * max(32768, options.cluster)
                let overhead = drive.size / 40 + (options.scheme == "GPT" ? 220 << 20 : 2 << 20)
                guard required <= drive.size - overhead else { throw Transfer.tooSmall }
                installer = plan
            } else if image.isDynamicVHD {
                let expanded = try VHD.expand(image.url, to: scratch.appendingPathComponent("disk.img"), limit: drive.size) {
                    try report(tr("Expanding VHD image", "Mengekstrak image VHD"), $0)
                }
                length = Int(try expanded.seekToEnd())
                source = expanded
            } else if image.isVHD {
                length = image.diskSize
            } else if image.compressed, let file {
                let expanded = try image.expand(file, to: scratch.appendingPathComponent("disk.img"), limit: drive.size) {
                    try report(tr("Decompressing image","Mengekstrak image"), $0)
                }
                length = Int(try expanded.seekToEnd())
                source = expanded
            } else if image.isDMG {
                let dmg = try Attachment(image.url, mount: false)
                attachment = dmg
                length = Int(DiskByteCount(dmg.device))
                guard length > 0 else { throw Installer.invalid }
                source = try FileHandle(forReadingFrom: URL(fileURLWithPath: dmg.device))
            }
            if options.mode == .raw && length > drive.size { throw Transfer.tooSmall }
        }

        if options.staged {
            layout = try BootMedia(settings: options, temp: scratch, size: drive.size, sector: drive.sector, report: report).prepare(from: image?.isWindowsArchive == true ? image?.url : attachment?.folder)
            try image?.validate()
        }
        try report(tr("Unmounting USB", "Melepas volume USB"), 0)
        try drive.validate()
        try Tool.run(Tool.disk, ["unmountDisk", drive.node])
        try drive.validate()
        if options.scan || options.mode == .raw || !options.quick || layout != nil {
            try raw(source, length: length, layout: layout)
        }
        if options.mode != .raw && layout == nil {
            let partition = try format()
            if let installer {
                try copy(installer, partition, verify: false)
                try drive.validate()
                try Tool.run(Tool.disk, ["unmount", partition])
                if options.verify {
                    try Tool.run(Tool.disk, ["mount", "readOnly", partition])
                    try copy(installer, partition, verify: true)
                } else if !options.eject {
                    try Tool.run(Tool.disk, ["mount", partition])
                }
            }
        }
        try image?.validate()
        if options.eject {
            try report(tr("Ejecting USB", "Mengeluarkan USB"), 1)
            try drive.validate()
            try Tool.run(Tool.disk, ["eject", drive.node])
        }
        return options.verify && (options.mode != .format || layout != nil) ? tr("Done and verified", "Selesai dan terverifikasi") : tr("Done", "Selesai")
    }

    static func save(drive: Target, to destination: URL, report: (String, Double) throws -> Void) throws -> String {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "USB Save")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        try drive.validate()
        let ext = destination.pathExtension.lowercased()
        guard ["img", "vhd"].contains(ext) else {
            throw BurnError(tr("Save USB image as .vhd or .img.", "Simpan image USB sebagai .vhd atau .img."))
        }
        let vhd = ext == "vhd"
        if vhd && drive.size > VHD.maxBytes {
            throw BurnError(tr("Use IMG for drives over 2 TiB.", "Gunakan IMG untuk drive di atas 2 TiB."))
        }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else {
            throw BurnError(tr("Choose a new filename that does not exist yet.", "Pilih nama file baru yang belum ada."))
        }
        let folder = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        if let parent = try Tool.info(folder.resourceValues(forKeys: [.volumeURLKey]).volume?.path ?? "/")["ParentWholeDisk"] as? String,
           parent == drive.node {
            throw BurnError(tr("Save the image outside the selected USB drive.", "Simpan image di luar USB yang dipilih."))
        }
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        let required = drive.size + (vhd ? 512 : 0) + (128 << 20)
        guard free > required else {
            throw BurnError(tr("Not enough space on destination volume", "Ruang disk tujuan tidak cukup") + " — " + bytes(required))
        }
        try report(tr("Unmounting USB", "Melepas volume USB"), 0)
        try drive.validate()
        try Tool.run(Tool.disk, ["unmountDisk", drive.node])
        try drive.validate()
        let disk = DiskOpenRead("/dev/r" + drive.node, tr("Rufus needs permission to read your USB drive.", "Rufus perlu izin untuk membaca USB."))
        guard disk >= 0 else { throw BurnError(tr("USB access denied.", "Akses USB ditolak.")) }
        defer { close(disk) }
        try drive.validate()
        guard DiskDescriptorByteCount(disk) == drive.size else { throw Drive.changed }
        _ = fcntl(disk, F_NOCACHE, 1)
        let temp = folder.appendingPathComponent("." + UUID().uuidString + ".part")
        let out = open(temp.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard out >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        var moved = false
        defer {
            close(out)
            if !moved { try? fm.removeItem(at: temp) }
        }
        let phase = tr("Saving USB image", "Menyimpan image USB")
        let digest = try Transfer.save(disk: disk, to: out, size: drive.size, sector: drive.sector, vhd: vhd) {
            let verify = $0 >= 0.5
            try report(verify ? tr("Verifying backup", "Memverifikasi cadangan") : phase, $0 * 2 - (verify ? 1 : 0))
        }
        try fm.moveItem(at: temp, to: destination)
        moved = true
        return "SHA-256  " + digest
    }

    private func raw(_ source: FileHandle?, length: Int, layout: MediaLayout?) throws {
        let path = "/dev/r" + drive.node
        let disk = DiskOpen(path, tr("Rufus needs permission to write to your USB.", "Rufus perlu izin untuk menulis ke USB."))
        guard disk >= 0 else { throw BurnError(tr("USB access denied.", "Akses USB ditolak.")) }
        defer { close(disk) }
        try drive.validate()
        guard DiskDescriptorByteCount(disk) == drive.size else { throw Drive.changed }
        _ = fcntl(disk, F_NOCACHE, 1)
        if options.scan {
            for pass in 1...options.passes {
                if options.fakeCheck {
                    try Transfer.badBlocks(disk: disk, size: drive.size, sector: drive.sector) { verifying, value in
                        let label = verifying ? tr("Verifying blocks", "Memverifikasi blok") : tr("Writing test blocks", "Menulis blok uji")
                        try report("\(label) \(pass)/\(options.passes)", value)
                    }
                } else {
                    let phase = tr("Reading blocks", "Membaca blok") + " \(pass)/\(options.passes)"
                    try Transfer.run(.scan, disk: disk, size: drive.size, sector: drive.sector) { try report(phase, $0) }
                }
            }
        }
        if options.mode == .raw {
            guard let source else { throw Installer.invalid }
            // Invalidate any previous backup GPT header beyond the image.
            // Never touch the last sector when it belongs to the source.
            if length <= drive.size - drive.sector {
                try report(tr("Preparing disk", "Menyiapkan disk"), 0)
                try Transfer.clearBackupGPT(disk: disk, size: drive.size, sector: drive.sector)
            }
            try Transfer.run(.write, source: source.fileDescriptor, disk: disk, size: length, sector: drive.sector) {
                try report(tr("Writing image", "Menulis image"), $0)
            }
            guard DiskFlush(disk) != 0 else { throw Transfer.mismatch }
            if options.verify {
                try Transfer.run(.verify, source: source.fileDescriptor, disk: disk, size: length, sector: drive.sector) {
                    try report(tr("Verifying", "Memverifikasi"), $0)
                }
            }
        } else if !options.quick {
            try Transfer.run(.zero, disk: disk, size: drive.size, sector: drive.sector) {
                try report(tr("Zeroing USB", "Menulis nol ke USB"), $0)
            }
            guard DiskFlush(disk) != 0 else { throw Transfer.mismatch }
        }
        if let layout {
            try drive.validate()
            try layout.transfer(to: disk, verify: options.verify, report: report)
        }
    }

    private func format() throws -> String {
        try report(tr("Formatting", "Memformat"), 0)
        try drive.validate()
        try Tool.run(Tool.disk, ["eraseDisk", options.fs, options.label, options.scheme, drive.node])
        try drive.validate()
        let data = try Tool.plist(Tool.disk, ["list", "-plist", drive.node])
        let disks = data["AllDisksAndPartitions"] as? [[String: Any]]
        let partitions = disks?.first?["Partitions"] as? [[String: Any]]
        guard let partition = partitions?.first(where: { $0["Content"] as? String != "EFI" })?["DeviceIdentifier"] as? String,
              [drive.node + "s1", drive.node + "s2"].contains(partition) else { throw Drive.changed }
        if options.cluster > 0 {
            try report(tr("Setting cluster size", "Mengatur ukuran klaster"), 0)
            try Tool.run(Tool.disk, ["unmount", partition])
            try drive.validate()
            let fat = options.fs == "FAT32"
            let args = (fat ? ["-F", "32"] : ["-R"]) + ["-b", String(options.cluster), "-v", options.label, "/dev/r" + partition]
            try Tool.run(fat ? "/sbin/newfs_msdos" : "/sbin/newfs_exfat", args)
            try Tool.run(Tool.disk, ["mount", partition])
        }
        _ = try destination(partition)
        try report(tr("Formatted", "Format selesai"), 1)
        return partition
    }

    private func destination(_ partition: String) throws -> URL {
        try drive.validate()
        let info = try Tool.info(partition)
        guard info["ParentWholeDisk"] as? String == drive.node,
              info["FilesystemType"] as? String == (options.fs == "FAT32" ? "msdos" : "exfat"),
              let path = info["MountPoint"] as? String, path.hasPrefix("/Volumes/"),
              path != "/Volumes/", info["VolumeName"] as? String == options.label else { throw Drive.changed }
        return URL(fileURLWithPath: path)
    }

    private func copy(_ plan: Installer, _ partition: String, verify: Bool) throws {
        let target = try destination(partition)
        let total = max(1, plan.size)
        var done = 0
        let phase = verify ? tr("Verifying files", "Memverifikasi file") : tr("Copying ISO files", "Menyalin file ISO")
        try plan.transfer(target, verify: verify) { count in
            done += count
            try report(phase, Double(done) / Double(total))
        }
    }
}
