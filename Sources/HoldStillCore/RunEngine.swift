import Foundation

public struct RunEngine {
    private let library: any PhotoLibrary
    private let interface: CommandLineInterface
    private let disks: any Disks
    private let journalFolder: URL
    private let batchSize: Int

    /// Each batch of originals is deleted with one prompt from macOS.
    public init(
        library: any PhotoLibrary,
        terminal: any Terminal,
        disks: any Disks,
        folderPicker: any FolderPicker,
        journalFolder: URL,
        batchSize: Int = 50
    ) {
        self.library = library
        self.disks = disks
        self.journalFolder = journalFolder
        self.batchSize = batchSize
        interface = CommandLineInterface(terminal: terminal, folderPicker: folderPicker)
    }

    public func run() async {
        interface.show(await runToEnd())
    }

    private func runToEnd() async -> Ending {
        switch await library.requestAccess() {
        case .denied: return .accessDenied
        case .limited: return .accessLimited
        case .restricted: return .accessRestricted
        case .full: break
        }

        let journal: Journal
        let earlier: EarlierRuns
        do {
            journal = try Journal(folder: journalFolder)
            earlier = try reviewEarlierRuns(journal)
        } catch {
            return .journalUnusable(error.localizedDescription)
        }
        interface.show(earlier)

        let albums = library.albums().filter(\.isRegular)
        if albums.isEmpty {
            return .noAlbums
        }

        switch interface.chooseAlbums(from: albums) {
        case .cancelled: return .cancelled
        case .nothing: return .nothingSelected
        case .selected(let selected): return await replacePhotos(in: selected, journal)
        }
    }

    private struct Choices {
        let exporter: Exporter?
        let libraryDisk: Disk
        let remakingStillsOf: Set<Photo.ID>
    }

    private func replacePhotos(in selected: [Album], _ journal: Journal) async -> Ending {
        interface.showReadingPhotos()
        let preview = await makePreview(of: selected, journal)
        interface.show(preview)
        if preview.photosToConvert.isEmpty {
            return .nothingEligible
        }
        interface.showWarnings()
        guard interface.confirm(), let choices = await askForChoices(preview.photosToConvert, journal) else {
            return .cancelled
        }
        return await convert(preview, choices, journal)
    }

    /// Returns nil if the user cancels.
    private func askForChoices(_ photos: [SelectedPhoto], _ journal: Journal) async -> Choices? {
        let exporter: Exporter?
        switch await interface.askWhetherToExport() {
        case .notNeeded: exporter = nil
        case .to(let folder):
            exporter = Exporter(folder: folder, library: library, interface: interface, journal: journal)
        case .cancelled: return nil
        }
        guard let libraryDisk = chooseLibraryDisk() else { return nil }
        let lost = photosWithLostStills(photos, journal)
        let mayRemake = !lost.isEmpty && interface.confirmRemakingStills(of: lost.map(name))
        return Choices(exporter: exporter, libraryDisk: libraryDisk, remakingStillsOf: mayRemake ? Set(lost) : [])
    }

    private func convert(_ preview: Preview, _ choices: Choices, _ journal: Journal) async -> Ending {
        let photos = preview.photosToConvert
        let space = makeSpaceGuard(choices, journal)
        interface.showCheckingSpace()
        let needs = await needs(of: photos, space)
        let (fitting, short) = space.fitting(photos, needs: needs, limit: photos.count)
        if fitting.isEmpty {
            return .notEnoughSpace(space.describe(short))
        }
        if fitting.count < photos.count {
            interface.showSpaceForOnly(fitting.count, of: photos.count)
        }

        var conversion = Conversion(
            library: library,
            interface: interface,
            journal: journal,
            remakingStillsOf: choices.remakingStillsOf,
            exporter: choices.exporter,
            space: space
        )
        var summary = await conversion.run(photos, needs: needs, batchSize: batchSize)
        for (reason, skipped) in preview.skipped {
            summary.skipped[reason, default: 0] += skipped.photoCount
        }
        return .finished(summary)
    }

