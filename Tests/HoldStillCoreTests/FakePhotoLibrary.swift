import Foundation
import HoldStillCore

struct FakePhoto {
    var photo: Photo
    var details: PhotoDetails
    var imageData: Data
    var resources: [PhotoResource]
    var videoData: Data
    var videoSize: Int64?
    var imageSize: Int64?
}

struct FakeError: Error {}

/// A moment at which Hold Still is killed.
enum CrashPoint: CaseIterable, Sendable {
    case readingImage
    case readingVideo
    case beforeRecordingStill
    case beforeSavingStill
    case afterSavingStill
    case beforeSettingDate
    case afterSettingDate
    case beforeDeleting
    case afterDeleting
}

final class FakePhotoLibrary: PhotoLibrary {
    var access = PhotosAccess.full
    /// The photos in the library, by identifier. A still is identified as "still of" its original,
    /// and a second still of the same original as "second still of" it.
    private(set) var photos: [String: FakePhoto] = [:]
    /// The photos in each album, in order.
    private(set) var members: [String: [String]] = [:]
    private(set) var deletionRequests: [[String]] = []

    /// Photos whose image data can't be read, and why.
    var unreadable: [String: any Error] = [:]
    /// Photos whose image data isn't on this Mac. Downloading doesn't change that, because Photos may not keep the data.
    var onlyInICloud: Set<String> = []
    var failedDownloads: [String: any Error] = [:]
    var downloadProgress: [Double] = [1]
    private(set) var downloads: [String] = []
    var unreadableVideos: [String: any Error] = [:]
    var videosOnlyInICloud: Set<String> = []
    var failedVideoDownloads: [String: any Error] = [:]
    private(set) var videoReads: [String] = []
    private(set) var videoDownloads: [String] = []
    /// Runs when half of a video has been read.
    var duringVideoRead: (String) -> Void = { _ in }
    var failsToCreateStillOf: Set<String> = []
    /// Originals whose stills Photos doesn't save, or saves but reports an error for, after saying which still it will be.
    var losesConnectionCreatingStillOf: Set<String> = []
    var reportsErrorAfterCreatingStillOf: Set<String> = []
    private var hasMadeStill: Set<String> = []
    var photosWithUnreportedAlbums: Set<String> = []
    var failsToSetDate = false
    var putsStillsLast = false
    var albumsThatIgnoreStills: Set<String> = []
    /// The space that each still takes, if it isn't what Photos reports for its original's image.
    var sizeOfNewStills: Int64?
    /// Changes a still as Photos saves it.
    var alterStill: (inout FakePhoto) -> Void = { _ in }
    /// Runs after a still is saved.
    var afterCreatingStill: (String) -> Void = { _ in }
    var ignoresDeletionOf: Set<String> = []
    var deletionError: (any Error)?
    /// Counts down the times that Hold Still passes each point. It is killed there on reaching zero.
    var crashAfter: [CrashPoint: Int] = [:]
    var onPassing: [CrashPoint: () -> Void] = [:]
    /// Runs while macOS's delete prompt is open.
    var duringDeletion: () async -> Void = {}
    /// Called when Hold Still is killed.
    var onCrash: () -> Void = {}
    let disks = FakeDisks()
    let folderPicker = FakeFolderPicker()
    let journalFolder = FileManager.default.temporaryDirectory.appending(path: "hold-still-tests/\(UUID())/Journal")
    let exportFolder = URL(filePath: realpath(FileManager.default.temporaryDirectory.path, nil).map { String(cString: $0) }!)
        .appending(path: "hold-still-tests/\(UUID())/Export folder")
    private var allAlbums: [Album] = []
    /// By the name of the exported video.
    private var exportSizes: [String: Int64] = [:]

