import Foundation
import CryptoKit

// See Rufus 4.16 src/dos.c. Parse the authenticated FAT12 data, never load the DLL.
enum MSDOS {
    static let url = "https://msdl.microsoft.com/download/symbols/diskcopy.dll/54505118173000/diskcopy.dll"
    static let digest = "95fc0786f5bc0a6db5c0604b31ac18fbed0502a2c6858e5fb02a647983ae03c7"
    static var invalid: BurnError {
        BurnError(tr("Microsoft diskcopy.dll does not match the supported version. Check the source.",
                     "diskcopy.dll Microsoft tidak cocok dengan versi yang didukung. Periksa sumber file."))
    }

    static func files(_ local: URL?, temp: URL, report: (String,Double) throws -> Void) throws -> [(String,[UInt8])] {
        let file = local ?? temp.appendingPathComponent("diskcopy.dll")
        if local == nil {
            try Tool.worker("/usr/bin/curl", ["-q","-fsSL","--proto","=https","--max-filesize","1502720",
                "--max-time","300","-o",file.path,url], tr("Downloading MS-DOS","Mengunduh MS-DOS"),report)
        }
        guard try file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { throw invalid }
        let reader = try RawFile(reading:file)
        guard reader.length == 0x16ee00 else { throw invalid }
        let dll = try reader.read(at:0,count:reader.length)
        guard SHA256.hash(data:Data(dll)).map({ String(format:"%02x",$0) }).joined() == digest else { throw invalid }
        let disk = Array(dll[0x66d8..<(0x66d8+0x168000)])
        let names = ["IO      SYS","MSDOS   SYS","COMMAND COM","MODE    COM","KEYB    COM","KEYBOARDSYS",
                     "KEYBRD2 SYS","KEYBRD3 SYS","KEYBRD4 SYS","DISPLAY SYS","EGA     CPI","EGA2    CPI","EGA3    CPI"]
        return try names.map { name in
            guard let pos = stride(from:19*512,to:33*512,by:32).first(where: { disk[$0..<$0+11].elementsEqual(name.utf8) })
            else { throw invalid }
            var block = disk.number16(at:pos+26), remaining = disk.number32(at:pos+28)
            var bytes = [UInt8]()
            while remaining > 0 {
                guard (2...2848).contains(block) else { throw invalid }
                let offset = (block+31)*512, count = min(remaining,512)
                bytes += disk[offset..<(offset+count)]
                remaining -= count
                let word = disk.number16(at:512 + block*3/2)
                block = block & 1 == 0 ? word & 0xfff : word >> 4
            }
            // Restore the real-mode startup path on the in-memory Windows ME copies.
            if name == "IO      SYS" {
                guard bytes.count == 116736, bytes[0x3aa] == 0x75 else { throw invalid }
                bytes[0x3aa] = 0xeb
            }
            if name == "COMMAND COM" {
                guard bytes.count == 93040, bytes[0x6510] == 0x75 else { throw invalid }
                bytes[0x6510] = 0xeb
            }
            return (name,bytes)
        }
    }
}
