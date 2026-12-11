import Foundation
import HoldStillCore

struct MacDisks: Disks {
    /// PhotoKit uses the System Photo Library but doesn't say where it is. It's normally in the Pictures folder.
    /// It can also be on another local disk in one of the two formats that Photos accepts.
    func possibleLibraryDisks() -> [Disk] {
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsReadOnlyKey]
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(keys), options: .skipHiddenVolumes
        ) ?? []
        let others = volumes.filter { volume in
            guard let values = try? volume.resourceValues(forKeys: keys), let system = fileSystem(at: volume) else {
                return false
            }
            return values.volumeIsLocal == true && values.volumeIsReadOnly == false
                && ["apfs", "hfs"].contains(system.type)
        }
        var seen: Set<Disk.ID> = []
        return ([.picturesDirectory] + others).map(disk).filter { seen.insert($0.id).inserted }
    }

    func disk(holding folder: URL) -> Disk {
        let name = try? folder.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName
        return Disk(id: fileSystem(at: folder)?.diskID ?? folder.path, name: name ?? folder.path, folder: folder)
    }

    /// Leaves out purgeable space, because macOS decides whether and when to free it.
    func freeSpace(on disk: Disk) -> Int64? {
        guard let system = fileSystem(at: disk.folder), system.diskID == disk.id else { return nil }
        return system.freeSpace
    }

    private struct FileSystem {
        let type: String
        /// Volumes that share an APFS container share its free space.
        let diskID: String
        let freeSpace: Int64
    }

    private func fileSystem(at url: URL) -> FileSystem? {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return nil }
        let type = string(info.f_fstypename)
        let source = string(info.f_mntfromname)
        let container = type == "apfs" ? source.prefixMatch(of: /\/dev\/disk[0-9]+/).map { String($0.output) } : nil
        return FileSystem(
            type: type,
            diskID: container ?? source,
            freeSpace: Int64(clamping: info.f_bavail * UInt64(info.f_bsize))
        )
    }

    private func string<T>(_ characters: T) -> String {
        withUnsafeBytes(of: characters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
