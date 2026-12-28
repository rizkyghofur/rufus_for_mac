import Foundation

/// Inspect the entire source before requesting write access. A split WIM is
/// streamed a second time during verification, with no multi-GB scratch file.
struct Installer {
    struct Item {
        let path: String
        let size: Int
        let stream: (([UInt8]) throws -> Void) throws -> Void
    }

    private(set) var answer: Data?
    private(set) var uefiReport = UEFIVerify.Report()
    var directories: [String] = []
    var files: [Item] = []
    var size: Int { files.reduce(0) { $0 + $1.size } }

    init(_ root: URL, limit: Int = Int(UInt32.max), partSize: Int = 3800 << 20, allowBIOS: Bool = false,
         windows: WindowsSetup = WindowsSetup(), solidWork: URL? = nil,
         solidReport: ((String, Double) throws -> Void)? = nil, check: () throws -> Void = {}) throws {
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        var failure: Error?
        guard let list = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
            errorHandler: { _, error in failure = error; return false }) else { throw Self.invalid }
        var paths = Set<String>()
        func reserve(_ path: String) throws {
            guard paths.insert(path.lowercased()).inserted else { throw Self.invalid }
        }
        for case let url as URL in list {
            try check()
            let components = url.standardizedFileURL.pathComponents
            guard components.starts(with: root.pathComponents) else { throw Self.invalid }
            let names = components.dropFirst(root.pathComponents.count)
            let path = names.joined(separator: "/")
            let bad = CharacterSet(charactersIn: "\\:*?\"<>|").union(.controlCharacters)
            guard !names.isEmpty, names.allSatisfy({ !$0.isEmpty && $0.utf16.count <= 255 &&
                !$0.hasSuffix(".") && !$0.hasSuffix(" ") && $0.rangeOfCharacter(from: bad) == nil })
            else { throw Self.invalid }
            let v = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .isDirectoryKey])
            guard v.isSymbolicLink != true else { throw Self.invalid }
            try reserve(path)
            if v.isDirectory == true {
                directories.append(path)
                continue
            }
            guard v.isRegularFile == true, let size = v.fileSize else { throw Self.invalid }
            if size > limit {
                let lower = path.lowercased()
                guard lower == "sources/install.wim" || lower == "sources/install.esd" else {
                    throw BurnError(tr("File too large for FAT32", "File terlalu besar untuk FAT32") + " — " + path)
                }
                let dirPrefix = names.dropLast().joined(separator: "/")
                if lower == "sources/install.wim", let parts = try? WimSplitter(url, limit: partSize) {
                    for i in 0..<parts.count {
                        let part = dirPrefix + "/" + WimSplitter.partName(i)
                        try reserve(part)
                        files.append(Item(path: part, size: parts.size(of: i)) { try parts.write(part: i, to: $0) })
                    }
                } else if let solidWork {
                    let mb = max(1, partSize >> 20)
                    let swms = try WimSplitter.splitSolid(url, into: solidWork, partMB: mb) { phase, p in
                        try solidReport?(phase, p)
                    }
                    for swm in swms {
                        let part = dirPrefix + "/" + swm.lastPathComponent
                        let partLen = try swm.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard partLen > 0, partLen <= limit else { throw Self.invalid }
                        try reserve(part)
                        files.append(Item(path: part, size: partLen) { send in
                            let input = try RawFile(reading: swm)
                            for start in stride(from: 0, to: partLen, by: 1 << 20) {
                                try send(input.read(at: start, count: min(partLen - start, 1 << 20)))
                            }
                        })
                    }
                } else {
                    throw BurnError(tr("Cannot split this WIM/ESD for FAT32.", "WIM/ESD ini tidak bisa dipecah untuk FAT32."))
                }
            } else {
                files.append(Item(path: path, size: size) { send in
                    let input = try RawFile(reading: url)
                    for start in stride(from: 0, to: size, by: 1 << 20) {
                        try send(input.read(at: start, count: min(size - start, 1 << 20)))
                    }
                })
            }
        }
        if let failure { throw failure }
        if windows.enabled {
            var language: String?
            if windows.automatic {
                let install = try WindowsToGo.installURL(root)
                guard try WindowsToGo.metadata(install).contains(where: { $0.attribute(forName:"INDEX")?.stringValue == windows.index }) else {
                    throw WindowsToGo.unsupported
                }
                let pe = try WindowsToGo.find("sources/boot.wim",in:root)
                let index = try RawFile(reading:pe).read(at:0,count:128).number32(at:0x78)
                let image = try WindowsToGo.metadata(pe).first { $0.attribute(forName:"INDEX")?.stringValue == String(index) }
                language = image?.elements(forName:"WINDOWS").first?.elements(forName:"LANGUAGES").first?.elements(forName:"DEFAULT").first?.stringValue
            }
            let xml = try windows.answer(paths:paths,language:language)
            answer = xml
            files.append(Item(path: "Autounattend.xml", size: xml.count) { try $0(Array(xml)) })
        }
        let loaders = ["bootx64", "bootaa64", "bootia32", "bootarm", "bootriscv64"].map { "efi/boot/\($0).efi" }
        let bios = allowBIOS && ["bootmgr","boot/bcd"].allSatisfy { item in
            files.contains { $0.size > 0 && $0.path.lowercased() == item }
        }
        guard bios || files.contains(where: { $0.size > 0 && loaders.contains($0.path.lowercased()) }) else {
            throw BurnError(tr("No UEFI boot file. Use DD only for a disk image.",
                               "File boot UEFI tidak ditemukan. Gunakan DD hanya untuk image disk."))
        }
        uefiReport = UEFIVerify.inspect(root: root)
    }

    static var invalid: BurnError {
        BurnError(tr("Unsupported or duplicate FAT32 file name or link.", "Nama file FAT32 tidak valid, duplikat, atau berupa tautan."))
    }

    func transfer(_ root: URL, verify: Bool, progress: (Int) throws -> Void) throws {
        if !verify {
            for path in directories {
                try progress(0)
                try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: false)
            }
        }
        for item in files {
            try progress(0)
            let url = root.appendingPathComponent(item.path)
            if verify {
                let input = try RawFile(reading: url)
                guard input.length == item.size else { throw Transfer.mismatch }
                var offset = 0
                try item.stream {
                    guard try input.read(at: offset, count: $0.count) == $0 else { throw Transfer.mismatch }
                    offset += $0.count
                    try progress($0.count)
                }
            } else {
                let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
                guard fd >= 0 else { throw BurnError("\(item.path) — \(String(cString: strerror(errno)))") }
                let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try item.stream {
                    try out.write(contentsOf: $0)
                    try progress($0.count)
                }
                try out.close()
            }
        }
    }
}
