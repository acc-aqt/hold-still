public struct RunEngine {
    private let library: any PhotoLibrary
    private let interface: CommandLineInterface

    public init(library: any PhotoLibrary, terminal: any Terminal) {
        self.library = library
        interface = CommandLineInterface(terminal: terminal)
    }

    public func run() async {
        interface.show(await preview())
    }

    private func preview() async -> Ending {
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
        case .selected(let selected): return preview(selected)
        }
    }

    private func preview(_ selected: [Album]) -> Ending {
        interface.showReadingPhotos()
        let preview = makePreview(of: selected)
        interface.show(preview)
        if preview.eligible.photoCount == 0 {
            return .nothingEligible
        }
        interface.showWarnings()
        return interface.confirm() ? .previewOnly : .cancelled
    }

    private func makePreview(of selected: [Album]) -> Preview {
        let selectedIDs = Set(selected.map(\.id))
        var preview = Preview()
        for photo in livePhotos(in: selected) {
            let size = library.videoSize(ofPhoto: photo.id)
            if let reason = SkipReason(for: photo) {
                preview.skipped[reason, default: SpaceEstimate()].add(size)
                continue
            }
            preview.eligible.add(size)
            let isInOtherAlbum = library.albums(containingPhoto: photo.id)
                .contains { $0.isRegular && !selectedIDs.contains($0.id) }
            if isInOtherAlbum {
                preview.alsoInOtherAlbums += 1
            }
        }
        return preview
    }

    private func livePhotos(in albums: [Album]) -> [Photo] {
        var seen: Set<Photo.ID> = []
        return albums
            .flatMap { library.photos(inAlbum: $0.id) }
            .filter { $0.isLive && seen.insert($0.id).inserted }
    }
}
