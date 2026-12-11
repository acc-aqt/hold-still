public struct RunEngine {
    private let library: any PhotoLibrary
    private let interface: CommandLineInterface
    private let batchSize: Int

    /// Each batch of originals is deleted with one prompt from macOS.
    public init(library: any PhotoLibrary, terminal: any Terminal, batchSize: Int = 50) {
        self.library = library
        self.batchSize = batchSize
        interface = CommandLineInterface(terminal: terminal)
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

        let albums = library.albums().filter(\.isRegular)
        if albums.isEmpty {
            return .noAlbums
        }

        switch interface.chooseAlbums(from: albums) {
        case .cancelled: return .cancelled
        case .nothing: return .nothingSelected
        case .selected(let selected): return await replacePhotos(in: selected)
        }
    }

    private func replacePhotos(in selected: [Album]) async -> Ending {
        interface.showReadingPhotos()
        let preview = await makePreview(of: selected)
        interface.show(preview)
        if preview.photosToConvert.isEmpty {
            return .nothingEligible
        }
        interface.showWarnings()
        guard interface.confirm() else { return .cancelled }
        guard interface.confirmUnderICloudLimit() else { return .iCloudLimitNotConfirmed }

        var conversion = Conversion(library: library, interface: interface)
        var summary = await conversion.run(preview.photosToConvert, batchSize: batchSize)
        for (reason, skipped) in preview.skipped {
            summary.skipped[reason, default: 0] += skipped.photoCount
        }
        return .finished(summary)
    }

    private func makePreview(of selected: [Album]) async -> Preview {
        let selectedIDs = Set(selected.map(\.id))
        var preview = Preview()
        for (photo, albumID) in livePhotos(in: selected) {
            let size = library.videoSize(ofPhoto: photo.id)
            if let reason = SkipReason(for: photo) {
                preview.skipped[reason, default: SpaceEstimate()].add(size)
                continue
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
