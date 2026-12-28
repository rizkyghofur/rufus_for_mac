import Foundation

enum ReFS {
    static let versions = ["3.4", "3.7", "3.14"]
    private static let container = 64 * MediaLayout.mib
    static var needsFixed: BurnError {
        BurnError(tr("Select a fixed USB SSD or HDD for ReFS.", "Pilih SSD atau HDD USB tipe fixed untuk ReFS."))
    }

    // mkfs.refs uses whole 64 MiB containers. Keep the backup VBR at the
    // partition boundary and leave unused sectors outside the partition.
    static func length(_ size: Int) throws -> Int {
        let count = (size - 2 * MediaLayout.mib) / container
        guard count >= 18 else { throw Transfer.tooSmall }
        guard count < 61440 else {
            throw BurnError(tr("ReFS supports volumes below 3.75 TiB.", "Volume ReFS harus di bawah 3,75 TiB."))
        }
        return count * container
    }

    static func prepare(_ part: Region, options: Options, report: (String,Double) throws -> Void) throws {
        let version = options.refsVersion
        let cluster = options.cluster == 0 ? 4096 : options.cluster
        guard versions.contains(version), [4096,65536].contains(cluster) else { throw Installer.invalid }
        guard part.sector == 512 || version == "3.14" else {
            throw BurnError(tr("4096-byte logical sectors require ReFS 3.14.", "Sektor logis 4096 byte memerlukan ReFS 3.14."))
        }
        var args = ["-V",version,"-c",String(cluster),"-L",options.label]
        if part.sector != 512 { args += ["--sector-size", String(part.sector)] }
        args.append(part.url.path)
        // The formatter re-opens the completed filesystem for its strict check.
        try Tool.worker(Boot.url("mkfs.refs").path,args,
                        tr("Formatting and checking ReFS ", "Memformat dan memeriksa ReFS ") + version,report)
        let file = try RawFile(reading:part.url)
        let header = try file.read(at:0,count:512)
        guard file.length == part.length, header == (try file.read(at:part.length-part.sector,count:512)),
              header[3..<7].elementsEqual("ReFS".utf8), header[16..<20].elementsEqual("FSRS".utf8),
              header.number64(at:24) == part.sectors, header.number32(at:32) == part.sector,
              header.number32(at:36) == cluster/part.sector, "\(header[40]).\(header[41])" == version
        else { throw Transfer.mismatch }
    }
}
