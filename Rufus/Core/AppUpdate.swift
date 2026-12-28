import Foundation

/// Parses the release metadata block embedded in the landing page (`<script id="update">`)
/// or a standalone JSON manifest, only on explicit user request.
struct AppUpdate: Equatable {
    let version: String
    let file: String
    let sha256: String
    let minimum: String
    let notes: [String: [String]]
    let downloadURL: URL

    private struct Manifest: Decodable {
        let version: String
        let file: String
        let sha256: String
        let minimum: String
        let notes: [String: [String]]?
    }

    static var invalid: BurnError {
        BurnError(tr("Could not read a valid update manifest from this address.",
                     "Manifest pembaruan yang valid tidak ditemukan di alamat ini."))
    }

    static func parse(_ data: Data, base: URL) throws -> AppUpdate {
        guard ISOChoice.secure(base), data.count <= 2 << 20 else { throw invalid }
        let jsonData: Data
        if let text = String(data: data, encoding: .utf8),
           let open = text.range(of: #"<script\s+type="application/json"\s+id="update">"#, options: .regularExpression),
           let close = text.range(of: "</script>", range: open.upperBound..<text.endIndex) {
            jsonData = Data(text[open.upperBound..<close.lowerBound].utf8)
        } else {
            jsonData = data
        }
        let manifest: Manifest
        do { manifest = try JSONDecoder().decode(Manifest.self, from: jsonData) }
        catch { throw invalid }
        guard manifest.version.range(of: "^[0-9]+(\\.[0-9]+){1,3}$", options: .regularExpression) != nil,
              manifest.minimum.range(of: "^[0-9]+(\\.[0-9]+){0,2}$", options: .regularExpression) != nil,
              manifest.file.range(of: "^Rufus-[0-9.]+\\.zip$", options: .regularExpression) != nil,
              manifest.sha256.count == 64,
              manifest.sha256.allSatisfy({ $0.isHexDigit && $0.isASCII }),
              let target = URL(string: manifest.file, relativeTo: base)?.absoluteURL,
              ISOChoice.secure(target), target.host == base.host else { throw invalid }
        return AppUpdate(version: manifest.version, file: manifest.file, sha256: manifest.sha256.lowercased(),
                         minimum: manifest.minimum, notes: manifest.notes ?? [:], downloadURL: target)
    }

    func isNewer(than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    func localizedNotes(language: String) -> [String] {
        notes[language] ?? notes["en"] ?? notes["id"] ?? []
    }

    static func fetch(from address: String, configuration: URLSessionConfiguration = .ephemeral) async throws -> AppUpdate {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ISOChoice.secure(url) else { throw invalid }
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let final = http.url, ISOChoice.secure(final), final.host == url.host else { throw invalid }
        return try parse(data, base: final)
    }
}
