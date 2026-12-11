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
    case exportFailed(String)
    case exportNotVerified
    case stillNotCreated(String)
    case notVerified(VerificationProblem)
    /// Hold Still made a still earlier, but it's gone and the user didn't want another.
    case stillGone
    case notRecorded
}

struct PhotoName {
    let filename: String?
    let date: Date?

    init(_ details: PhotoDetails?) {
        filename = details?.filename
        date = details?.date
    }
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
    /// Hold Still's progress couldn't be saved.
    case notRecorded(String)
}

struct Summary {
    var converted = 0
    var skipped: [SkipReason: Int] = [:]
    var failed: [FailedPhoto] = []
    /// Originals with stills that this run tried to delete, or was about to.
    var awaitingDeletion: [PhotoName] = []
    /// Originals with stills from earlier runs that this run didn't get to.
    var notReached: [PhotoName] = []
    var notStarted = 0
    /// Converted photos that freed no space, because Photos put the video back on their stills.
    var stillsWithVideo: [PhotoName] = []
    var reorderedAlbums: [Album] = []
    var deletionProblem: DeletionProblem?
    /// The folder that originals were exported to.
    var exportFolder: URL?
    var isExportFolderLost = false
    /// The disks that were too full to convert every photo.
    var shortages: [DiskShortage] = []
}

struct Conversion {
    private let library: any PhotoLibrary
    private let interface: CommandLineInterface
    private let journal: Journal
    private let remakingStillsOf: Set<Photo.ID>
    private let exporter: Exporter?
    private let space: SpaceGuard
    private let reader: ImageReader
    private let verifier: Verifier
    private var summary = Summary()
    private var convertedStills: [(id: Photo.ID, name: PhotoName)] = []

    /// `remakingStillsOf` names the originals that the user wants another still of, because the earlier one is gone.
    /// Without an `exporter`, originals are deleted without an export.
    init(
        library: any PhotoLibrary,
        interface: CommandLineInterface,
        journal: Journal,
        remakingStillsOf: Set<Photo.ID>,
        exporter: Exporter?,
        space: SpaceGuard
    ) {
        self.library = library
        self.interface = interface
        self.journal = journal
        self.remakingStillsOf = remakingStillsOf
        self.exporter = exporter
        self.space = space
        reader = ImageReader(library: library, interface: interface)
        verifier = Verifier(library: library, reader: reader)
    }

    private struct Original {
        let id: Photo.ID
        let name: PhotoName
        let details: PhotoDetails
        let albumIDs: Set<Album.ID>
        let existingStillID: Photo.ID?
    }

    private struct Pair {
        let originalID: Photo.ID
        let stillID: Photo.ID
        let name: PhotoName
        /// The original's image data, if it had to be downloaded.
        let downloadedData: Data?
    }

    mutating func run(_ photos: [SelectedPhoto], needs: [Photo.ID: SpaceNeed], batchSize: Int) async -> Summary {
        await convertInBatches(photos, needs: needs, batchSize: batchSize)
        summary.stillsWithVideo = convertedStills
            .filter { library.resources(ofPhoto: $0.id).contains(.liveVideo) }
            .map(\.name)
        return summary
    }

