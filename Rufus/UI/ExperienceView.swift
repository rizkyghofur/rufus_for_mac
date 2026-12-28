import SwiftUI

struct ExperienceView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var options: WindowsSetup
    @State private var error = ""
    @State private var saved = false
    @State private var advanced = false
    let portable: Bool
    let apply:(WindowsSetup)->Void

    init(_ value:WindowsSetup, portable:Bool, apply:@escaping(WindowsSetup)->Void) {
        _options = State(initialValue:value)
        _advanced = State(initialValue:value.automatic || value.policy || value.sMode)
        self.portable = portable
        self.apply = apply
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:2) {
                Text("Windows User Experience").font(.title2.bold())
                Text(portable ? "Windows To Go" : tr("Customize Windows Setup on this USB","Sesuaikan Windows Setup pada USB ini"))
                    .foregroundStyle(.secondary)
            }
            Divider()
            HStack(alignment:.top,spacing:22) {
                accountAndRegion.frame(maxWidth:.infinity,alignment:.leading)
                Divider()
                privacyAndAdvanced.frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            if !error.isEmpty { Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Button(tr("Reset","Atur ulang")) { options = WindowsSetup(); saved = false; error = "" }
                Spacer()
                Button(tr("Cancel","Batal")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Apply","Terapkan")) {
                    do {
                        try options.validate(portable:portable)
                        apply(options)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(!options.initialPassword.isEmpty && (!saved || options.user.isEmpty))
            }
        }
        .padding(20)
        .frame(width:680)
        .fixedSize(horizontal:false,vertical:true)
        .disclosureGroupStyle(FullRowDisclosureStyle())
    }

    private var accountAndRegion: some View {
        VStack(alignment:.leading,spacing:9) {
            Text(tr("Account & Region","Akun & Wilayah")).font(.headline)
            if portable {
                Toggle(tr("Keep internal drives offline","Jadikan disk internal offline"),isOn:$options.offlineDisks)
                if !options.offlineDisks { note(tr("Portable Windows can access internal disks.", "Windows portabel dapat mengakses disk internal.")) }
            } else {
                Toggle(tr("Skip TPM, Secure Boot & RAM checks","Lewati cek TPM, Secure Boot & RAM"),isOn:$options.relaxRequirements)
                if options.relaxRequirements { note(tr("Windows may be unsupported on this PC.", "PC ini mungkin tidak didukung Windows.")) }
            }
            Toggle(tr("Skip online Microsoft account","Siapkan tanpa akun Microsoft online"),isOn:$options.offlineAccount)
            Toggle(tr("Create local administrator","Buat akun administrator lokal"),isOn:Binding(get:{ !options.initialPassword.isEmpty },set:{ value in
                options.initialPassword = value ? WindowsSetup.password() : ""
                options.user = ""
                saved = false
            }))
            if !options.initialPassword.isEmpty {
                TextField(tr("Local account name","Nama akun lokal"),text:$options.user)
                Text(options.initialPassword).font(.callout.monospaced()).textSelection(.enabled)
                note(tr("Save this temporary password; change it after sign-in.",
                        "Simpan sandi sementara ini; ganti setelah masuk Windows."))
                Toggle(tr("I saved the temporary password","Saya sudah menyimpan sandi sementara"),isOn:$saved)
            }
            Divider().padding(.vertical,2)
            HStack {
                Text(tr("PC name","Nama PC"))
                TextField(tr("Optional", "Opsional"),text:$options.computer)
            }
            HStack(spacing:8) {
                Picker(tr("Region","Wilayah"),selection:$options.region) {
                    Text(tr("Default","Bawaan")).tag("")
                    ForEach(WindowsSetup.regions,id:\.self) { Text($0).tag($0) }
                }
                Picker(tr("Keyboard","Ketik"),selection:$options.keyboard) {
                    Text(tr("Default","Bawaan")).tag("")
                    ForEach(WindowsSetup.regions,id:\.self) { Text($0).tag($0) }
                }
            }
            Picker(tr("Time zone","Zona waktu"),selection:$options.zone) {
                Text(tr("Default","Bawaan")).tag("")
                ForEach(WindowsSetup.zones,id:\.self) { Text($0).tag($0) }
            }
            Button(tr("Copy region & time zone from Mac","Salin wilayah & zona waktu Mac")) { options.copyRegion() }
                .controlSize(.small)
        }
    }

    private var privacyAndAdvanced: some View {
        VStack(alignment:.leading,spacing:9) {
            Text(tr("Privacy, Boot & Advanced","Privasi, Boot & Lanjutan")).font(.headline)
            Toggle(tr("Skip privacy & Express settings","Lewati privasi & pengaturan ekspres"),isOn:$options.noExpress)
            if !portable {
                Toggle(tr("Prevent automatic BitLocker","Cegah enkripsi BitLocker otomatis"),isOn:$options.preventEncryption)
            }
            Toggle(tr("Reduce bundled apps & Fast Startup","Kurangi aplikasi bawaan & Fast Startup"),isOn:$options.cleanup)
            if options.cleanup {
                note(tr("Adjusts OneDrive, Outlook, Teams, Copilot, Start, search and context menu.",
                        "Mengubah OneDrive, Outlook, Teams, Copilot, Start, pencarian dan menu klik kanan."))
            }
            Toggle(tr("Use Windows UEFI CA 2023 boot files","Gunakan file boot UEFI CA 2023"),isOn:$options.bootEx)
            if options.bootEx { note(tr("Requires EFI_EX in the ISO and CA 2023 on the PC.","Perlu EFI_EX di ISO dan CA 2023 di PC.")) }
            Divider().padding(.vertical,2)
            DisclosureGroup(tr("Advanced Windows options","Opsi Windows lanjutan"),isExpanded:$advanced) {
                VStack(alignment:.leading,spacing:8) {
                    Toggle(tr("Require S mode (compatible editions)","Wajibkan mode S (edisi cocok)"),isOn:$options.sMode)
                    if !portable {
                        Toggle(tr("Prompt SkuSiPolicy.p7b at first sign-in","Tawarkan SkuSiPolicy.p7b saat masuk"),isOn:$options.policy)
                        if options.policy {
                            note(tr("UEFI lock may prevent boot. Update Windows & WinRE first.",
                                    "Penguncian UEFI bisa menggagalkan boot. Perbarui Windows & WinRE dulu."))
                            Link("Microsoft KB5042562",destination:URL(string:"https://support.microsoft.com/help/5042562")!)
                                .font(.caption)
                        }
                        Toggle(tr("Automate install to existing partition","Instalasi otomatis ke partisi ada"),isOn:$options.automatic)
                        if options.automatic {
                            note(tr("May overwrite target PC partition without prompt. Requires local account.",
                                    "Partisi tujuan bisa tertimpa tanpa konfirmasi. Perlu akun lokal."))
                            HStack(spacing:6) {
                                TextField(tr("Disk","Disk"),text:target(\.disk))
                                TextField(tr("Part","Partisi"),text:target(\.partition))
                                TextField(tr("Index","Indeks"),text:target(\.index))
                            }
                            Toggle(tr("Accept license & confirm partition","Setujui lisensi & konfirmasi partisi"),isOn:$options.acceptTerms)
                        }
                    }
                }.padding(.top,6)
            }
        }
    }

    private func target(_ key:WritableKeyPath<WindowsSetup,String>) -> Binding<String> {
        Binding(get:{ options[keyPath:key] },set:{ value in
            options[keyPath:key] = value
            options.acceptTerms = false
        })
    }
    private func note(_ text:String)->some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
}
