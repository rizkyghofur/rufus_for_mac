import SwiftUI

struct ContentView: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("language") private var language = AppLanguage.current()
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true
    @State private var advancedDrive = false
    @State private var advancedFormat = false
    @State private var settings = false
    @State private var download = false
    @State private var setup = false
    @State private var targeted = false
    @State private var confirmStop = false
    @State private var updateStatus = ""
    @State private var availableUpdate: AppUpdate?
    @State private var checkingUpdate = false
    @State private var showUpdateSheet = false
    @State private var installingUpdate = false
    @State private var updateProgress = 0.0
    @State private var updatePhase = ""
    @State private var didAutoCheck = false
    private var raw: Bool { model.options.mode == .raw }
    private var format: Bool { model.options.mode == .format }
    private var source: DiskImage? { model.options.image }
    private var selected: Bool { source != nil && model.options.mode.needsImage }
    private var portable: Bool { model.options.mode == .portable }
    private var locked: Bool { model.options.mode.legacy || portable }

    init(model: Model, expandDrive: Bool = false, expandFormat: Bool = false) {
        self.model = model
        _advancedDrive = State(initialValue: expandDrive)
        _advancedFormat = State(initialValue: expandFormat)
    }

    var body: some View {
        VStack(spacing: 0) {
            form
                .disabled(model.busy || model.inspecting || model.checkingDBX)
                .padding(.horizontal, 18)
            footer
        }
        .frame(width: 510)
        .fixedSize(horizontal: false, vertical: true)
        .disclosureGroupStyle(FullRowDisclosureStyle())
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay { if targeted { RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor, lineWidth: 3) } }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, !model.inspecting, !model.checkingDBX, let url = urls.first else { return false }
            model.select(url)
            return true
        } isTargeted: { targeted = $0 }
        .onAppear {
            model.refresh()
            if !didAutoCheck && autoCheckUpdates && Bundle.main.bundleIdentifier == AppUpdate.bundleIdentifier {
                didAutoCheck = true
                checkForUpdates(silent: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppUpdate.checkNotification)) { _ in
            guard !model.busy else { return }
            checkForUpdates(silent: false)
        }
        .onReceive(model.$options.dropFirst()) { _ in
            if !model.busy { model.reset() }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in model.tick() }
        .onReceive(model.$busy) { busy in
            NSApp.windows.first(where: { $0.title.hasPrefix("Rufus") })?.standardWindowButton(.closeButton)?.isEnabled = !busy
        }
        .alert(tr("Rufus could not continue", "Rufus tidak bisa melanjutkan"), isPresented: Binding(
            get: { !model.error.isEmpty }, set: { if !$0 { model.error = "" } })) {
                Button("OK") { model.error = "" }
        } message: { Text(model.error) }
        .alert(tr("Stop this operation?", "Hentikan proses ini?"), isPresented: $confirmStop) {
            Button(tr("Stop", "Hentikan"), role: .destructive) { model.cancel() }
            Button(tr("Continue", "Lanjutkan"), role: .cancel) {}
        } message: { Text(tr("An interrupted write may leave the USB unusable until reformatted.",
                             "Penulisan yang terputus bisa membuat USB perlu diformat ulang.")) }
        .sheet(isPresented: $showUpdateSheet) {
            if let found = availableUpdate {
                updateSheet(found)
            }
        }
        .sheet(isPresented:$download) { DownloadView(start:model.download) }
        .sheet(isPresented: $model.showLog) { report("Log", model.log.isEmpty ? tr("No activity yet.", "Belum ada aktivitas.") : model.log, scrollable: true) }
        .sheet(isPresented: $model.showHash) { report(tr("Image checksums", "Checksum image"), model.result, scrollable: false) }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(tr("Drive Properties", "Properti Drive"))
            field(tr("Device", "Perangkat")) {
                HStack(spacing: 8) {
                    Picker("USB", selection: $model.selected) {
                        Text(model.drives.isEmpty ? tr("No removable USB drive", "Flashdisk belum terhubung") :
                                tr("Select a USB drive", "Pilih flashdisk")).tag(UInt64?.none)
                        ForEach(model.drives) { drive in Text(drive.title).tag(Optional(drive.id)) }
                    }.labelsHidden().wideChoice().accessibilityLabel(tr("Device", "Perangkat"))
                    icon("square.and.arrow.down", tr("Save USB drive to .vhd or .img", "Simpan USB ke file .vhd atau .img")) {
                        model.saveDrive()
                    }.disabled(model.drive == nil || model.busy)
                }
            }
            field(tr("Boot selection", "Pilihan boot")) {
                HStack(spacing: 8) {
                    Picker("Boot", selection: Binding(get: {
                        model.options.mode.needsImage ? Mode.raw : model.options.mode
                    }, set: { mode in
                        if mode == .raw && source?.isWindowsArchive == true { model.changeMode(.portable) }
                        else { model.changeMode(mode == .raw && source?.isISO == true && source?.partitioned == false ? .uefi : mode) }
                    })) {
                        Text(Mode.format.title).tag(Mode.format)
                        Text(source?.url.lastPathComponent ?? tr("Disk, ISO or Windows image", "Image disk, ISO, atau Windows")).tag(Mode.raw)
                        Text(Mode.dos.title).tag(Mode.dos)
                        Text(Mode.msdos.title).tag(Mode.msdos)
                        Text(Mode.syslinux.title).tag(Mode.syslinux)
                        Text(Mode.syslinux6.title).tag(Mode.syslinux6)
                        Text(Mode.grub.title).tag(Mode.grub)
                        Text(Mode.grub4dos.title).tag(Mode.grub4dos)
                    }.labelsHidden().wideChoice().frame(maxWidth: .infinity).help(source?.url.path ?? "")
                    icon("checkmark.circle", tr("Compute image checksums", "Hitung checksum image")) { model.hash() }.disabled(!selected)
                    Menu {
                        Button(tr("Download ISO…","Unduh ISO…")) { download = true }
                        Divider()
                        Text(tr("Official download pages", "Halaman unduhan resmi"))
                        Link("Windows 11 x64", destination: URL(string: "https://www.microsoft.com/software-download/windows11")!)
                        Link("Windows 11 ARM64", destination: URL(string: "https://www.microsoft.com/software-download/windows11arm64")!)
                        Link("Windows 10", destination: URL(string: "https://www.microsoft.com/software-download/windows10ISO")!)
                        Link("Ubuntu Desktop", destination: URL(string: "https://ubuntu.com/download/desktop")!)
                        Link("Debian", destination: URL(string: "https://www.debian.org/distrib/")!)
                        Link("UEFI Shell", destination: URL(string: "https://github.com/pbatard/UEFI-Shell/releases/latest")!)
                    } label: {
                        Text(tr("SELECT", "PILIH")).frame(width: 65)
                    } primaryAction: { model.browse() }
                    .fixedSize()
                    .help(tr("Select an image or download an ISO", "Pilih file atau unduh ISO"))
                }
            }
            if selected {
                if portable {
                    HStack(spacing: 16) {
                        field(tr("Image option", "Opsi image")) { imageOptionPicker }
                        field(tr("Windows edition", "Edisi Windows")) {
                            if model.inspecting { fixed(tr("Reading editions…", "Membaca edisi…")) }
                            else {
                                Picker("Windows", selection: $model.options.edition) {
                                    ForEach(model.editions.keys.sorted(), id: \.self) { index in
                                        Text("\(index) — " + (model.editions[index] ?? "")).tag(index)
                                    }
                                }.labelsHidden().wideChoice()
                            }
                        }
                    }
                    Text(tr("Experimental. macOS builds the boot files locally.", "Eksperimental. Berkas boot dibuat langsung di Mac."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    field(tr("Image option", "Opsi image")) { imageOptionPicker }
                }
            }
            if model.options.mode == .msdos {
                HStack {
                    Text(model.options.msdosFile?.lastPathComponent ?? tr("Downloads diskcopy.dll from Microsoft on Start (1.5 MB).", "Saat mulai, unduh diskcopy.dll dari Microsoft (1,5 MB)."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.options.msdosFile == nil ? tr("Use local file…","File lokal…") : tr("Use download","Unduh")) {
                        if model.options.msdosFile != nil { model.options.msdosFile = nil }
                        else {
                            let panel = NSOpenPanel()
                            panel.message = "diskcopy.dll"
                            if panel.runModal() == .OK { model.options.msdosFile = panel.url }
                        }
                    }.controlSize(.small)
                }
            } else if model.options.mode.legacy && model.options.mode != .dos {
                Text(tr("Bootloader only. Add the kernel and configuration separately.", "Hanya bootloader. Tambahkan kernel dan konfigurasi secara terpisah."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                field(tr("Partition scheme", "Skema partisi")) {
                    if raw { fixed(inherited) }
                    else if model.options.mode.legacy { fixed("MBR") }
                    else {
                        Picker(tr("Partition scheme", "Skema partisi"), selection: Binding(get: { model.options.scheme }, set: { scheme in
                            model.options.scheme = scheme
                            if scheme != "MBR" {
                                model.options.oldBIOS = false
                                model.options.rufusMBR = false
                            }
                        })) {
                            Text("GPT").tag("GPT")
                            Text("MBR").tag("MBR")
                        }.labelsHidden().wideChoice()
                    }
                }
                field(tr("Target system", "Sistem target")) {
                    fixed(raw ? inherited : model.options.target)
                }
            }
            if model.options.mode == .uefi || portable {
                HStack {
                    Button("Windows User Experience…") { setup = true }
                        .sheet(isPresented: $setup) {
                            ExperienceView(model.options.windows,portable:portable) { model.options.windows = $0 }
                        }
                    Spacer()
                    if portable ? model.options.windows.hasOOBE : model.options.windows.enabled {
                        Text(portable ? "Unattend.xml" : "Autounattend.xml")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            DisclosureGroup(tr("Advanced drive properties", "Properti drive lanjutan"), isExpanded: $advancedDrive) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.drive.map { "/dev/\($0.node)  •  \($0.sector) B/sector  •  \(bytes($0.size))" } ??
                         tr("Only writable external USB drives are listed.", "Hanya USB eksternal yang bisa ditulis."))
                        .font(.caption).foregroundStyle(.secondary)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                        GridRow {
                            Toggle(tr("Include fixed USB disks (SSD/HDD)", "Tampilkan disk USB tipe fixed"), isOn: $model.includeFixed)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Toggle(tr("Eject USB when finished", "Keluarkan saat selesai"), isOn: $model.options.eject)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !raw && model.options.scheme == "MBR" && model.options.fs != "ExFAT" {
                            GridRow {
                                Toggle(tr("Add fixes for old BIOSes", "Perbaikan BIOS lama"), isOn: $model.options.oldBIOS)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                HStack(spacing: 8) {
                                    Toggle(tr("Rufus MBR", "Rufus MBR"), isOn: $model.options.rufusMBR)
                                    Picker("BIOS ID", selection: $model.options.biosID) {
                                        Text("0x80").tag(UInt8(0x80))
                                        Text("0x81").tag(UInt8(0x81))
                                        Text("0x82").tag(UInt8(0x82))
                                        Text("0x83").tag(UInt8(0x83))
                                    }.labelsHidden().wideChoice().disabled(!model.options.rufusMBR).frame(width: 72)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }

            heading(tr("Format Options", "Opsi Format")).padding(.top, 2)
            field(tr("Volume label", "Label volume")) {
                if raw { fixed(inherited) }
                else {
                    TextField("RUFUS", text: Binding(get: { model.options.label }, set: {
                        model.options.label = Options.labelFor($0)
                    })).accessibilityLabel(tr("Volume label", "Label volume"))
                }
            }
            HStack(spacing: 16) {
                field(tr("File system", "Sistem file")) {
                    if raw { fixed(inherited) }
                    else {
                        Picker(tr("File system", "Sistem file"), selection: Binding(get: { model.options.fs }, set: { fs in
                            model.options.fs = fs
                            model.options.cluster = 0
                            model.options.persistence = 0
                        })) {
                            Text("FAT32").tag("FAT32")
                            Text("NTFS").tag("NTFS")
                            if format {
                                Text("FAT16").tag("FAT16")
                                Text("exFAT").tag("ExFAT")
                                Text("UDF").tag("UDF")
                                Text("ReFS (Beta)").tag("ReFS")
                                ForEach(["ext2","ext3","ext4"], id: \.self) { Text($0).tag($0) }
                            }
                        }.labelsHidden().wideChoice().disabled(locked)
                    }
                }
                if model.options.fs == "ReFS" {
                    field(tr("ReFS version", "Versi ReFS")) {
                        Picker("ReFS", selection: $model.options.refsVersion) {
                            ForEach(ReFS.versions, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().wideChoice()
                    }
                }
                if model.options.fs == "UDF" {
                    field(tr("UDF revision","Versi UDF")) {
                        Picker("UDF", selection:$model.options.udf) {
                            ForEach(Options.revisions,id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().wideChoice()
                    }
                } else {
                    field(tr("Cluster size", "Ukuran klaster")) {
                        if raw { fixed(inherited) }
                        else {
                            Picker(tr("Cluster size", "Ukuran klaster"), selection: $model.options.cluster) {
                                Text(tr("Default", "Bawaan")).tag(0)
                                ForEach(model.options.fs == "ReFS" ? [4,64] : [4, 8, 16, 32], id: \.self) { Text("\($0) KB").tag($0 * 1024) }
                            }.labelsHidden().wideChoice().disabled(portable || model.options.fs.hasPrefix("ext"))
                        }
                    }
                }
            }
            if model.options.fs == "ReFS" {
                Text(tr("Experimental for fixed USB drives. macOS cannot mount ReFS; test on Windows first.",
                        "Eksperimental untuk SSD/HDD USB fixed. macOS tidak bisa membuka ReFS; uji di Windows dulu."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.options.mode == .uefi && model.options.fs == "FAT32" {
                HStack {
                    Text(tr("Linux persistence", "Persistensi Linux"))
                    Slider(value: Binding(get: { Double(model.options.persistence) },
                                          set: { model.options.persistence = Int($0) }),
                           in: 0...Double(max(1,min(1024,((model.drive?.size ?? 0) >> 30) - 1))), step: 1)
                        .disabled(model.drive == nil).accessibilityLabel("Linux persistence")
                    Text(model.options.persistence == 0 ? tr("Off","Mati") : "\(model.options.persistence) GiB")
                        .frame(minWidth: 52, alignment: .trailing)
                }.help(tr("Ubuntu or Debian Live with a GRUB menu", "Ubuntu atau Debian Live dengan menu GRUB"))
            }
            DisclosureGroup(tr("Advanced format options", "Opsi format lanjutan"), isExpanded: $advancedFormat) {
                VStack(alignment: .leading, spacing: 5) {
                    if !raw || (!format || model.options.staged) {
                        HStack(spacing: 16) {
                            if !raw { Toggle(tr("Quick format", "Format cepat"), isOn: $model.options.quick) }
                            if !format || model.options.staged { Toggle(tr("Verify after writing", "Verifikasi setelah tulis"), isOn: $model.options.verify) }
                            Spacer(minLength: 0)
                        }
                    }
                    HStack(spacing: 10) {
                        Toggle(tr("Check device for bad blocks", "Periksa blok rusak"), isOn: $model.options.scan)
                        if model.options.scan {
                            Toggle(tr("Fake capacity", "Kapasitas palsu"), isOn: $model.options.fakeCheck)
                                .help(tr("Detect fake capacity (write-read test)", "Deteksi kapasitas palsu (uji tulis-baca)"))
                        }
                        Spacer(minLength: 0)
                        Picker("Passes", selection: $model.options.passes) {
                            ForEach(1...4, id: \.self) { i in Text(tr("\(i) pass" + (i > 1 ? "es" : ""), "\(i) kali")).tag(i) }
                        }.labelsHidden().wideChoice().disabled(!model.options.scan).frame(width: 96)
                    }
                }.padding(.top, 4)
            }
        }.padding(.top, 10).padding(.bottom, 6)
    }

    private var imageOptionPicker: some View {
        Picker("Image", selection: Binding(get: { model.options.mode }, set: model.changeMode)) {
            if source?.isISO == true {
                Text(Mode.uefi.title).tag(Mode.uefi)
            }
            if source?.isISO == true || source?.isWindowsArchive == true {
                Text("Windows To Go").tag(Mode.portable)
            }
            if source?.isWindowsArchive != true {
                Text(tr("Write in DD Image mode", "Tulis dalam mode DD")).tag(Mode.raw)
            }
        }.labelsHidden().wideChoice().disabled(source?.isISO != true)
    }

    private var inherited: String { selected ? tr("Defined by image", "Mengikuti image") : "—" }

    private var footer: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                heading("Status")
                ZStack {
                    GeometryReader { geo in
                        Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
                        Color(red: 0.2, green: 0.79, blue: 0.35).frame(width: geo.size.width * min(1,model.fraction))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.45)))
                    Text(status).lineLimit(1).minimumScaleFactor(0.8).font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundColor(model.fraction > 0 ? .black : .primary)
                        .padding(.horizontal, 6)
                        .background(model.busy && model.fraction > 0 && model.fraction < 1 ? Color.white.opacity(0.8) : .clear)
                }.frame(height: 24).accessibilityElement(children: .ignore).accessibilityLabel(status)
                HStack(spacing: 12) {
                    Menu {
                        ForEach(AppLanguage.all, id: \.code) { item in
                            Button(item.title) { language = item.code }
                        }
                    } label: { Image(systemName: "globe").font(.system(size: 16)) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Language / Bahasa").disabled(model.busy)
                    icon("info.circle", tr("About", "Tentang")) { openWindow(id: "about") }
                    icon("slider.horizontal.3", tr("Settings", "Pengaturan")) { settings = true }
                        .overlay(alignment: .topTrailing) {
                            if availableUpdate != nil {
                                Circle().fill(Color.accentColor).frame(width: 7, height: 7).offset(x: 2, y: -1)
                            }
                        }
                        .disabled(model.busy)
                        .popover(isPresented: $settings) {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle(tr("Verify after writing", "Verifikasi setelah penulisan"), isOn: $model.options.verify)
                                Toggle(tr("Eject when finished", "Keluarkan saat selesai"), isOn: $model.options.eject)
                                Button(tr("Refresh devices", "Muat ulang perangkat")) { model.refresh(); settings = false }
                                Divider()
                                Toggle(tr("Check for GitHub updates on launch", "Periksa pembaruan GitHub saat dibuka"), isOn: $autoCheckUpdates)
                                HStack {
                                    Button(checkingUpdate ? tr("Checking…", "Memeriksa…") : tr("Check for updates", "Periksa pembaruan")) {
                                        checkForUpdates(silent: false)
                                    }.disabled(checkingUpdate || installingUpdate)
                                    if let found = availableUpdate {
                                        Button(tr("Update to ", "Perbarui ke ") + found.version) {
                                            settings = false
                                            showUpdateSheet = true
                                        }
                                    }
                                }
                                if !updateStatus.isEmpty {
                                    Text(updateStatus).font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(width: 260, alignment: .leading)
                                }
                            }.padding()
                        }
                    icon("list.bullet.rectangle", "Log") { model.showLog = true }
                    Spacer()
                    Button { model.confirm() } label: { Text(tr("START", "MULAI")).frame(width: 78) }
                        .keyboardShortcut(.defaultAction).disabled(!model.ready)
                    Button {
                        if model.busy { confirmStop = true } else { NSApp.terminate(nil) }
                    } label: { Text(model.busy ? tr("CANCEL", "BATAL") : tr("CLOSE", "TUTUP")).frame(width: 78) }
                        .disabled(model.stopping)
                }
            }.padding(.horizontal, 18).padding(.vertical, 8)
            Divider().padding(.top, 2)
            HStack {
                Text(model.busy ? model.phase : tr(model.drives.count == 1 ? "1 device found" : "\(model.drives.count) devices found", "\(model.drives.count) perangkat ditemukan")).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let source, selected { Text(bytes(source.size)).help(source.url.path) }
                Divider().frame(height: 14)
                Text(model.time).monospacedDigit()
            }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 14).frame(height: 24)
        }
    }

    private var status: String {
        if model.checkingDBX { return tr("Checking Secure Boot DBX…", "Memeriksa Secure Boot DBX…") }
        if model.inspecting { return tr("Reading Windows editions…", "Membaca edisi Windows…") }
        if model.stopping { return tr("Stopping…", "Menghentikan…") }
        if model.phase.isEmpty { return tr("READY", "SIAP") }
        return model.phase + (model.busy ? String(format: "  %.1f%%", model.fraction * 100) : "")
    }

    private func heading(_ name: String) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Rectangle().fill(.primary.opacity(0.22)).frame(height: 1)
        }
    }
    private func field<V: View>(_ name: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.subheadline)
            content().frame(maxWidth: .infinity, minHeight: 22)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func fixed(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
    }
    private func icon(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 16)).frame(width: 22, height: 22) }
            .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
    private func report(_ title: String, _ body: String, scrollable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            if scrollable {
                ScrollView {
                    Text(body).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 260)
            } else {
                Text(body).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(tr("Copy", "Salin")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(body, forType: .string)
                }
                Spacer()
                Button("OK") { model.showLog = false; model.showHash = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 500)
    }

    private var currentVersion: String {
        Bundle.main.bundleIdentifier == AppUpdate.bundleIdentifier
            ? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5")
            : "1.5"
    }

    private func updateSheet(_ update: AppUpdate) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Update Available", "Pembaruan Tersedia")).font(.title3.weight(.semibold))
                    Text("Rufus for Mac \(currentVersion) → \(update.version)")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if !update.summary.isEmpty {
                Text(update.summary)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Link(tr("View release notes on GitHub", "Lihat catatan rilis di GitHub"), destination: update.releaseURL)
                .font(.callout)
            if installingUpdate {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: updateProgress, total: 1)
                    Text(updatePhase).font(.caption).foregroundStyle(.secondary)
                }
            } else if !updateStatus.isEmpty {
                Text(updateStatus).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.busy {
                Text(tr("Wait for the active USB operation to finish before installing.",
                        "Tunggu proses USB selesai sebelum memasang pembaruan."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(tr("Later", "Nanti")) { showUpdateSheet = false }
                    .disabled(installingUpdate)
                Spacer()
                Button(tr("Install & Restart", "Pasang & Mulai Ulang")) {
                    installUpdate(update)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(installingUpdate || model.busy)
            }
        }
        .padding(22)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func checkForUpdates(silent: Bool) {
        let current = currentVersion
        checkingUpdate = true
        if !silent { updateStatus = "" }
        Task {
            do {
                let info = try await AppUpdate.fetchLatest(currentVersion: current)
                await MainActor.run {
                    checkingUpdate = false
                    if info.isNewer(than: current) {
                        availableUpdate = info
                        updateStatus = tr("Update available: ", "Pembaruan tersedia: ") + info.version
                        settings = false
                        showUpdateSheet = true
                    } else {
                        availableUpdate = nil
                        if !silent {
                            updateStatus = tr("Rufus is up to date (", "Rufus sudah versi terbaru (") + current + ")."
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    checkingUpdate = false
                    if !silent { updateStatus = error.localizedDescription }
                }
            }
        }
    }

    private func installUpdate(_ update: AppUpdate) {
        guard !installingUpdate, !model.busy else { return }
        installingUpdate = true
        updateProgress = 0
        updatePhase = tr("Downloading update…", "Mengunduh pembaruan…")
        updateStatus = ""
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let outcome = try AppUpdate.installAndRelaunch(update) { phase, fraction in
                    DispatchQueue.main.async {
                        self.updatePhase = phase
                        self.updateProgress = fraction
                    }
                }
                DispatchQueue.main.async {
                    self.installingUpdate = false
                    switch outcome {
                    case .relaunchScheduled:
                        NSApp.terminate(nil)
                    case .openedInstaller(let url):
                        self.updateStatus = tr("Opened verified installer: ", "Installer terverifikasi dibuka: ") + url.lastPathComponent
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.installingUpdate = false
                    self.updateStatus = error.localizedDescription
                }
            }
        }
    }
}


struct FullRowDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .frame(width: 12, height: 12)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if configuration.isExpanded {
                configuration.content
            }
        }
    }
}

private extension View {
    @ViewBuilder func wideChoice() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { buttonSizing(.flexible) }
        else { self }
        #else
        self
        #endif
    }
}
