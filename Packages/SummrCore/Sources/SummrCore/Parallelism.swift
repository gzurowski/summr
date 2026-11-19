import Foundation
import IOKit
import IOKit.storage

/// How many files a job processes at a time.
public enum Parallelism: Hashable, Sendable {
    /// Several files at a time if they are all on SSDs, otherwise one.
    /// Hard disks and network volumes read several files in parallel more slowly than sequentially.
    case automatic
    case files(Int)

    /// How many files `automatic` processes at a time on SSDs: one per performance core.
    public static let solidStateFiles =
        cores("hw.perflevel0.physicalcpu") ?? cores("hw.physicalcpu") ?? 4

    /// The most files worth hashing at a time: one per physical core.
    public static let mostFiles =
        cores("hw.physicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount

    /// How many of `urls` to hash at a time.
    func limit(for urls: [URL]) -> Int {
        switch self {
        case .files(let count): max(count, 1)
        case .automatic: Self.areOnSolidState(urls) ? Self.solidStateFiles : 1
        }
    }

    /// True if each file's folder is on a local drive that macOS reports as solid-state.
    private static func areOnSolidState(_ urls: [URL]) -> Bool {
        var devices: Set<String> = []
        for folder in Set(urls.map { $0.deletingLastPathComponent() }) {
            var volume = statfs()
            // A missing folder has nothing to read.
            guard statfs(folder.path(percentEncoded: false), &volume) == 0 else {
                continue
            }
            guard volume.f_flags & UInt32(MNT_LOCAL) != 0 else {
                return false
            }
            devices.insert(
                withUnsafeBytes(of: volume.f_mntfromname) {
                    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
                })
        }
        return devices.allSatisfy(isSolidState)
    }

    /// `device` is what the volume is mounted from, such as `/dev/disk3s5`.
    private static func isSolidState(_ device: String) -> Bool {
        guard device.hasPrefix("/dev/") else {
            return false
        }
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(5))))
        guard service != IO_OBJECT_NULL else {
            return false
        }
        defer { IOObjectRelease(service) }

        // The physical drive reports it, so search the volume's parents, which include the drive
        // below an APFS container.
        let characteristics =
            IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, kIOPropertyDeviceCharacteristicsKey as CFString,
                kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            as? [String: Any]
        return characteristics?[kIOPropertyMediumTypeKey] as? String
            == kIOPropertyMediumTypeSolidStateKey
    }

    /// A core count from `sysctl`, nil if the system has no such entry.
    private static func cores(_ name: String) -> Int? {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &count, &size, nil, 0) == 0 else {
            return nil
        }
        return Int(count)
    }
}