    init() {
        try! FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exportFolder.path)
        for folder in [journalFolder, exportFolder] {
            try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
        }
    }

    /// Never returns if Hold Still is killed at this point.
    private func pass(_ point: CrashPoint) async {
        onPassing[point]?()
        guard let left = crashAfter[point] else { return }
        crashAfter[point] = left - 1
        if left == 1 {
            onCrash()
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        }
    }

    func addAlbum(
        _ id: String,
        title: String? = nil,
        isRegular: Bool = true,
        folder: String? = nil,
        dates: ClosedRange<Date>? = nil,
        photos: [String] = []
    ) {
        members[id] = photos
        allAlbums.append(Album(
            id: id,
            title: title ?? id,
            isRegular: isRegular,
            folder: folder,
            photoCount: photos.count,
            dates: dates
        ))
    }

    func addPhoto(
        _ id: String,
        isLive: Bool = true,
        isEdited: Bool = false,
        effect: LiveEffect = .none,
        isDeletable: Bool = true,
        videoSize: Int64? = 1_000_000,
        imageSize: Int64? = 1_000_000,
        imageData: Data = TestImage.jpeg,
        resources: [PhotoResource] = [.image, .liveVideo],
        details: PhotoDetails? = nil
    ) {
        photos[id] = FakePhoto(
            photo: Photo(id: id, isLive: isLive, isEdited: isEdited, effect: effect, isDeletable: isDeletable),
            details: details ?? .plain(filename: "\(id).jpg"),
            imageData: imageData,
            resources: resources,
            videoData: Data("video of \(id)".utf8),
            videoSize: videoSize,
            imageSize: imageSize
        )
        exportSizes["\(id).MOV"] = (imageSize ?? 0) + (videoSize ?? 0)
    }

    func change(_ id: String, _ body: (inout FakePhoto) -> Void) { body(&photos[id]!) }

    func remove(_ id: String) {
        photos[id] = nil
        members = members.mapValues { $0.filter { $0 != id } }
    }

    func removeFromAlbum(_ albumID: String, photo id: String) { members[albumID]!.removeAll { $0 == id } }

    func requestAccess() async -> PhotosAccess { access }

    func albums() -> [Album] { readable(allAlbums) }

    func photos(inAlbum albumID: String) -> [Photo] {
        readable(members[albumID, default: []].map { photos[$0]!.photo })
    }

    func albums(containingPhoto photoID: String) -> [Album] {
        if photosWithUnreportedAlbums.contains(photoID) { return [] }
        return readable(allAlbums.filter { members[$0.id]!.contains(photoID) })
    }

    func videoSize(ofPhoto photoID: String) -> Int64? { photos[photoID]?.videoSize }

    func imageSize(ofPhoto photoID: String) -> Int64? { photos[photoID]?.imageSize }

    func isVideoDownloaded(ofPhoto photoID: String) async -> Bool? {
        unreadableVideos[photoID] == nil ? !videosOnlyInICloud.contains(photoID) : nil
    }

    func photo(_ photoID: String) -> Photo? { photos[photoID]?.photo }

    func details(ofPhoto photoID: String) -> PhotoDetails? { photos[photoID]?.details }

    func resources(ofPhoto photoID: String) -> [PhotoResource] { photos[photoID]?.resources ?? [] }

    func imageData(ofPhoto photoID: String) async throws -> Data {
        await pass(.readingImage)
        if let error = unreadable[photoID] { throw error }
        if onlyInICloud.contains(photoID) { throw PhotoLibraryError.onlyInICloud }
        guard let photo = photos[photoID] else { throw FakeError() }
        return photo.imageData
    }

    func isImageDownloaded(ofPhoto photoID: String) async -> Bool? {
        unreadable[photoID] == nil ? !onlyInICloud.contains(photoID) : nil
    }

    func downloadImageData(ofPhoto photoID: String) -> AsyncThrowingStream<DownloadEvent, any Error> {
        downloads.append(photoID)
        return AsyncThrowingStream { continuation in
            downloadProgress.forEach { continuation.yield(.progress($0)) }
            if let error = failedDownloads[photoID] {
                continuation.finish(throwing: error)
            } else {
                disks.use(photos[photoID]!.imageSize ?? 0, on: "library")
                continuation.yield(.finished(photos[photoID]!.imageData))
                continuation.finish()
            }
        }
    }

    func videoFilename(ofPhoto photoID: String) -> String? { "\(photoID).MOV" }

    func readVideo(
        ofPhoto photoID: String,
        usingNetwork: Bool,
        receive: @escaping @Sendable (Data) throws -> Void
    ) -> AsyncThrowingStream<Double, any Error> {
        videoReads.append(photoID)
        if usingNetwork {
            videoDownloads.append(photoID)
            disks.use(photos[photoID]?.videoSize ?? 0, on: "library")
        }
        nonisolated(unsafe) let library = self
        nonisolated(unsafe) var isFinished = false
        return AsyncThrowingStream(unfolding: {
            if isFinished { return nil }
            isFinished = true
            try await library.deliverVideo(of: photoID, usingNetwork: usingNetwork, to: receive)
            return 1
        })
    }

    private func deliverVideo(of photoID: String, usingNetwork: Bool, to receive: (Data) throws -> Void) async throws {
        if let error = unreadableVideos[photoID] { throw error }
        if videosOnlyInICloud.contains(photoID), !usingNetwork { throw PhotoLibraryError.onlyInICloud }
        guard let video = photos[photoID]?.videoData else { throw FakeError() }
        try receive(video.prefix(video.count / 2))
        duringVideoRead(photoID)
        await pass(.readingVideo)
        if let error = failedVideoDownloads[photoID], usingNetwork { throw error }
        try receive(video.suffix(from: video.count / 2))
    }

    func createStill(
        ofPhoto originalID: String,
        imageData: Data,
        details: PhotoDetails,
        inAlbums albumIDs: [String],
        willCreate: @escaping (String) throws -> Void
    ) async throws -> String {
        if failsToCreateStillOf.contains(originalID) { throw FakeError() }
        let id = hasMadeStill.insert(originalID).inserted ? "still of \(originalID)" : "second still of \(originalID)"
        await pass(.beforeRecordingStill)
        try willCreate(id)
        await pass(.beforeSavingStill)
        if losesConnectionCreatingStillOf.contains(originalID) { throw FakeError() }
        let size = sizeOfNewStills ?? photos[originalID]!.imageSize
        disks.use(size ?? 0, on: "library")
        addPhoto(id, isLive: false, imageSize: size, imageData: imageData, resources: [.image], details: details)
        alterStill(&photos[id]!)
        for albumID in albumIDs where !albumsThatIgnoreStills.contains(albumID) {
            let position = putsStillsLast ? nil : members[albumID]!.firstIndex(of: originalID)
            members[albumID]!.insert(id, at: position ?? members[albumID]!.count)
        }
        afterCreatingStill(id)
        await pass(.afterSavingStill)
        if reportsErrorAfterCreatingStillOf.contains(originalID) { throw FakeError() }
        return id
    }

    func setDate(_ date: Date, ofPhoto photoID: String) async throws {
        if failsToSetDate { throw FakeError() }
        await pass(.beforeSettingDate)
        photos[photoID]!.details.date = date
        await pass(.afterSettingDate)
    }

    func deletePhotos(_ photoIDs: [String]) async throws {
        deletionRequests.append(photoIDs)
        await duringDeletion()
        if let deletionError { throw deletionError }
        await pass(.beforeDeleting)
        photoIDs.filter { !ignoresDeletionOf.contains($0) }.forEach(remove)
        await pass(.afterDeleting)
    }

    var spaceUsedByExports: Int64 {
        exportedFiles.keys.map { exportSizes[($0 as NSString).lastPathComponent] ?? 0 }.reduce(0, +)
    }

    private func readable<T>(_ items: [T]) -> [T] { access == .full ? items : [] }
}

