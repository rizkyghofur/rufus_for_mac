import Foundation

/// Replace only boot files already present in the ISO. Use the matching
/// EFI_EX and Fonts_EX from its own boot image. No external drivers.
struct WindowsBoot {
    static func replacements(root:URL, files:[Installer.Item], work:URL) throws -> [String:URL] {
        let failure = BurnError(tr("This ISO does not provide matching Windows UEFI CA 2023 boot files.",
                                   "ISO ini tidak memuat file boot Windows UEFI CA 2023 yang sesuai."))
        let pe = try WindowsToGo.find("sources/boot.wim",in:root)
        let index = try RawFile(reading:pe).read(at:0,count:128).number32(at:0x78)
        guard index > 0, index <= 64 else { throw failure }
        let directory = work.appendingPathComponent("bootex")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false)
        let tool = try Boot.url("wimlib-imagex").path
        try Tool.run(tool,["extract",pe.path,String(index),"/Windows/Boot/EFI_EX","/Windows/Boot/Fonts_EX",
                           "--no-globs","--no-acls","--dest-dir=" + directory.path])
        let firmware = try WindowsToGo.find("EFI_EX/bootmgfw_EX.efi",in:directory)
        let header = try RawFile(reading:firmware)
        let offset = try header.read(at:0,count:64).number32(at:60)
        let peHeader = try header.read(at:offset,count:6)
        guard peHeader.number32(at:0) == 0x4550,
              let arch = [0x8664:"x64",0xaa64:"aa64",0x14c:"ia32"][peHeader.number16(at:4)] else { throw failure }
        let lookup = Dictionary(uniqueKeysWithValues:files.map { ($0.path.lowercased(),$0.path) })
        guard let loader = lookup["efi/boot/boot\(arch).efi"] else { throw failure }
        var result = [loader:firmware]
        if let dest = lookup["bootmgr.efi"], let file = try? WindowsToGo.find("EFI_EX/bootmgr_EX.efi",in:directory) {
            result[dest] = file
        }
        let fonts = try WindowsToGo.find("Fonts_EX",in:directory)
        for file in try FileManager.default.contentsOfDirectory(at:fonts,includingPropertiesForKeys:nil) {
            let key = file.lastPathComponent.lowercased().replacingOccurrences(of:"_ex",with:"")
            if let dest = lookup["efi/microsoft/boot/fonts/" + key] { result[dest] = file }
        }
        for file in result.values {
            let attrs = try file.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
            guard attrs.isSymbolicLink != true, attrs.isRegularFile == true, let size = attrs.fileSize,
                  (1...(64<<20)).contains(size) else { throw failure }
        }
        return result
    }
}

extension Installer {
    mutating func overlay(_ overrides:[String:URL]) throws {
        for i in files.indices {
            let path = files[i].path
            guard let file = overrides[path] else { continue }
            let length = try RawFile(reading:file).length
            files[i] = Item(path:path,size:length) { send in
                let raw = try RawFile(reading:file)
                for start in stride(from:0,to:length,by:1<<20) {
                    try send(raw.read(at:start,count:min(length-start,1<<20)))
                }
            }
        }
    }
}
