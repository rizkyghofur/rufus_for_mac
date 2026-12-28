import Foundation

/// Independent answer-file generator for Setup and portable deployments.
/// The supported option groups follow Rufus 4.16 src/wue.c.
struct WindowsSetup: Equatable {
    var computer = ""
    var region = ""
    var zone = ""
    var noExpress = false
    var keyboard = ""
    var relaxRequirements = false
    var offlineAccount = false
    var user = ""
    var initialPassword = ""
    var preventEncryption = false
    var cleanup = false
    var sMode = false
    var bootEx = false
    var policy = false
    var offlineDisks = true
    var automatic = false
    var disk = ""
    var partition = ""
    var index = ""
    var acceptTerms = false
    var hasOOBE: Bool {
        !computer.isEmpty || !region.isEmpty || !zone.isEmpty || !keyboard.isEmpty || noExpress || offlineAccount || !user.isEmpty || cleanup
    }
    var enabled: Bool { self != WindowsSetup() }
    static let regions = ["id-ID","en-US","en-GB","de-DE","fr-FR","es-ES","pt-BR","ja-JP","ko-KR","zh-CN","zh-TW","it-IT","nl-NL","ms-MY","th-TH","vi-VN","en-AU","en-IN","en-CA","ru-RU","ar-SA","tr-TR"]
    static let zones = ["SE Asia Standard Time","Singapore Standard Time","Tokyo Standard Time","UTC","GMT Standard Time","W. Europe Standard Time","Eastern Standard Time","Central Standard Time","Mountain Standard Time","Pacific Standard Time","India Standard Time","China Standard Time","AUS Eastern Standard Time"]
    static func password() -> String {
        let pool = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789")
        return "Ro7!" + String((0..<18).map { _ in pool.randomElement()! })
    }
    mutating func copyRegion() {
        let locale = Locale.current
        if let language = locale.language.languageCode?.identifier, let territory = locale.region?.identifier {
            let tag = language + "-" + territory
            if Self.regions.contains(tag) { region = tag }
        }
        let mapping = ["Asia/Jakarta":0,"Asia/Pontianak":0,"Asia/Bangkok":0,"Asia/Makassar":1,"Asia/Singapore":1,"Asia/Kuala_Lumpur":1,"Asia/Jayapura":2,"Asia/Tokyo":2,"GMT":3,"UTC":3,"Europe/London":4,"Europe/Amsterdam":5,"Europe/Berlin":5,"America/New_York":6,"America/Chicago":7,"America/Denver":8,"America/Los_Angeles":9,"Asia/Kolkata":10,"Asia/Shanghai":11,"Australia/Sydney":12]
        if let i = mapping[TimeZone.current.identifier] { zone = Self.zones[i] }
    }