/// Simulated disks. By default, the library and the export folder share one with plenty of space.
final class FakeDisks: Disks {
    /// The bytes free on each disk. A missing disk's space can't be read.
    var free: [String: Int64] = ["library": 1_000_000_000_000]
    var libraryDisks = ["library"]
    var exportDisk = "library"
    var spaceUsedByExports: () -> Int64 = { 0 }

    func use(_ bytes: Int64, on disk: String) { free[disk]? -= bytes }

    func possibleLibraryDisks() -> [Disk] { libraryDisks.map(disk) }

    func disk(holding folder: URL) -> Disk { disk(exportDisk) }

    func freeSpace(on disk: Disk) -> Int64? {
        free[disk.id].map { $0 - (disk.id == exportDisk ? spaceUsedByExports() : 0) }
    }

    private func disk(_ id: String) -> Disk {
        Disk(id: id, name: "Disk \(id)", folder: FileManager.default.temporaryDirectory)
    }
}

/// Picks the given folders in order, then cancels.
final class FakeFolderPicker: FolderPicker {
    var picks: [URL?] = []

    func pickFolder() async -> URL? { picks.isEmpty ? nil : picks.removeFirst() }
}

extension PhotoDetails {
    static func plain(filename: String) -> PhotoDetails {
        PhotoDetails(
            filename: filename,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            location: Location(latitude: 48.8584, longitude: 2.2945),
            isFavorite: true,
            isHidden: false,
            caption: "Tower",
            keywords: ["paris", "night"],
            rating: 3
        )
    }
}

final class ScriptedTerminal: Terminal {
    private var answers: [String]
    private(set) var output = ""

    init(answers: [String]) { self.answers = answers }

    func write(_ text: String) { output += text }

    func readLine() -> String? { answers.isEmpty ? nil : answers.removeFirst() }
}

/// Runs Hold Still against the fake library, answers its prompts in order, and returns everything the user was shown.
/// Input ends once the answers run out.
func run(_ library: FakePhotoLibrary, batchSize: Int = 50, answers: String...) async -> String {
    let terminal = ScriptedTerminal(answers: answers)
    await engine(library, terminal, batchSize: batchSize).run()
    return terminal.output
}

/// Runs Hold Still until it ends or is killed at a `CrashPoint`. Returns whether it was killed.
func runUntilKilled(_ library: FakePhotoLibrary, batchSize: Int = 50, answers: String...) async throws -> Bool {
    let started = Started(engine: engine(library, ScriptedTerminal(answers: answers), batchSize: batchSize))
    let wasKilled = await withCheckedContinuation { continuation in
        library.onCrash = { continuation.resume(returning: true) }
        Task {
            await started.engine.run()
            continuation.resume(returning: false)
        }
    }
    library.crashAfter = [:]
    // The system releases a killed app's locks, but the suspended run still holds its own.
    let files = FileManager.default
    if wasKilled, files.fileExists(atPath: library.journalFolder.path) {
        let copy = library.journalFolder.deletingLastPathComponent().appending(path: "\(UUID())")
        try files.copyItem(at: library.journalFolder, to: copy)
        try files.removeItem(at: library.journalFolder)
        try files.moveItem(at: copy, to: library.journalFolder)
    }
    return wasKilled
}

private struct Started: @unchecked Sendable {
    let engine: RunEngine
}

private func engine(_ library: FakePhotoLibrary, _ terminal: ScriptedTerminal, batchSize: Int) -> RunEngine {
    library.disks.spaceUsedByExports = { [unowned library] in library.spaceUsedByExports }
    return RunEngine(
        library: library, terminal: terminal, disks: library.disks, folderPicker: library.folderPicker,
        journalFolder: library.journalFolder, batchSize: batchSize
    )
}