    private func makeSpaceGuard(_ choices: Choices, _ journal: Journal) -> SpaceGuard {
        SpaceGuard(
            library: library,
            journal: journal,
            exporter: choices.exporter,
            disks: disks,
            libraryDisk: choices.libraryDisk,
            exportDisk: choices.exporter.map { disks.disk(holding: $0.folder.url) }
        )
    }

    private func needs(of photos: [SelectedPhoto], _ space: SpaceGuard) async -> [Photo.ID: SpaceNeed] {
        var needs: [Photo.ID: SpaceNeed] = [:]
        for photo in photos {
            needs[photo.id] = await space.need(for: photo.id)
        }
        return needs
    }

    private func chooseLibraryDisk() -> Disk? {
        let possible = disks.possibleLibraryDisks()
        return possible.count == 1 ? possible[0] : interface.chooseLibraryDisk(from: possible)
    }

    /// Finds what the user, or a deletion that was confirmed late, did to unfinished photos since the last run.
    private func reviewEarlierRuns(_ journal: Journal) throws -> EarlierRuns {
        var earlier = EarlierRuns()
        for entry in journal.all where entry.state != .originalDeleted {
            guard let stillID = entry.stillID else { continue }
            let stillExists = journal.existingStill(of: entry.originalID, in: library) != nil
            switch library.photo(entry.originalID) {
            case nil where stillExists:
                try journal.record(.originalDeleted, entry.originalID)
                earlier.replaced.append(name(of: stillID))
            case nil where entry.state != .bothMissing:
                try journal.record(.bothMissing, entry.originalID)
                earlier.bothMissing += 1
            case let original? where stillExists && (!original.isLive || SkipReason(for: original) != nil):
                earlier.changed.append(name(of: entry.originalID))
            default:
                break
            }
        }
        return earlier
    }

    private func photosWithLostStills(_ photos: [SelectedPhoto], _ journal: Journal) -> [Photo.ID] {
        photos.map(\.id).filter { originalID in
            journal.entry(for: originalID)?.stillID != nil && journal.existingStill(of: originalID, in: library) == nil
        }
    }

    private func name(of photoID: Photo.ID) -> PhotoName {
        PhotoName(library.details(ofPhoto: photoID))
    }

    private func makePreview(of selected: [Album], _ journal: Journal) async -> Preview {
        let selectedIDs = Set(selected.map(\.id))
        var preview = Preview()
        for (photo, albumID) in livePhotos(in: selected) {
            let size = library.videoSize(ofPhoto: photo.id)
            if let reason = SkipReason(for: photo, in: library) {
                preview.skipped[reason, default: SpaceEstimate()].add(size)
                continue
            }
            let entry = journal.entry(for: photo.id)
            if entry?.state == .originalDeleted {
                preview.skipped[.recovered, default: SpaceEstimate()].add(size)
                continue
            }
            if journal.existingStill(of: photo.id, in: library) != nil {
                preview.alreadyHaveStills += 1
            }
            preview.photosToConvert.append(SelectedPhoto(id: photo.id, albumID: albumID))
            preview.eligible.add(size)
            preview.downloads.add(isDownloaded: await library.isImageDownloaded(ofPhoto: photo.id))
            let isInOtherAlbum = library.albums(containingPhoto: photo.id)
                .contains { $0.isRegular && !selectedIDs.contains($0.id) }
            if isInOtherAlbum {
                preview.alsoInOtherAlbums += 1
            }
        }
        return preview
    }

    private func livePhotos(in albums: [Album]) -> [(Photo, Album.ID)] {
        var seen: Set<Photo.ID> = []
        return albums
            .flatMap { album in library.photos(inAlbum: album.id).map { ($0, album.id) } }
            .filter { photo, _ in photo.isLive && seen.insert(photo.id).inserted }
    }
}
