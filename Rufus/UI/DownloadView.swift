import SwiftUI
import WebKit

struct DownloadView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var choice = 0
    @State private var address = ""
    @State private var hash = ""
    @State private var error = ""
    @State private var loading = false
    let start: (ISOChoice,URL) -> Void
    private let sources = [
        ("Ubuntu Desktop 26.04 LTS · x64","https://releases.ubuntu.com/26.04/","-desktop-amd64.iso"),
        ("Ubuntu Desktop 24.04 LTS · x64","https://releases.ubuntu.com/24.04/","-desktop-amd64.iso"),
        ("Debian netinst · x64","https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/","-amd64-netinst.iso"),
        ("Debian netinst · ARM64","https://cdimage.debian.org/debian-cd/current/arm64/iso-cd/","-arm64-netinst.iso"),
        ("UEFI Shell (pbatard)","https://api.github.com/repos/pbatard/UEFI-Shell/releases/latest","-RELEASE.iso")
    ]
    private var windowsURL: String? {
        switch choice {
        case 1: return "https://www.microsoft.com/software-download/windows11"
        case 2: return "https://www.microsoft.com/software-download/windows11arm64"
        case 3: return "https://www.microsoft.com/software-download/windows10ISO"
        default: return nil
        }
    }
    private var isCatalog: Bool { choice >= 4 }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(tr("Download ISO","Unduh ISO")).font(.title2.bold())
            Picker(tr("Source","Sumber"),selection:$choice) {
                Text(tr("Direct HTTPS link","Tautan HTTPS langsung")).tag(0)
                Text("Windows 11 · x64").tag(1)
                Text("Windows 11 · ARM64").tag(2)
                Text("Windows 10").tag(3)
                ForEach(sources.indices,id:\.self) { i in Text(sources[i].0).tag(i+4) }
            }
            if let pageURL = windowsURL {
                Text(tr("Choose the edition and language on Microsoft’s site, then click the ISO link. You can also paste a temporary link below.",
                        "Pilih edisi dan bahasa di situs Microsoft, lalu klik tautan ISO. Tautan sementara juga bisa ditempel di bawah."))
                    .fixedSize(horizontal:false,vertical:true)
                MicrosoftPage(address: pageURL) { url in address = url.absoluteString; hash = ""; error = "" }
                    .id(choice).frame(height:min(410,(NSScreen.main?.visibleFrame.height ?? 800) * 0.48))
            }
            if loading { ProgressView().controlSize(.small) }
            TextField("https://…/image.iso",text:$address).disabled(isCatalog)
            TextField(tr("SHA-256 from publisher (optional)","SHA-256 dari penerbit (opsional)"),text:$hash).disabled(isCatalog)
            if !error.isEmpty { Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if isCatalog { Button(tr("Use link","Pakai tautan")) { choice = 0 } }
                Spacer()
                Button(tr("Cancel","Batal")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save ISO…","Simpan ISO…")) { save() }
                    .disabled(address.isEmpty || loading).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: windowsURL != nil ? 730 : 490)
        .task(id:choice) {
            address = ""; hash = ""; error = ""; loading = false
            guard isCatalog else { return }
            let item = sources[choice - 4]
            guard let base = URL(string:item.1) else { return }
            loading = true
            do {
                let iso: ISOChoice
                if base.host == "api.github.com" {
                    var req = URLRequest(url: base)
                    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                    let (data, response) = try await URLSession.shared.data(for: req)
                    try Task.checkCancellation()
                    guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == base.host,
                          response.url?.scheme == "https" else { throw ISOChoice.invalid }
                    iso = try ISOChoice.githubRelease(data, suffix: item.2)
                } else {
                    let (data,response) = try await URLSession.shared.data(from:base.appendingPathComponent("SHA256SUMS"))
                    try Task.checkCancellation()
                    guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.host == base.host,
                          response.url?.scheme == "https", data.count < 2<<20 else { throw ISOChoice.invalid }
                    iso = try ISOChoice.catalog(String(decoding:data,as:UTF8.self),base:base,suffix:item.2)
                }
                address = iso.url.absoluteString
                hash = iso.checksum
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
    private func save() {
        do {
            let iso = try ISOChoice(address,hash)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = iso.url.pathExtension.lowercased() == "iso" ? iso.url.lastPathComponent : "image.iso"
            guard panel.runModal() == .OK, let file = panel.url else { return }
            dismiss()
            start(iso,file)
        } catch { self.error = error.localizedDescription }
    }
}

/// Only Microsoft handles edition/language selection. No cookies or web scripts
/// are copied out of the private browser. Capture only the selected ISO URL.
private struct MicrosoftPage: NSViewRepresentable {
    let address: String
    let selected: (URL)->Void
    func makeCoordinator() -> Navigation { Navigation(selected) }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate = context.coordinator
        web.pageZoom = 0.83
        if let url = URL(string: address) { web.load(URLRequest(url: url)) }
        return web
    }
    func updateNSView(_ web:WKWebView,context:Context) {}
    final class Navigation: NSObject, WKNavigationDelegate {
        let select: (URL)->Void
        init(_ select:@escaping(URL)->Void) { self.select = select }
        func webView(_ webView:WKWebView, decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            guard let url = action.request.url, ISOChoice.secure(url), let host = url.host?.lowercased(),
                  host == "microsoft.com" || host.hasSuffix(".microsoft.com") else { decisionHandler(.cancel); return }
            if url.pathExtension.lowercased() == "iso" {
                select(url)
                decisionHandler(.cancel)
            } else { decisionHandler(.allow) }
        }
    }
}
