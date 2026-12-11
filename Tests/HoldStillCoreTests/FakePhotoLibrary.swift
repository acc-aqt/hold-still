import Foundation
import HoldStillCore

struct FakePhoto {
    var photo: Photo
    var details: PhotoDetails
    var imageData: Data
    var resources: [PhotoResource]
    var videoSize: Int64?
}

struct FakeError: Error {}

final class FakePhotoLibrary: PhotoLibrary {
    var access = PhotosAccess.full
    /// The photos in the library, by identifier. A still is identified as "still of" its original.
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
    var failsToCreateStillOf: Set<String> = []
    var photosWithUnreportedAlbums: Set<String> = []
    var failsToSetDate = false
    var putsStillsLast = false
    var albumsThatIgnoreStills: Set<String> = []
    /// Changes a still as Photos saves it.
    var alterStill: (inout FakePhoto) -> Void = { _ in }
    /// Runs after a still is saved.
    var afterCreatingStill: (String) -> Void = { _ in }
    var ignoresDeletionOf: Set<String> = []
    var deletionError: (any Error)?
    private var allAlbums: [Album] = []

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
        imageData: Data = TestImage.jpeg,
        resources: [PhotoResource] = [.image, .liveVideo],
        details: PhotoDetails? = nil
    ) {
        photos[id] = FakePhoto(
            photo: Photo(id: id, isLive: isLive, isEdited: isEdited, effect: effect, isDeletable: isDeletable),
            details: details ?? .plain(filename: "\(id).jpg"),
            imageData: imageData,
            resources: resources,
            videoSize: videoSize
        )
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

    func photo(_ photoID: String) -> Photo? { photos[photoID]?.photo }

    func details(ofPhoto photoID: String) -> PhotoDetails? { photos[photoID]?.details }

    func resources(ofPhoto photoID: String) -> [PhotoResource] { photos[photoID]?.resources ?? [] }

    func imageData(ofPhoto photoID: String) async throws -> Data {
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
                continuation.yield(.finished(photos[photoID]!.imageData))
                continuation.finish()
            }
        }
    }

    func createStill(
        ofPhoto originalID: String,
        imageData: Data,
        details: PhotoDetails,
        inAlbums albumIDs: [String]
    ) async throws -> String {
        if failsToCreateStillOf.contains(originalID) { throw FakeError() }
        let id = "still of \(originalID)"
        addPhoto(id, isLive: false, imageData: imageData, resources: [.image], details: details)
        alterStill(&photos[id]!)
        for albumID in albumIDs where !albumsThatIgnoreStills.contains(albumID) {
            let position = putsStillsLast ? nil : members[albumID]!.firstIndex(of: originalID)
            members[albumID]!.insert(id, at: position ?? members[albumID]!.count)
        }
        afterCreatingStill(id)
        return id
    }

    func setDate(_ date: Date, ofPhoto photoID: String) async throws {
        if failsToSetDate { throw FakeError() }
        photos[photoID]!.details.date = date
    }

    func deletePhotos(_ photoIDs: [String]) async throws {
        deletionRequests.append(photoIDs)
        if let deletionError { throw deletionError }
        photoIDs.filter { !ignoresDeletionOf.contains($0) }.forEach(remove)
    }

    private func readable<T>(_ items: [T]) -> [T] { access == .full ? items : [] }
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
    await RunEngine(library: library, terminal: terminal, batchSize: batchSize).run()
    return terminal.output
}