    /// Stops after the first batch whose originals couldn't be deleted, so that no more stills pile up,
    /// and as soon as progress can't be saved or the export folder is gone.
    /// Each batch holds only as many photos as `needs` says will fit. A photo that turns out not to fit after all
    /// is left for another run.
    private mutating func convertInBatches(
        _ photos: [SelectedPhoto],
        needs: [Photo.ID: SpaceNeed],
        batchSize: Int
    ) async {
        var pending = photos
        var shortDisks: Set<DiskRole> = []
        while !pending.isEmpty, summary.deletionProblem == nil, !isExportFolderLost() {
            let (batch, short) = space.fitting(pending, needs: needs, limit: batchSize)
            if batch.isEmpty {
                shortDisks.formUnion(short)
                break
            }
            var pairs: [Pair] = []
            for photo in batch {
                if isExportFolderLost() { break }
                pending.removeAll { $0.id == photo.id }
                do {
                    try space.check(await space.need(for: photo.id))
                    let position = photos.count - pending.count
                    if let pair = try await convert(photo, position: position, total: photos.count) {
                        pairs.append(pair)
                    }
                } catch let error as ShortOfSpace {
                    shortDisks.formUnion(error.roles)
                    leaveForAnotherRun([photo])
                } catch {
                    let name = PhotoName(library.details(ofPhoto: photo.id))
                    fail(name, .notRecorded, hasStill: existingStill(of: photo.id) != nil)
                    summary.awaitingDeletion += pairs.map(\.name)
                    summary.deletionProblem = .notRecorded(error.localizedDescription)
                    leaveForAnotherRun(pending)
                    return
                }
            }
            reportLostOrder(of: pairs)
            await deleteOriginals(of: pairs)
        }
        leaveForAnotherRun(pending)
        summary.shortages = space.describe(shortDisks)
    }

    private mutating func leaveForAnotherRun(_ photos: [SelectedPhoto]) {
        for photo in photos {
            if existingStill(of: photo.id) != nil, library.photo(photo.id) != nil {
                summary.notReached.append(PhotoName(library.details(ofPhoto: photo.id)))
            } else {
                summary.notStarted += 1
            }
        }
    }

    private mutating func isExportFolderLost() -> Bool {
        if let exporter, !exporter.folder.isAvailable {
            summary.isExportFolderLost = true
        }
        return summary.isExportFolderLost
    }

    private mutating func convert(_ photo: SelectedPhoto, position: Int, total: Int) async throws -> Pair? {
        let details = library.details(ofPhoto: photo.id)
        interface.showConverting(PhotoName(details), position: position, total: total)

        guard let original = checkOriginal(photo, details),
              let image = await readImage(of: original),
              try await exportIfRequired(original, imageData: image.data),
              let stillID = try await findOrCreateStill(of: original, imageData: image.data)
        else { return nil }
        return try await verify(stillID, of: original, image)
    }

    private mutating func checkOriginal(_ photo: SelectedPhoto, _ details: PhotoDetails?) -> Original? {
        let name = PhotoName(details)
        let stillID = existingStill(of: photo.id)
        guard let details, let current = library.photo(photo.id), current.isLive else {
            fail(name, .notVerified(.originalChanged), hasStill: stillID != nil)
            return nil
        }
        if let reason = SkipReason(for: current, in: library) {
            summary.skipped[reason, default: 0] += 1
            return nil
        }
        let albumIDs = verifier.regularAlbumIDs(of: photo.id)
        guard albumIDs.contains(photo.albumID) else {
            fail(name, .albumsUnreadable, hasStill: stillID != nil)
            return nil
        }
        if stillID == nil, journal.entry(for: photo.id)?.stillID != nil, !remakingStillsOf.contains(photo.id) {
            fail(name, .stillGone, hasStill: false)
            return nil
        }
        return Original(id: photo.id, name: name, details: details, albumIDs: albumIDs, existingStillID: stillID)
    }

    private mutating func readImage(of original: Original) async -> ReadImage? {
        do {
            let image = try await reader.read(original.id)
            if Picture.canCompare(image.data) {
                return image
            }
            summary.skipped[.unsupported, default: 0] += 1
        } catch {
            fail(original.name, error, hasStill: existingStill(of: original.id) != nil)
        }
        return nil
    }

    /// Returns false if the original must be kept because its export failed.
    private mutating func exportIfRequired(_ original: Original, imageData: Data) async throws -> Bool {
        guard let exporter else { return true }
        do {
            if !(await exporter.hasVerifiedExport(original.id)) {
                try space.check(await needForExport(of: original, imageData: imageData))
                try await exporter.export(original.id, filename: original.details.filename, imageData: imageData)
            }
        } catch let error as ConversionFailure {
            fail(original.name, error, hasStill: original.existingStillID != nil)
            return false
        }
        summary.exportFolder = exporter.folder.url
        return true
    }

