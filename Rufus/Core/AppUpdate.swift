import AppKit
import CryptoKit
import Foundation

/// GitHub Releases-backed OTA updater with SHA-256 verification, codesign validation,
/// and atomic in-place bundle replacement (or installer handoff on read-only volumes).
struct AppUpdate: Equatable {
    static let defaultRepository = "rizkyghofur/rufus_for_mac"
    static let bundleIdentifier = "com.ridadev.rufus"
    static let checkNotification = Notification.Name("RufusCheckForUpdates")
    private static let maxDownloadBytes: Int64 = 256 << 20

    let version: String
    let file: String
    let sha256: String
    let summary: String
    let downloadURL: URL
    let releaseURL: URL

    enum InstallOutcome: Equatable {
        case relaunchScheduled
        case openedInstaller(URL)
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let digest: String?
        }
        let tag_name: String
        let name: String?
        let html_url: String
        let draft: Bool?
        let prerelease: Bool?
        let body: String?
        let assets: [Asset]
    }

    static var invalid: BurnError {
        BurnError(tr("Could not read a valid GitHub release for updates.",
                     "Rilis GitHub yang valid untuk pembaruan tidak ditemukan."))
    }

    static func latestReleaseURL(repository: String = defaultRepository) -> URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard ISOChoice.secure(url), let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host == "objects.githubusercontent.com"
            || host == "release-assets.githubusercontent.com"
            || host.hasSuffix(".githubusercontent.com")
    }

    static func parseGitHubRelease(_ data: Data, expectedRepo: String = defaultRepository) throws -> AppUpdate {
        guard data.count <= 2 << 20 else { throw invalid }
        let release: GitHubRelease
        do { release = try JSONDecoder().decode(GitHubRelease.self, from: data) }
        catch { throw invalid }
        guard release.draft != true, release.prerelease != true else { throw invalid }

        let rawTag = release.tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
        guard version.range(of: "^[0-9]+(\\.[0-9]+){1,3}$", options: .regularExpression) != nil else { throw invalid }

        let repoPath = "/\(expectedRepo.lowercased())/releases/"
        guard let releaseURL = URL(string: release.html_url),
              ISOChoice.secure(releaseURL),
              releaseURL.host?.lowercased() == "github.com",
              releaseURL.path.lowercased().hasPrefix(repoPath) else { throw invalid }

        let downloadPrefix = "/\(expectedRepo.lowercased())/releases/download/"
        let candidates = release.assets.filter { asset in
            asset.name.range(of: "^Rufus-[0-9.]+\\.(dmg|zip)$", options: .regularExpression) != nil
        }
        let preferred = candidates.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
            ?? candidates.first(where: { $0.name.lowercased().hasSuffix(".zip") })
        guard let asset = preferred,
              let downloadURL = URL(string: asset.browser_download_url),
              ISOChoice.secure(downloadURL),
              downloadURL.host?.lowercased() == "github.com",
              downloadURL.path.lowercased().hasPrefix(downloadPrefix) else { throw invalid }

        let sha = extractSHA256(for: asset, body: release.body)
        guard let sha else { throw invalid }

        return AppUpdate(
            version: version,
            file: asset.name,
            sha256: sha,
            summary: extractSummary(body: release.body, fallback: release.name),
            downloadURL: downloadURL,
            releaseURL: releaseURL
        )
    }

    private static func extractSHA256(for asset: GitHubRelease.Asset, body: String?) -> String? {
        if let digest = asset.digest?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           digest.hasPrefix("sha256:") {
            let hex = String(digest.dropFirst(7))
            if hex.count == 64 && hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) { return hex }
        }
        guard let body else { return nil }
        for line in body.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, parts[0].count == 64 else { continue }
            let hex = String(parts[0]).lowercased()
            let file = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "*`"))
            if file == asset.name && hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) { return hex }
        }
        return nil
    }

    private static func extractSummary(body: String?, fallback: String?) -> String {
        guard let body else { return fallback ?? "" }
        var lines = [String]()
        var inFence = false
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || line.isEmpty || line.hasPrefix("#") || line.hasPrefix("---") || line.hasPrefix(">") { continue }
            let clean = line
                .replacingOccurrences(of: "^[-*]\\s+", with: "• ", options: .regularExpression)
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
            if clean.hasPrefix("• ") {
                lines.append(clean)
                if lines.count == 3 { break }
            }
        }
        return lines.isEmpty ? (fallback ?? "") : lines.joined(separator: "\n")
    }

    func isNewer(than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    static func fetchLatest(repository: String = defaultRepository,
                            currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
                            configuration: URLSessionConfiguration = .ephemeral) async throws -> AppUpdate {
        let url = latestReleaseURL(repository: repository)
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Rufus-for-Mac/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let final = http.url, ISOChoice.secure(final),
              final.host?.lowercased() == "api.github.com" else { throw invalid }
        return try parseGitHubRelease(data, expectedRepo: repository)
    }

    static func downloadVerified(_ update: AppUpdate, into directory: URL,
                                 configuration: URLSessionConfiguration = .ephemeral,
                                 progress: @escaping (Double) -> Void) throws -> URL {
        let fetcher = OTAFetcher()
        return try fetcher.download(update, into: directory, configuration: configuration, progress: progress)
    }

    static func stageApp(from package: URL, expectedVersion: String, workDir: URL) throws -> URL {
        let fm = FileManager.default
        let staged = workDir.appendingPathComponent("Rufus.app")
        if fm.fileExists(atPath: staged.path) { try fm.removeItem(at: staged) }

        switch package.pathExtension.lowercased() {
        case "dmg":
            try Tool.run(Tool.image, ["verify", package.path])
            let attachArgs = ["attach", "-readonly", "-nobrowse", "-noautoopen", "-plist", package.path]
            let entities = try Tool.plist(Tool.image, attachArgs)["system-entities"] as? [[String: Any]] ?? []
            guard let dev = entities.compactMap({ $0["dev-entry"] as? String }).min(by: { $0.count < $1.count }),
                  let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first else {
                throw BurnError(tr("Could not mount downloaded update image.", "Tidak dapat membuka file update DMG."))
            }
            do {
                guard try Tool.info(dev)["VirtualOrPhysical"] as? String == "Virtual" else { throw Transfer.mismatch }
                let sourceApp = URL(fileURLWithPath: mountPath).appendingPathComponent("Rufus.app")
                guard fm.fileExists(atPath: sourceApp.path) else {
                    throw BurnError(tr("Rufus.app was not found inside the update image.", "Rufus.app tidak ditemukan di dalam DMG pembaruan."))
                }
                try Tool.run("/usr/bin/ditto", [sourceApp.path, staged.path])
            } catch {
                _ = try? Tool.run(Tool.image, ["detach", dev])
                throw error
            }
            _ = try? Tool.run(Tool.image, ["detach", dev])
        case "zip":
            let extract = workDir.appendingPathComponent("extract")
            try fm.createDirectory(at: extract, withIntermediateDirectories: true)
            try Tool.run("/usr/bin/ditto", ["-x", "-k", package.path, extract.path])
            let sourceApp = extract.appendingPathComponent("Rufus.app")
            guard fm.fileExists(atPath: sourceApp.path) else {
                throw BurnError(tr("Rufus.app was not found inside the update archive.", "Rufus.app tidak ditemukan di dalam arsip pembaruan."))
            }
            try fm.moveItem(at: sourceApp, to: staged)
        default:
            throw invalid
        }

        try verifyStagedApp(staged, expectedVersion: expectedVersion)
        return staged
    }

    static func verifyStagedApp(_ appURL: URL, expectedVersion: String) throws {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String, id == bundleIdentifier,
              let ver = plist["CFBundleShortVersionString"] as? String, ver == expectedVersion,
              let execName = plist["CFBundleExecutable"] as? String, !execName.isEmpty else {
            throw BurnError(tr("Downloaded app identity or version does not match this release.",
                               "Identitas atau versi aplikasi yang diunduh tidak cocok dengan rilis ini."))
        }
        let exec = appURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
        guard FileManager.default.isExecutableFile(atPath: exec.path) else {
            throw BurnError(tr("Downloaded app executable is missing.", "Berkas eksekusi aplikasi pembaruan tidak ditemukan."))
        }
        let archOut = String(decoding: try Tool.run("/usr/bin/lipo", ["-archs", exec.path]), as: UTF8.self)
            .split(whereSeparator: \.isWhitespace).map(String.init)
        #if arch(arm64)
        let compatible = archOut.contains("arm64") || archOut.contains("arm64e")
        #else
        let compatible = archOut.contains("x86_64")
        #endif
        guard compatible else {
            throw BurnError(tr("Downloaded update does not support this Mac's CPU architecture.",
                               "Pembaruan yang diunduh tidak mendukung arsitektur CPU Mac ini."))
        }
        try Tool.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", appURL.path])
    }

    static func canReplaceInPlace(_ appURL: URL) -> Bool {
        let path = appURL.standardizedFileURL.path
        guard path.hasSuffix(".app"),
              !path.hasPrefix("/Volumes/"),
              !path.contains("/AppTranslocation/") else { return false }
        let fm = FileManager.default
        let parent = appURL.deletingLastPathComponent().path
        guard fm.isWritableFile(atPath: parent) else { return false }
        if fm.fileExists(atPath: path) { return fm.isWritableFile(atPath: path) }
        return true
    }

    static func replaceBundle(stagedApp: URL, targetApp: URL) throws {
        let fm = FileManager.default
        let parent = targetApp.deletingLastPathComponent()
        let backup = parent.appendingPathComponent("." + targetApp.lastPathComponent + ".backup." + UUID().uuidString)
        let hadExisting = fm.fileExists(atPath: targetApp.path)
        if hadExisting { try fm.moveItem(at: targetApp, to: backup) }
        do {
            try fm.moveItem(at: stagedApp, to: targetApp)
        } catch {
            if hadExisting && fm.fileExists(atPath: backup.path) {
                _ = try? fm.moveItem(at: backup, to: targetApp)
            }
            throw error
        }
        if hadExisting { _ = try? fm.removeItem(at: backup) }
    }

    static func installAndRelaunch(_ update: AppUpdate,
                                   currentApp: URL = Bundle.main.bundleURL,
                                   progress: @escaping (String, Double) -> Void) throws -> InstallOutcome {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("rufus-ota-" + UUID().uuidString)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        var keepWorkDir = false
        defer { if !keepWorkDir { _ = try? fm.removeItem(at: workDir) } }

        progress(tr("Downloading update…", "Mengunduh pembaruan…"), 0)
        let package = try downloadVerified(update, into: workDir) { fraction in
            progress(tr("Downloading update…", "Mengunduh pembaruan…"), fraction * 0.75)
        }

        progress(tr("Verifying package…", "Memverifikasi paket…"), 0.85)
        let staged = try stageApp(from: package, expectedVersion: update.version, workDir: workDir)

        if canReplaceInPlace(currentApp) {
            progress(tr("Installing update…", "Memasang pembaruan…"), 0.95)
            try spawnSwapAndRelaunch(pid: ProcessInfo.processInfo.processIdentifier,
                                     stagedApp: staged,
                                     targetApp: currentApp.standardizedFileURL,
                                     workDir: workDir)
            keepWorkDir = true
            progress(tr("Restarting Rufus…", "Memulai ulang Rufus…"), 1.0)
            return .relaunchScheduled
        } else {
            let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
            var dest = downloads.appendingPathComponent(update.file)
            if fm.fileExists(atPath: dest.path) {
                let stem = dest.deletingPathExtension().lastPathComponent
                let ext = dest.pathExtension
                dest = downloads.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(6)).\(ext)")
            }
            try fm.copyItem(at: package, to: dest)
            progress(tr("Opened verified installer", "Installer terverifikasi dibuka"), 1.0)
            DispatchQueue.main.async { NSWorkspace.shared.open(dest) }
            return .openedInstaller(dest)
        }
    }

    private static func spawnSwapAndRelaunch(pid: Int32, stagedApp: URL, targetApp: URL, workDir: URL) throws {
        let scriptURL = workDir.appendingPathComponent("apply-update.sh")
        let script = """
        #!/bin/sh
        set -eu
        PID="$1"
        STAGED="$2"
        TARGET="$3"
        WORKDIR="$4"
        BACKUP="$(dirname "$TARGET")/.$(basename "$TARGET").backup.$$"
        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 150 ]; do
            sleep 0.2
            i=$((i + 1))
        done
        if [ -e "$TARGET" ]; then
            mv "$TARGET" "$BACKUP"
        fi
        if ! mv "$STAGED" "$TARGET"; then
            [ -e "$BACKUP" ] && mv "$BACKUP" "$TARGET" || true
            rm -rf "$WORKDIR"
            exit 1
        fi
        rm -rf "$BACKUP" "$WORKDIR"
        xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
        /usr/bin/open -n "$TARGET"
        """
        try Data(script.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [scriptURL.path, String(pid), stagedApp.path, targetApp.path, workDir.path]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
    }
}

