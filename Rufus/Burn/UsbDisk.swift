import Foundation
import DiskArbitration
import IOKit

struct Drive: Identifiable, Equatable {
    let name: String
    let node: String
    let id: UInt64
    let size: Int
    let sector: Int

    var fixed = false
    var title: String { (fixed ? "⚠ SSD/HDD • " : "") + "\(name) (\(node)) [\(bytes(size))]" }

    static func allowed(_ d: [String: Any], includeFixed: Bool = false) -> Bool {
        guard let removable = d[kDADiskDescriptionMediaRemovableKey as String] as? Bool else { return false }
        return d[kDADiskDescriptionMediaWholeKey as String] as? Bool == true && (removable || includeFixed) &&
        d[kDADiskDescriptionMediaWritableKey as String] as? Bool == true && d[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false &&
        d[kDADiskDescriptionMediaKindKey as String] as? String == "IOMedia" && d[kDADiskDescriptionDeviceProtocolKey as String] as? String == "USB"
    }

    static func list(includeFixed: Bool = false) -> [Drive] {
        var iterator: io_iterator_t = 0
        guard let session = DASessionCreate(nil),
              IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMedia"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [Drive] = []
        while case let media = IOIteratorNext(iterator), media != 0 {
            defer { IOObjectRelease(media) }
            var id: UInt64 = 0
            guard let disk = DADiskCreateFromIOMedia(nil, session, media),
                  let info = DADiskCopyDescription(disk) as? [String: Any], allowed(info,includeFixed:includeFixed),
                  IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS,
                  let node = info[kDADiskDescriptionMediaBSDNameKey as String] as? String, node.range(of: "^disk[0-9]+$", options: .regularExpression) != nil,
                  let size = info[kDADiskDescriptionMediaSizeKey as String] as? Int, size > 0,
                  let sector = info[kDADiskDescriptionMediaBlockSizeKey as String] as? Int, [512, 4096].contains(sector) else { continue }
            let labels = [kDADiskDescriptionDeviceVendorKey as String, kDADiskDescriptionDeviceModelKey as String].compactMap {
                (info[$0] as? String)?.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            result.append(Drive(name: labels.isEmpty ? "USB" : labels.joined(separator: " "),
                                node: node, id: id, size: size, sector: sector, fixed:info[kDADiskDescriptionMediaRemovableKey as String] as? Bool == false))
        }
        return result.sorted { $0.node < $1.node }
    }

    static var changed: BurnError {
        BurnError(tr("USB removed or changed. Select it again.", "USB terlepas atau berubah. Pilih ulang."))
    }

    func validate() throws {
        let info = try Tool.info(node)
        if fixed {
            let system = try Tool.info("/")
            guard system["Internal"] as? Bool == true, system["ParentWholeDisk"] as? String != node else { throw Self.changed }
        }
        guard info["BusProtocol"] as? String == "USB", info["Internal"] as? Bool == false,
              info["VirtualOrPhysical"] as? String == "Physical", info["WholeDisk"] as? Bool == true,
              info["Writable"] as? Bool == true, info["Removable"] as? Bool == !fixed,
              info["DeviceIdentifier"] as? String == node, info["Size"] as? Int == size,
              Drive.list(includeFixed:fixed).contains(self) else { throw Self.changed }
    }
}
