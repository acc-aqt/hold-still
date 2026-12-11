import Foundation

enum DiskRole {
    case library
    case export
}

/// The bytes that something will take on each disk.
struct SpaceNeed {
    var library: Int64 = 0
    var export: Int64 = 0

    static func + (a: SpaceNeed, b: SpaceNeed) -> SpaceNeed {
        SpaceNeed(library: a.library + b.library, export: a.export + b.export)
    }
}

struct FreeSpace {
    let library: Int64?
    let export: Int64?
}

struct DiskShortage {
    let role: DiskRole
    let diskName: String
    /// Nil if it couldn't be read.
    let free: Int64?
    let isSharedWithExports: Bool
}

struct ShortOfSpace: Error {
    let roles: Set<DiskRole>
}

/// Keeps space free on the disks that hold the photo library and the exports.
struct SpaceGuard {
    private static let minimumFree: Int64 = 5_000_000_000
    /// Well above the size of any usual Live Photo's image or video.
    private static let assumedFileSize: Int64 = 100_000_000

    let library: any PhotoLibrary
    let journal: Journal
    let exporter: Exporter?
    let disks: any Disks
    let libraryDisk: Disk
    let exportDisk: Disk?

    /// What converting the photo will take from now on.
    func need(for photoID: Photo.ID) async -> SpaceNeed {
        let imageSize = assumedSize(library.imageSize(ofPhoto: photoID))
        var need = SpaceNeed()
        if await library.isImageDownloaded(ofPhoto: photoID) != true {
            need.library += imageSize
        }
        if let stillID = journal.entry(for: photoID)?.stillID, library.photo(stillID) != nil {
            // It's read to check it, so it's downloaded if Photos has moved it to iCloud.
            if await library.isImageDownloaded(ofPhoto: stillID) != true {
                need.library += assumedSize(library.imageSize(ofPhoto: stillID))
            }
        } else {
            need.library += imageSize
        }
        if let exporter, !exporter.mayHaveExport(photoID) {
            need = need + (await needForExport(of: photoID, imageData: nil))
        }
        return need
    }

    func needForExport(of photoID: Photo.ID, imageData: Data?) async -> SpaceNeed {
        let videoSize = assumedSize(library.videoSize(ofPhoto: photoID))
        let isDownloaded = await library.isVideoDownloaded(ofPhoto: photoID) == true
        return SpaceNeed(
            library: isDownloaded ? 0 : videoSize,
            export: imageSize(ofPhoto: photoID, imageData) + videoSize
        )
    }

    func needForStill(of photoID: Photo.ID, imageData: Data) -> SpaceNeed {
        SpaceNeed(library: imageSize(ofPhoto: photoID, imageData))
    }

    func check(_ need: SpaceNeed) throws {
        let short = shortage(for: need, in: freeSpace())
        if !short.isEmpty { throw ShortOfSpace(roles: short) }
    }

    /// Chooses as many photos as fit together, up to `limit`. If none fits, says which disks are short of space.
    func fitting(
        _ photos: [SelectedPhoto],
        needs: [Photo.ID: SpaceNeed],
        limit: Int
    ) -> (photos: [SelectedPhoto], short: Set<DiskRole>) {
        let free = freeSpace()
        var total = SpaceNeed()
        var chosen: [SelectedPhoto] = []
        var short: Set<DiskRole> = []
        for photo in photos {
            if chosen.count == limit { break }
            let need = needs[photo.id] ?? SpaceNeed()
            let missing = shortage(for: total + need, in: free)
            if missing.isEmpty {
                total = total + need
                chosen.append(photo)
            } else {
                short.formUnion(missing)
            }
        }
        return (chosen, chosen.isEmpty ? short : [])
    }

    func describe(_ roles: Set<DiskRole>) -> [DiskShortage] {
        let free = freeSpace()
        var shortages: [DiskShortage] = []
        if roles.contains(.library) {
            shortages.append(DiskShortage(
                role: .library, diskName: libraryDisk.name, free: free.library, isSharedWithExports: isShared
            ))
        }
        if let exportDisk, roles.contains(.export), !(isShared && roles.contains(.library)) {
            shortages.append(DiskShortage(
                role: .export, diskName: exportDisk.name, free: free.export, isSharedWithExports: isShared
            ))
        }
        return shortages
    }

    private var isShared: Bool { exportDisk?.id == libraryDisk.id }

    private func freeSpace() -> FreeSpace {
        FreeSpace(library: disks.freeSpace(on: libraryDisk), export: exportDisk.flatMap(disks.freeSpace))
    }

    /// Something that takes no space on a disk always fits there.
    private func shortage(for need: SpaceNeed, in free: FreeSpace) -> Set<DiskRole> {
        let onLibraryDisk = need.library + (isShared ? need.export : 0)
        let onExportDisk = need.export + (isShared ? need.library : 0)
        var short: Set<DiskRole> = []
        if onLibraryDisk > 0, (free.library ?? 0) - onLibraryDisk < Self.minimumFree {
            short.insert(.library)
        }
        if exportDisk != nil, onExportDisk > 0, (free.export ?? 0) - onExportDisk < Self.minimumFree {
            short.insert(.export)
        }
        return short
    }

    private func imageSize(ofPhoto photoID: Photo.ID, _ data: Data?) -> Int64 {
        let reported = library.imageSize(ofPhoto: photoID)
        guard let data else { return assumedSize(reported) }
        return max(reported ?? 0, Int64(data.count))
    }

    private func assumedSize(_ reported: Int64?) -> Int64 {
        guard let reported, reported > 0 else { return Self.assumedFileSize }
        return reported
    }
}