private final class OTAFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var digest = SHA256()
    private var failure: Error?
    private var output: FileHandle?
    private var expectedLength: Int64 = -1
    private var receivedBytes: Int64 = 0
    private var onProgress: ((Double) -> Void)?

    func download(_ update: AppUpdate, into directory: URL,
                  configuration: URLSessionConfiguration,
                  progress: @escaping (Double) -> Void) throws -> URL {
        guard AppUpdate.isTrustedDownloadURL(update.downloadURL) else { throw AppUpdate.invalid }
        let fm = FileManager.default
        let temp = directory.appendingPathComponent("." + UUID().uuidString + ".part")
        let fd = open(temp.path, O_WRONLY | O_EXCL | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        output = handle
        onProgress = progress
        defer { try? handle.close(); try? fm.removeItem(at: temp) }

        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: update.downloadURL)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request)
        task.resume()
        done.wait()

        if let failure { throw failure }
        try handle.synchronize()
        try handle.close()
        let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard expectedLength < 0 || receivedBytes == expectedLength else {
            throw BurnError(tr("Incomplete update download.", "Unduhan pembaruan tidak lengkap."))
        }
        guard hash == update.sha256 else {
            throw BurnError(tr("Update SHA-256 checksum mismatch. Download discarded.",
                               "Checksum SHA-256 pembaruan tidak cocok. Unduhan dibuang."))
        }
        let final = directory.appendingPathComponent(update.file)
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        try fm.moveItem(at: temp, to: final)
        progress(1)
        return final
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, AppUpdate.isTrustedDownloadURL(url) {
            completionHandler(request)
        } else {
            failure = AppUpdate.invalid
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url, AppUpdate.isTrustedDownloadURL(url),
              http.mimeType != "text/html",
              http.expectedContentLength <= 256 << 20 else {
            failure = AppUpdate.invalid
            completionHandler(.cancel)
            return
        }
        expectedLength = http.expectedContentLength
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        receivedBytes += Int64(data.count)
        if receivedBytes > 256 << 20 {
            failure = AppUpdate.invalid
            dataTask.cancel()
            return
        }
        do {
            try output?.write(contentsOf: data)
            digest.update(data: data)
            if expectedLength > 0 {
                onProgress?(min(0.99, Double(receivedBytes) / Double(expectedLength)))
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        failure = failure ?? error
        done.signal()
    }
}
