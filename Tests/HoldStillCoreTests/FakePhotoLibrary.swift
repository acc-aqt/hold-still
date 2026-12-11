import Foundation
import HoldStillCore

final class FakePhotoLibrary: PhotoLibrary {
    var access = PhotosAccess.full
    private var allAlbums: [Album] = []
    private var photosByID: [String: Photo] = [:]
    private var videoSizes: [String: Int64] = [:]
    private var members: [String: [String]] = [:]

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
        videoSize: Int64? = 1_000_000
    ) {
        photosByID[id] = Photo(id: id, isLive: isLive, isEdited: isEdited, effect: effect)
        videoSizes[id] = videoSize
    }

    func requestAccess() async -> PhotosAccess { access }

    func albums() -> [Album] { readable(allAlbums) }

    func photos(inAlbum albumID: String) -> [Photo] {
        readable(members[albumID, default: []].map { photosByID[$0]! })
    }

    func albums(containingPhoto photoID: String) -> [Album] {
        readable(allAlbums.filter { members[$0.id]!.contains(photoID) })
    }

    func videoSize(ofPhoto photoID: String) -> Int64? { videoSizes[photoID] }

    private func readable<T>(_ items: [T]) -> [T] { access == .full ? items : [] }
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
func run(_ library: FakePhotoLibrary, answers: String...) async -> String {
    let terminal = ScriptedTerminal(answers: answers)
    await RunEngine(library: library, terminal: terminal).run()
    return terminal.output
}
