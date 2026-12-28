import Foundation
import CryptoKit

struct ISOChoice: Equatable {
    let url: URL
    let checksum: String
    static var invalid: BurnError {
        BurnError(tr("Expected a direct HTTPS link to a valid ISO image. Check the address or request a fresh link.",
                     "Gunakan tautan langsung HTTPS ke ISO yang valid. Periksa alamat atau minta tautan baru."))
    }

    init(_ address: String, _ sha: String = "") throws {
        let hash = sha.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard let url = URL(string:address.trimmingCharacters(in:.whitespacesAndNewlines)),
              Self.secure(url) else { throw Self.invalid }
        guard hash.isEmpty || hash.count == 64 && hash.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
            throw BurnError(tr("SHA-256 requires 64 hexadecimal digits.", "SHA-256 harus berisi 64 digit heksadesimal."))
        }
        self.url = url
        checksum = hash
    }

    static func secure(_ url:URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.password == nil && url.user == nil
    }

    static func catalog(_ list:String, base:URL, suffix:String) throws -> ISOChoice {
        let items = list.split(whereSeparator:\.isNewline).compactMap { line -> ISOChoice? in
            let parts = line.split(whereSeparator:\.isWhitespace)
            guard parts.count == 2, parts[0].count == 64 else { return nil }
            let file = String(parts[1].drop(while:{ $0 == "*" }))
            guard file.hasSuffix(suffix), file.range(of:"^(ubuntu|debian)-[0-9.]+-[a-z0-9-]+[.]iso$",options:.regularExpression) != nil else { return nil }
            return try? ISOChoice(base.appendingPathComponent(file).absoluteString,String(parts[0]))
        }
        guard let newest = items.max(by:{ $0.url.lastPathComponent.compare($1.url.lastPathComponent,options:.numeric) == .orderedAscending }) else {
            throw invalid
        }
        return newest
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let digest: String?
        }
        let assets: [Asset]
    }

    static func githubRelease(_ data: Data, suffix: String, expectedHost: String = "github.com") throws -> ISOChoice {
        guard data.count <= 2 << 20 else { throw invalid }
        let release: GitHubRelease
        do { release = try JSONDecoder().decode(GitHubRelease.self, from: data) }
        catch { throw invalid }
        let matches = release.assets.filter { $0.name.hasSuffix(suffix) && !$0.name.contains("Original") }
        guard let asset = matches.max(by: { $0.name.compare($1.name, options: .numeric) == .orderedAscending }),
              let url = URL(string: asset.browser_download_url),
              secure(url), url.host?.lowercased() == expectedHost else { throw invalid }
        let hash: String
        if let digest = asset.digest, digest.lowercased().hasPrefix("sha256:") {
            hash = String(digest.dropFirst(7))
        } else {
            hash = ""
        }
        return try ISOChoice(url.absoluteString, hash)
    }

    func validate(_ file:URL, hash:String, length:Int64) throws {
        let raw = try RawFile(reading:file)
        guard raw.length >= 34816, raw.length % 2048 == 0, length < 0 || raw.length == length else { throw Self.invalid }
        let magic = String(decoding:try raw.read(at:32769,count:5),as:UTF8.self)
        guard ["CD001","BEA01"].contains(magic) else { throw Self.invalid }
        guard checksum.isEmpty || checksum == hash else {
            throw BurnError(tr("ISO checksum mismatch. Download discarded.", "Checksum ISO berbeda. Unduhan dibuang."))
        }
    }
}

/// A serial delegate streams to a private file on the chosen volume.
/// The destination is created only after structural and checksum validation.
final class ISODownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let done = DispatchSemaphore(value:0)
    private var digest = SHA256()
    private var failure: Error?
    private var output: FileHandle?
    private var length: Int64 = -1

    func save(_ iso:ISOChoice, to file:URL, configuration:URLSessionConfiguration = .ephemeral,
              report:(String,Double) throws -> Void) throws -> String {
        let fm = FileManager.default
        guard file.pathExtension.lowercased() == "iso", !fm.fileExists(atPath:file.path) else {
            throw BurnError(tr("Choose a new .iso filename.", "Pilih nama file .iso yang belum ada."))
        }
        let temp = file.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".part")
        let descriptor = open(temp.path,O_WRONLY | O_EXCL | O_CREAT | O_NOFOLLOW,0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let stream = FileHandle(fileDescriptor:descriptor,closeOnDealloc:true)
        output = stream
        defer { try? stream.close(); try? fm.removeItem(at:temp) }
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration:configuration,delegate:self,delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with:iso.url)
        let phase = tr("Downloading ISO","Mengunduh ISO")
        try report(phase,0)
        task.resume()
        while done.wait(timeout:.now()+0.2) == .timedOut {
            let total = task.countOfBytesExpectedToReceive
            do { try report(phase,total > 0 ? min(0.99,Double(task.countOfBytesReceived)/Double(total)) : 0) }
            catch { task.cancel(); done.wait(); throw error }
        }
        if let failure { throw failure }
        try stream.synchronize()
        try stream.close()
        let hash = digest.finalize().map { String(format:"%02x",$0) }.joined()
        try iso.validate(temp,hash:hash,length:length)
        try report(phase,1)
        try fm.moveItem(at:temp,to:file)
        return hash
    }

    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(ISOChoice.secure) == true ? request : nil)
    }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url.map(ISOChoice.secure) == true, http.mimeType != "text/html" else {
            failure = ISOChoice.invalid
            completionHandler(.cancel)
            return
        }
        length = http.expectedContentLength
        completionHandler(.allow)
    }
    func urlSession(_ session:URLSession, dataTask:URLSessionDataTask, didReceive data:Data) {
        guard failure == nil else { return }
        do { try output?.write(contentsOf:data); digest.update(data:data) }
        catch { failure = error; dataTask.cancel() }
    }
    func urlSession(_ session:URLSession, task:URLSessionTask, didCompleteWithError error:Error?) {
        failure = failure ?? error
        done.signal()
    }
}
