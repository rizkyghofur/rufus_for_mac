import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class Model: ObservableObject {
    @Published var options = Options()
    @Published var editions: [Int: String] = [:]
    enum DBXState: Equatable {
        case idle, checking, unavailable, checked(UEFIVerify.Report)
    }
    @Published private(set) var dbx: DBXState = .idle
    private let scanISO: (URL) throws -> UEFIVerify.Report

    init(scanISO: @escaping (URL) throws -> UEFIVerify.Report = UEFIVerify.inspectImage) {
        self.scanISO = scanISO
    }

    @Published var inspecting = false
    @Published var includeFixed = false {
        didSet { selected = nil; drives = []; refresh() }
    }
    @Published var drives = [Drive]()
    @Published var selected: UInt64?
    @Published var busy = false
    @Published var stopping = false
    @Published var phase = ""
    @Published var fraction = 0.0
    @Published var elapsed = 0
    @Published var error = ""
    @Published var log = ""
    @Published var result = ""
    @Published var showLog = false
    @Published var showHash = false
    @Published var complete = false
    private var start = Date()
    private var scanning = false
    private var task: Task<Void, Never>?
    var drive: Drive? { drives.first { $0.id == selected } }
    var checkingDBX: Bool { dbx == .checking }
    var ready: Bool {
        drive != nil && (!options.mode.needsImage || options.image != nil) && !busy && !inspecting && !checkingDBX &&
            (options.mode != .portable || editions[options.edition] != nil)
    }

    func changeMode(_ mode: Mode) {
        guard !busy else { return }
        options.choose(mode)
        reset()
        guard mode == .portable, let source = options.image, !inspecting else { return }
        editions = [:]
        inspecting = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> [Int:String] in
                let mounted = source.isWindowsArchive ? nil : try Attachment(source.url, mount: true)
                defer { withExtendedLifetime(mounted) {} }
                guard let root = source.isWindowsArchive ? source.url : mounted?.folder else { throw WindowsToGo.unsupported }
                let file = try WindowsToGo.installURL(root)
                var list: [Int:String] = [:]
                for edition in try WindowsToGo.metadata(file) {
                    if let id = edition.attribute(forName: "INDEX")?.stringValue.flatMap(Int.init),
                       let name = edition.elements(forName: "NAME").first?.stringValue { list[id] = name }
                }
                guard !list.isEmpty else { throw WindowsToGo.unsupported }
                return list
            }
            DispatchQueue.main.async {
                self.inspecting = false
                guard self.options.image == source, self.options.mode == .portable else { return }
                switch result {
                case .success(let list):
                    self.editions = list
                    self.options.edition = list.keys.min() ?? 1
                case .failure(let failure):
                    if source.isWindowsArchive { self.options.image = nil }
                    self.options.choose(source.isWindowsArchive ? .raw : .uefi)
                    self.error = failure.localizedDescription
                }
            }
        }
    }
    var time: String { String(format: "%02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60) }

    func tick() {
        if busy { elapsed = Int(Date().timeIntervalSince(start)) }
        else { refresh() }
    }

    func refresh() {
        guard !scanning, !busy else { return }
        scanning = true
        let fixed = includeFixed
        DispatchQueue.global(qos: .utility).async {
            let found = Drive.list(includeFixed:fixed)
            DispatchQueue.main.async {
                self.scanning = false
                guard !self.busy, fixed == self.includeFixed, self.drives != found else { return }
                self.drives = found
                if self.drive == nil { self.selected = nil }
            }
        }
    }

    func browse() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DiskImage.extensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { select(url) }
    }

    func reset() {
        complete = false
        phase = ""
        fraction = 0
        elapsed = 0
    }

    func select(_ url: URL) {
        guard !busy, !inspecting, dbx != .checking else { return }
        do {
            editions = [:]
            dbx = .idle
            let image = try DiskImage(url)
            options.image = image
            changeMode(image.isWindowsArchive ? .portable : image.isISO && !image.partitioned ? .uefi : .raw)
            if image.isISO { inspectUEFI(image) }
        } catch {
            options.image = nil
            self.error = error.localizedDescription
        }
    }

    var dbxWarning: String {
        guard options.image?.isISO == true, options.mode == .uefi || options.mode == .raw else { return "" }
        var lines = [String]()
        let unavailable = tr("The Secure Boot DBX check could not be completed for this ISO.",
                             "Pemeriksaan Secure Boot DBX untuk ISO ini tidak lengkap.")
        switch dbx {
        case .idle, .checking: break
        case .unavailable: lines.append(unavailable)
        case .checked(let report):
            if !report.revoked.isEmpty {
                lines.append(tr("Revoked EFI bootloader in the source ISO", "Bootloader EFI dicabut pada ISO sumber")
                             + " — " + report.revoked.joined(separator:", "))
            }
            if report.incomplete { lines.append(unavailable) }
        }
        return lines.joined(separator:"\n")
    }

    private func inspectUEFI(_ image: DiskImage) {
        dbx = .checking
        DispatchQueue.global(qos:.userInitiated).async { [scanISO] in
            // Finish detaching the ISO before allowing another mount or a write.
            let result = (try? scanISO(image.url)).map(DBXState.checked) ?? .unavailable
            DispatchQueue.main.async {
                guard self.options.image == image else { self.dbx = .idle; return }
                self.dbx = result
                if !self.dbxWarning.isEmpty { self.log += self.dbxWarning + "\n" }
            }
        }
    }

    func confirm() {
        guard let drive, ready else { return }
        let settings = options
        do {
            try settings.check(drive.size)
            if settings.mode.needsImage { try settings.image?.validate() }
        } catch { self.error = error.localizedDescription; return }
        if settings.fs == "ReFS" && !drive.fixed { error = ReFS.needsFixed.localizedDescription; return }
        let alert = NSAlert()
        let typed = NSTextField(frame:NSRect(x:0,y:0,width:260,height:24))
        if drive.fixed {
            typed.placeholderString = tr("Type ","Ketik ") + drive.node
            alert.accessoryView = typed
        }
        alert.alertStyle = .critical
        alert.messageText = tr("Erase all data on this USB drive?", "Hapus seluruh data di USB ini?")
        let action = settings.mode.title + (settings.mode.needsImage ? " — " + (settings.image?.url.lastPathComponent ?? "") : "")
        let detail = settings.mode == .raw ? "DD" : "\(settings.scheme) / \(settings.fs)" + (settings.fs == "ReFS" ? " " + settings.refsVersion : "")
        var warning = tr("All partitions will be erased. This cannot be undone.",
                         "Semua partisi akan dihapus. Data tidak bisa dikembalikan lewat aplikasi.")
        if settings.mode == .raw && settings.image?.isISO == true && settings.image?.partitioned == false {
            warning += "\n" + tr("This ISO has no partition table. DD may not boot.", "ISO ini tanpa tabel partisi. Hasil DD mungkin tidak bisa boot.")
        }
        if drive.fixed {
            warning += "\n\n" + tr("Fixed USB disk. To erase it, type ", "Disk USB tipe fixed. Untuk menghapusnya, ketik ") + drive.node
        }
        if settings.fs == "ReFS" {
            warning += "\n" + tr("Experimental ReFS. Test on a compatible Windows PC before storing data.",
                                  "ReFS eksperimental. Uji pada Windows yang kompatibel sebelum menyimpan data.")
        }
        if settings.scan && settings.fakeCheck {
            warning += "\n" + tr("Write-read capacity test will overwrite every sector on the USB drive.",
                                 "Uji kapasitas palsu akan menimpa seluruh sektor USB sebelum menulis.")
        }
        if !dbxWarning.isEmpty { warning += "\n\n" + dbxWarning }
        if settings.windows.enabled && settings.mode == .uefi {
            warning += "\n" + tr("Custom Windows Setup settings will be written to Autounattend.xml.",
                                 "Pengaturan Windows Setup akan ditulis ke Autounattend.xml.")
        }
        if settings.windows.preventEncryption {
            warning += "\n" + tr("Automatic Windows device encryption will be disabled.","Enkripsi perangkat otomatis Windows akan dinonaktifkan.")
        }
        if settings.windows.automatic {
            warning += "\n\n" + tr("Automatic installation on the PC can overwrite","Instalasi otomatis di PC bisa menimpa") + " Disk \(settings.windows.disk) / \(settings.windows.partition)."
        }
        if !settings.windows.user.isEmpty {
            warning += "\n" + tr("Local administrator with a temporary password stored on the USB.", "Administrator lokal dengan sandi sementara tersimpan di USB.")
        }
        if settings.mode == .portable {
            if !settings.windows.offlineDisks {
                warning += "\n" + tr("Portable Windows may access internal drives.","Windows portabel dapat mengakses disk internal.")
            }
            warning += "\n" + (editions[settings.edition] ?? "")
            warning += "\n\n" + tr("Experimental. Windows image index ", "Eksperimental. Indeks image Windows ") + String(settings.edition)
            warning += tr(". Boot from USB on a compatible PC to start Windows.", ". Boot dari USB pada PC yang kompatibel untuk menjalankan Windows.")
        }
        alert.informativeText = "\(drive.title)\n\(action) — \(detail)\n\n\(warning)"
        alert.addButton(withTitle: tr("Cancel", "Batal"))
        alert.addButton(withTitle: tr("Erase and start", "Hapus dan mulai")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard !drive.fixed || typed.stringValue == drive.node else { error = tr("Disk name mismatch. Cancelled.","Nama disk tidak cocok. Dibatalkan."); return }
        log += "\(drive.title) — \(action) — \(detail)\n"
        if settings.windows.automatic || !settings.windows.user.isEmpty { options.windows = WindowsSetup() }
        perform(hashing: false) { report in
            try UsbWriter(drive: drive, options: settings, report: report).run()
        }
    }

    func download(_ iso:ISOChoice, to destination:URL) {
        selected = nil
        perform(hashing:false, downloaded:destination) { report in
            let digest = try ISODownload().save(iso,to:destination,report:report)
            return "SHA-256  " + digest
        }
    }

    func hash() {
        guard let image = options.image else { return }
        perform(hashing: true) { report in
            try image.hashes { try report(tr("Computing hashes", "Menghitung checksum"), $0) }
        }
    }

    func saveDrive() {
        guard let drive, !busy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = ["vhd", "img"].compactMap { UTType(filenameExtension: $0) }
        panel.nameFieldStringValue = "\(drive.node).vhd"
        panel.message = tr("Save the entire USB drive to a .vhd or .img file.", "Simpan seluruh isi USB ke file .vhd atau .img.")
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        log += "\(drive.title) → \(destination.lastPathComponent)\n"
        perform(hashing: false) { report in
            let digest = try UsbWriter.save(drive: drive, to: destination, report: report)
            return tr("Saved", "Tersimpan") + " — " + digest
        }
    }

    func cancel() {
        stopping = true
        task?.cancel()
    }

    private func perform(hashing: Bool, downloaded: URL? = nil, operation: @escaping (@escaping (String, Double) throws -> Void) throws -> String) {
        guard !busy else { return }
        reset()
        start = Date()
        busy = true
        phase = tr("Preparing", "Menyiapkan")
        task = Task.detached(priority: .userInitiated) { [self] in
            var last = Date.distantPast
            var previous = ""
            do {
                let output = try operation { [self] title, progress in
                    try Task.checkCancellation()
                    let now = Date()
                    guard title != previous || now.timeIntervalSince(last) > 0.1 || progress == 1 else { return }
                    last = now
                    previous = title
                    DispatchQueue.main.async {
                        if self.phase != title { self.log += "\(self.time)  \(title)\n" }
                        self.phase = title
                        self.fraction = progress
                    }
                }
                DispatchQueue.main.async {
                    if let downloaded {
                        self.busy = false
                        self.select(downloaded)
                        self.log += output + "\n"
                        self.finish(tr("ISO downloaded","ISO diunduh"), success:true)
                        return
                    }
                    self.finish(hashing ? tr("Checksums ready", "Checksum siap") : output, success: true)
                    if hashing {
                        self.result = output
                        self.showHash = true
                    } else { self.selected = nil }
                }
            } catch {
                let cancelled = error is CancellationError
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self.finish(cancelled ? tr("Cancelled", "Dibatalkan") : tr("Failed", "Gagal"), success: false)
                    if !cancelled { self.log += message + "\n"; self.error = message }
                    if !hashing { self.selected = nil }
                }
            }
        }
    }

    private func finish(_ title: String, success: Bool) {
        elapsed = Int(Date().timeIntervalSince(start))
        phase = title
        busy = false
        stopping = false
        complete = success
        fraction = success ? 1 : 0
        log += "\(time)  \(title)\n\n"
        task = nil
        refresh()
    }
}
