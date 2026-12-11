import Foundation

public struct Disk: Sendable, Identifiable {
    /// The same for all folders and volumes that share free space.
    public let id: String
    public let name: String
    /// Any folder on the disk.
    public let folder: URL

    public init(id: String, name: String, folder: URL) {
        self.id = id
        self.name = name
        self.folder = folder
    }
}

public protocol Disks {
    /// The disks that may hold the photo library, which Photos doesn't reveal. Never empty.
    func possibleLibraryDisks() -> [Disk]
    func disk(holding folder: URL) -> Disk
    /// The bytes free right now, or nil if that can't be read or the disk is gone.
    func freeSpace(on disk: Disk) -> Int64?
}
