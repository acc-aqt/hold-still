import Foundation

struct SelectedPhoto {
    let id: Photo.ID
    /// A selected album that the photo was found in.
    let albumID: Album.ID
}

enum ConversionFailure: Error {
    case originalUnreadable(String)
    case offline
    case downloadFailed(String)
    case albumsUnreadable
    case stillNotCreated(String)
    case notVerified(VerificationProblem)
}

struct PhotoName {
    let filename: String?
    let date: Date?
}

struct FailedPhoto {
    let name: PhotoName
    let failure: ConversionFailure
    /// The library may now hold both the original and a new still.
    let hasStill: Bool
}

enum DeletionProblem {
    case cancelled
    case failed(String)
    /// Photos reported success, but originals remain.
    case incomplete
}

struct Summary {
    var converted = 0
    var skipped: [SkipReason: Int] = [:]
    var failed: [FailedPhoto] = []
    var awaitingDeletion: [PhotoName] = []
    var notStarted = 0
    var reorderedAlbums: [Album] = []
    var deletionProblem: DeletionProblem?
}

struct Conversion {
    private let library: any PhotoLibrary
    private let interface: CommandLineInterface
    private let reader: ImageReader
    private let verifier: Verifier
    private var summary = Summary()

    init(library: any PhotoLibrary, interface: CommandLineInterface) {
        self.library = library
        self.interface = interface
        reader = ImageReader(library: library, interface: interface)
        verifier = Verifier(library: library, reader: reader)
    }

    private struct Pair {
        let originalID: Photo.ID
        let stillID: Photo.ID
        let name: PhotoName
        /// The original's image data, if it had to be downloaded.
        let downloadedData: Data?
    }

    /// Stops after the first batch whose originals couldn't be deleted, so that no more stills pile up.
    mutating func run(_ photos: [SelectedPhoto], batchSize: Int) async -> Summary {
        for start in stride(from: 0, to: photos.count, by: batchSize) {
            let end = min(start + batchSize, photos.count)
            var pairs: [Pair] = []
            for position in start..<end {
                if let pair = await convert(photos[position], position: position + 1, total: photos.count) {
                    pairs.append(pair)
                }
            }
            reportLostOrder(of: pairs)
            await deleteOriginals(of: pairs)
            if summary.deletionProblem != nil {
                summary.notStarted = photos.count - end
                break
            }
        }
        return summary
    }

    private mutating func convert(_ photo: SelectedPhoto, position: Int, total: Int) async -> Pair? {
        let details = library.details(ofPhoto: photo.id)
        let name = PhotoName(filename: details?.filename, date: details?.date)
        interface.showConverting(name, position: position, total: total)

        guard let details, let current = library.photo(photo.id), current.isLive else {
            fail(name, .notVerified(.originalChanged), hasStill: false)
            return nil
        }
        if let reason = skipReason(for: current) {
            summary.skipped[reason, default: 0] += 1
            return nil
        }
        let albumIDs = verifier.regularAlbumIDs(of: photo.id)
        guard albumIDs.contains(photo.albumID) else {
            fail(name, .albumsUnreadable, hasStill: false)
            return nil
        }
        guard let image = await image(of: photo, name: name) else { return nil }
        let downloadedData = image.wasDownloaded ? image.data : nil

        let stillID: Photo.ID
        do {
            stillID = try await library.createStill(
                ofPhoto: photo.id, imageData: image.data, details: details, inAlbums: albumIDs.sorted()
            )
        } catch {
            fail(name, .stillNotCreated(error.localizedDescription), hasStill: false)
            return nil
        }
        await matchDate(ofStill: stillID, to: details)
        if let problem = await verifier.problem(
            withStill: stillID, ofOriginal: photo.id, downloadedData: downloadedData
        ) {
            fail(name, .notVerified(problem), hasStill: true)
            return nil
        }
        return Pair(originalID: photo.id, stillID: stillID, name: name, downloadedData: downloadedData)
    }

    private func skipReason(for photo: Photo) -> SkipReason? {
        if let reason = SkipReason(for: photo) {
            return reason
        }
        if !photo.isDeletable {
            return .notDeletable
        }
        let resources = library.resources(ofPhoto: photo.id)
        let isPlain = resources == [.image, .liveVideo] || resources == [.liveVideo, .image]
        return isPlain ? nil : .unsupported
    }

    private mutating func image(of photo: SelectedPhoto, name: PhotoName) async -> ReadImage? {
        do {
            let image = try await reader.read(photo.id)
            if Picture.canCompare(image.data) {
                return image
            }
            summary.skipped[.unsupported, default: 0] += 1
        } catch {
            fail(name, error, hasStill: false)
        }
        return nil
    }

    /// Photos reads the date from the image data, which misses a date the user changed in Photos.
    /// If changing it fails, verification finds the difference.
    private func matchDate(ofStill stillID: Photo.ID, to wanted: PhotoDetails) async {
        guard let date = wanted.date, let found = library.details(ofPhoto: stillID),
              !MetadataField.date.matches(found, wanted)
        else { return }
        try? await library.setDate(date, ofPhoto: stillID)
    }

    private mutating func reportLostOrder(of pairs: [Pair]) {
        var pairsByAlbum: [Album.ID: [Pair]] = [:]
        var albums: [Album.ID: Album] = [:]
        for pair in pairs {
            for album in library.albums(containingPhoto: pair.originalID) where album.isRegular {
                pairsByAlbum[album.id, default: []].append(pair)
                albums[album.id] = album
            }
        }
        for (albumID, pairs) in pairsByAlbum {
            let ids = library.photos(inAlbum: albumID).map(\.id)
            let positions = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let isKept = pairs.allSatisfy { pair in
                guard let original = positions[pair.originalID], let still = positions[pair.stillID] else { return false }
                return abs(original - still) == 1
            }
            if !isKept, let album = albums[albumID], !summary.reorderedAlbums.contains(where: { $0.id == albumID }) {
                summary.reorderedAlbums.append(album)
            }
        }
    }

    private mutating func deleteOriginals(of pairs: [Pair]) async {
        guard !pairs.isEmpty else { return }
        interface.showCheckingBeforeDeletion(pairs.count)
        var verified: [Pair] = []
        for pair in pairs {
            if let problem = await verifier.problem(
                withStill: pair.stillID, ofOriginal: pair.originalID, downloadedData: pair.downloadedData
            ) {
                fail(pair.name, .notVerified(problem), hasStill: true)
            } else {
                verified.append(pair)
            }
        }
        guard !verified.isEmpty else { return }

        interface.showAskingToDelete(verified.count)
        var problem: DeletionProblem?
        do {
            try await library.deletePhotos(verified.map(\.originalID))
        } catch PhotoLibraryError.cancelled {
            problem = .cancelled
        } catch {
            problem = .failed(error.localizedDescription)
        }
        let remaining = verified.filter { !isReplaced($0) }
        summary.converted += verified.count - remaining.count
        summary.awaitingDeletion += remaining.map(\.name)
        if !remaining.isEmpty {
            summary.deletionProblem = problem ?? .incomplete
        }
    }

    /// Requires seeing the still, because nothing can be seen if access to Photos was lost meanwhile.
    private func isReplaced(_ pair: Pair) -> Bool {
        library.photo(pair.originalID) == nil && library.photo(pair.stillID) != nil
    }

    private mutating func fail(_ name: PhotoName, _ failure: ConversionFailure, hasStill: Bool) {
        summary.failed.append(FailedPhoto(name: name, failure: failure, hasStill: hasStill))
    }
}