    /// Includes the still that's made after the export.
    private func needForExport(of original: Original, imageData: Data) async -> SpaceNeed {
        let need = await space.needForExport(of: original.id, imageData: imageData)
        if original.existingStillID != nil { return need }
        return need + space.needForStill(of: original.id, imageData: imageData)
    }

    private mutating func findOrCreateStill(of original: Original, imageData: Data) async throws -> Photo.ID? {
        if let existing = original.existingStillID { return existing }
        try space.check(space.needForStill(of: original.id, imageData: imageData))
        return try await createStill(of: original, imageData: imageData)
    }

    private mutating func createStill(of original: Original, imageData: Data) async throws -> Photo.ID? {
        if exporter == nil {
            try journal.record(.planned, original.id)
        }
        do {
            return try await library.createStill(
                ofPhoto: original.id, imageData: Picture.fileForStill(from: imageData), details: original.details,
                inAlbums: original.albumIDs.sorted()
            ) { [journal] stillID in
                try journal.record(.stillCreated, original.id, stillID: stillID)
            }
        } catch let error as JournalError {
            throw error
        } catch {
            let hasStill = existingStill(of: original.id) != nil
            fail(original.name, .stillNotCreated(error.localizedDescription), hasStill: hasStill)
            return nil
        }
    }

    private mutating func verify(_ stillID: Photo.ID, of original: Original, _ image: ReadImage) async throws -> Pair? {
        // After that, a different date means that the user changed it.
        if journal.entry(for: original.id)?.state == .stillCreated {
            await matchDate(ofStill: stillID, to: original.details)
        }
        let downloadedData = image.wasDownloaded ? image.data : nil
        if let problem = await verifier.problem(
            withStill: stillID, ofOriginal: original.id, downloadedData: downloadedData
        ) {
            fail(original.name, .notVerified(problem), hasStill: true)
            return nil
        }
        try journal.record(.verified, original.id)
        return Pair(originalID: original.id, stillID: stillID, name: original.name, downloadedData: downloadedData)
    }

    private func existingStill(of originalID: Photo.ID) -> Photo.ID? {
        journal.existingStill(of: originalID, in: library)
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
        interface.showCheckingBeforeDeletion(pairs.count, withExports: exporter != nil)
        var verified: [Pair] = []
        for pair in pairs {
            if isReplaced(pair) {
                // A delete prompt left open by an earlier run can still be confirmed.
                recordDeletion(of: [pair])
            } else if let problem = await verifier.problem(
                withStill: pair.stillID, ofOriginal: pair.originalID, downloadedData: pair.downloadedData
            ) {
                fail(pair.name, .notVerified(problem), hasStill: true)
            } else {
                verified.append(pair)
            }
        }
        if case .notRecorded = summary.deletionProblem {
            summary.awaitingDeletion += verified.map(\.name)
            return
        }
        if let exporter {
            verified = await pairsWithExports(verified, exporter)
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
        summary.awaitingDeletion += remaining.map(\.name)
        if !remaining.isEmpty {
            summary.deletionProblem = problem ?? .incomplete
        }
        recordDeletion(of: verified.filter(isReplaced))
    }

    private mutating func pairsWithExports(_ pairs: [Pair], _ exporter: Exporter) async -> [Pair] {
        var exported: [Pair] = []
        for pair in pairs {
            if await exporter.hasVerifiedExport(pair.originalID) {
                exported.append(pair)
            } else {
                fail(pair.name, .exportNotVerified, hasStill: true)
            }
        }
        if exporter.folder.isAvailable { return exported }
        summary.isExportFolderLost = true
        exported.forEach { fail($0.name, .exportNotVerified, hasStill: true) }
        return []
    }

    private mutating func recordDeletion(of pairs: [Pair]) {
        convertedStills += pairs.map { ($0.stillID, $0.name) }
        summary.converted += pairs.count
        do {
            try pairs.forEach { try journal.record(.originalDeleted, $0.originalID) }
        } catch {
            summary.deletionProblem = .notRecorded(error.localizedDescription)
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