    func validate(portable: Bool = false) throws {
        guard (region.isEmpty || Self.regions.contains(region)), (keyboard.isEmpty || Self.regions.contains(keyboard)),
              (zone.isEmpty || Self.zones.contains(zone)),
              computer.isEmpty || (computer.utf8.count <= 15 && computer.contains(where: \.isLetter)
              && computer.first != "-" && computer.last != "-" &&
              computer.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })) else {
            throw BurnError(tr("Check the PC name (1–15 letters, digits or internal hyphens) and regional settings.",
                               "Periksa nama PC (1–15 huruf, angka atau tanda hubung di tengah) dan pengaturan wilayah."))
        }
        if !user.isEmpty {
            guard user.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
                  user.range(of:"^[a-zA-Z][a-zA-Z0-9_-]{0,19}$",options:.regularExpression) != nil,
                  !["administrator","guest","defaultaccount","default","public","system","wdagutilityaccount",computer.lowercased()].contains(user.lowercased()),
                  initialPassword.count >= 16 else {
                throw BurnError(tr("Choose a non-reserved local name of up to 20 letters, digits, _ or - starting with a letter.",
                                   "Pilih nama akun lokal maksimal 20 huruf, angka, _ atau - diawali huruf. Hindari nama sistem."))
            }
        }
        guard !portable || !(relaxRequirements || automatic || policy || preventEncryption),
              !sMode || !(offlineAccount || cleanup || policy || relaxRequirements || !user.isEmpty || automatic) else {
            throw BurnError(tr("These Windows options cannot be combined. Review S mode and Windows To Go.",
                               "Opsi Windows ini tidak bisa digabungkan. Periksa mode S dan Windows To Go."))
        }
        if automatic {
            guard acceptTerms, !user.isEmpty, (0...255).contains(Int(disk) ?? -1),
                  (1...128).contains(Int(partition) ?? 0), (1...999).contains(Int(index) ?? 0) else {
                throw BurnError(tr("Specify a local user, image index, disk and existing partition. Confirm the Windows license and installation target.",
                                   "Isi pengguna lokal, indeks image, disk dan partisi yang sudah ada. Konfirmasi lisensi Windows dan tujuan instalasi."))
            }
        }
    }

    func answer(paths:Set<String>, language:String? = nil) throws -> Data {
        guard paths.contains("sources/boot.wim"), paths.contains("setup.exe"),
              paths.contains("sources/install.wim") || paths.contains("sources/install.esd") || paths.contains("sources/install.swm"),
              !paths.contains("autounattend.xml") else {
            throw BurnError(tr("Use a standard Windows ISO with no existing Autounattend.xml.",
                               "Pilih ISO Windows standar yang belum memuat Autounattend.xml."))
        }
        let cpus: [String] = [("bootx64", "amd64"), ("bootaa64", "arm64"), ("bootia32", "x86")].compactMap { (loader,cpu) -> String? in
            paths.contains("efi/boot/" + loader + ".efi") ? cpu : nil
        }
        guard !cpus.isEmpty else { throw BurnError(tr("Cannot detect Windows architecture.", "Arsitektur Windows tidak terdeteksi.")) }
        return try xml(cpus:cpus,portable:false,language:language)
    }

    func xml(cpus:[String],portable:Bool,language:String? = nil) throws -> Data {
        try validate(portable:portable)
        func component(_ type:String,_ content:String) -> String {
            guard !content.isEmpty else { return "" }
            return cpus.map { cpu in
                #"<component name="Microsoft-Windows-\#(type)" processorArchitecture="\#(cpu)" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">\#(content)</component>"#
            }.joined()
        }
        func commands(_ list:[String], logon:Bool = false) -> String {
            guard !list.isEmpty else { return "" }
            let group = logon ? "FirstLogonCommands" : "RunSynchronous"
            let command = logon ? "SynchronousCommand" : "RunSynchronousCommand"
            let path = logon ? "CommandLine" : "Path"
            let body = list.enumerated().map { i, text in
                let safe = text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
                return "<\(command) wcm:action=\"add\"><Order>\(i+1)</Order><\(path)>\(safe)</\(path)></\(command)>"
            }.joined()
            return "<\(group)>\(body)</\(group)>"
        }
        var xml = #"<?xml version="1.0" encoding="utf-8"?><unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">"#
        func pass(_ name:String,_ content:String) {
            if !content.isEmpty { xml += "<settings pass=\"\(name)\">\(content)</settings>" }
        }
        var pe = ""
        if relaxRequirements {
            pe += commands(["TPM","SecureBoot","RAM"].map {
                #"reg.exe add HKLM\SYSTEM\Setup\LabConfig /v Bypass\#($0)Check /t REG_DWORD /d 1 /f"#
            })
        }
        if automatic, let d = Int(disk), let p = Int(partition), let i = Int(index) {
            pe += """
            <UserData><AcceptEula>true</AcceptEula><ProductKey><Key/><WillShowUI>OnError</WillShowUI></ProductKey></UserData>
            <ImageInstall><OSImage><InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>\(i)</Value></MetaData></InstallFrom>
            <InstallTo><DiskID>\(d)</DiskID><PartitionID>\(p)</PartitionID></InstallTo><WillShowUI>OnError</WillShowUI></OSImage></ImageInstall>
            """
        }
        var setupPass = component("Setup",pe)
        if automatic, let language, language.range(of:"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8}){1,2}$",options:.regularExpression) != nil {
            setupPass += component("International-Core-WinPE","<SetupUILanguage><UILanguage>\(language)</UILanguage></SetupUILanguage><UILanguage>\(language)</UILanguage>")
        }
        pass("windowsPE",setupPass)
        var offline = ""
        if portable && offlineDisks { offline += component("PartitionManager","<SanPolicy>4</SanPolicy>") }
        if sMode { offline += component("CodeIntegrity","<SkuPolicyRequired>1</SkuPolicyRequired>") }
        pass("offlineServicing",offline)

        var shell = "", international = ""
        if !computer.isEmpty { shell += "<ComputerName>\(computer)</ComputerName>" }
        if !zone.isEmpty { shell += "<TimeZone>\(zone)</TimeZone>" }
        if !region.isEmpty { international += "<UserLocale>\(region)</UserLocale><SystemLocale>\(region)</SystemLocale>" }
        if !keyboard.isEmpty { international += "<InputLocale>\(keyboard)</InputLocale>" }
        var setup = [String]()
        if offlineAccount {
            setup.append(#"reg.exe add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f"#)
        }
        if cleanup {
            setup += [
                #"reg.exe add HKLM\SOFTWARE\Policies\Microsoft\Windows\OneDrive /v DisableFileSyncNGSC /t REG_DWORD /d 1 /f"#,
                #"reg.exe add HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent /v DisableWindowsConsumerFeatures /t REG_DWORD /d 1 /f"#,
                #"reg.exe add HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent /v DisableCloudOptimizedContent /t REG_DWORD /d 1 /f"#,
                #"reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Device Metadata" /v PreventDeviceMetadataFromNetwork /t REG_DWORD /d 1 /f"#,
                #"reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds" /v EnableFeeds /t REG_DWORD /d 0 /f"#,
                #"reg.exe add HKLM\SOFTWARE\Policies\Microsoft\Dsh /v AllowNewsAndInterests /t REG_DWORD /d 0 /f"#,
                #"reg.exe add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Communications /v ConfigureChatAutoInstall /t REG_DWORD /d 0 /f"#,
                #"reg.exe add HKLM\SOFTWARE\Policies\Microsoft\Edge /v HideFirstRunExperience /t REG_DWORD /d 1 /f"#,
                #"reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f"#,
                #"powershell.exe -NoProfile -NonInteractive -Command "Get-AppxProvisionedPackage -Online | Where-Object { $_.DisplayName -in 'Microsoft.OutlookForWindows','MSTeams','MicrosoftTeams','Microsoft.Copilot' } | Remove-AppxProvisionedPackage -Online""#
            ]
        }
        pass("specialize",component("Shell-Setup",shell) + component("International-Core",international) + component("Deployment",commands(setup)))
        var oobe = ""
        if noExpress || automatic { oobe += "<ProtectYourPC>3</ProtectYourPC>" }
        if offlineAccount || automatic { oobe += "<HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>" }
        if automatic { oobe += "<HideEULAPage>true</HideEULAPage>" }
        var login = oobe.isEmpty ? "" : "<OOBE>" + oobe + "</OOBE>"
        var first = [String]()
        if !user.isEmpty {
            // Windows answer-file encoding is reversible. Never use a reusable password.
            let value = (initialPassword + "Password").data(using:.utf16LittleEndian)!.base64EncodedString()
            login += """
            <UserAccounts><LocalAccounts><LocalAccount wcm:action="add"><Name>\(user)</Name><DisplayName>\(user)</DisplayName><Group>Administrators</Group>
            <Password><Value>\(value)</Value><PlainText>false</PlainText></Password></LocalAccount></LocalAccounts></UserAccounts>
            """
            first.append("net.exe user \(user) /logonpasswordchg:yes")
        }
        if cleanup {
            first += [
                #"reg.exe add HKCU\Software\Policies\Microsoft\Windows\WindowsCopilot /v TurnOffWindowsCopilot /t REG_DWORD /d 1 /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager /v SystemPaneSuggestionsEnabled /t REG_DWORD /d 0 /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\Search /v SearchboxTaskbarMode /t REG_DWORD /d 1 /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\Search /v SearchboxTaskbarModeCache /t REG_DWORD /d 1 /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\Search /v BingSearchEnabled /t REG_DWORD /d 0 /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced /v ShowCopilotButton /t REG_DWORD /d 0 /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced /v Start_Layout /t REG_DWORD /d 1 /f"#,
                #"reg.exe add HKCU\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32 /ve /t REG_SZ /d "" /f"#,
                #"reg.exe add HKCU\Software\Microsoft\Windows\CurrentVersion\Feeds /v ShellFeedsTaskbarViewMode /t REG_DWORD /d 2 /f"#
            ]
        }
        if policy { first.append(Self.policyCommand) }
        login += commands(first,logon:true)
        var final = component("Shell-Setup",login)
        if preventEncryption {
            final += component("SecureStartup-FilterDriver","<PreventDeviceEncryption>true</PreventDeviceEncryption>")
            final += component("EnhancedStorage-Adm","<TCGSecurityActivationDisabled>1</TCGSecurityActivationDisabled>")
        }
        pass("oobeSystem",final)
        let result = Data((xml + "</unattend>").utf8)
        _ = try XMLDocument(data:result,options:[.nodeLoadExternalEntitiesNever])
        return result
    }

    // KB5042562. Never replace an existing EFI policy or select a different drive.
    static let policyCommand = #"powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $p=Join-Path $env:windir 'System32\SecureBootUpdates\SkuSiPolicy.p7b'; if (!(Test-Path $p) -or (Test-Path 'S:\')) {exit 1}; if ((Read-Host 'KB5042562: UEFI lock can prevent boot. Update Windows, WinRE and recovery media first. Type APPLY only if ready') -cne 'APPLY') {exit}; mountvol S: /S; if ($LASTEXITCODE -ne 0) {exit 1}; try { $to='S:\EFI\Microsoft\Boot\SkuSiPolicy.p7b'; if (Test-Path 'S:\EFI\Microsoft\Boot\BCD') { [IO.File]::Copy($p,$to,$false) } } finally { mountvol S: /D }""#
}
