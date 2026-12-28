import Foundation

func tr(_ en: String, _ id: String) -> String {
    AppLanguage.translate(en, id: id)
}

struct BurnError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func bytes(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}

enum Tool {
    static let image = "/usr/bin/hdiutil"
    static let disk = "/usr/sbin/diskutil"

    @discardableResult
    static func run(_ tool: String, _ arguments: [String]) throws -> Data {
        let task = Process(), out = Pipe(), err = Pipe()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        if task.executableURL?.lastPathComponent == "wimlib-imagex" {
            var env = ProcessInfo.processInfo.environment
            env["WIMLIB_IMAGEX_IGNORE_CASE"] = "1"
            env["LC_ALL"] = "en_US.UTF-8"
            task.environment = env
        }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = out
        task.standardError = err
        try task.run()
        // Drain both streams concurrently, including diskutil's progress output.
        let text = ErrorOutput()
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            text.data = err.fileHandleForReading.readDataToEndOfFile()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        group.wait()
        guard task.terminationStatus == 0 else {
            let lines = String(decoding: text.data.isEmpty ? data : text.data, as: UTF8.self)
                .split(separator: "\n").filter { !$0.contains("WARNING:") }
            throw BurnError(lines.last.map(String.init) ?? "\(tool) (\(task.terminationStatus))")
        }
        return data
    }

    private final class ErrorOutput { var data = Data() }

    static func plist(_ tool: String, _ arguments: [String]) throws -> [String: Any] {
        let data = try run(tool, arguments)
        guard let result = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw BurnError("Invalid property list") }
        return result
    }

    static func info(_ device: String) throws -> [String: Any] {
        try plist(disk, ["info", "-plist", device])
    }
}

final class RawFile {
    let handle: FileHandle
    let length: Int

    init(reading url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        length = Int(try handle.seekToEnd())
    }

    func read(at offset: Int, count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0, count <= length, offset <= length - count else {
            throw BurnError(tr("Invalid file range.", "Rentang data tidak valid."))
        }
        try handle.seek(toOffset: UInt64(offset))
        if count == 0 { return [] }
        guard let data = try autoreleasepool(invoking: { try handle.read(upToCount: count) }), data.count == count else {
            throw BurnError(tr("Incomplete image.", "Image tidak lengkap."))
        }
        return Array(data)
    }
}
extension Array where Element == UInt8 {
    func number16(at offset: Int) -> Int { Int(self[offset]) | Int(self[offset + 1]) << 8 }
    func number32(at offset: Int) -> Int { number16(at: offset) | number16(at: offset + 2) << 16 }
    func number64(at offset: Int) -> Int { number32(at: offset) | number32(at: offset + 4) << 32 }
    mutating func put(_ value: Int, at offset: Int, count: Int) {
        for i in 0..<count { self[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }
}
