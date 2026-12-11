import Foundation

enum VerificationProblem: Error, Equatable {
    case originalChanged
    case originalUnreadable
    case stillMissing
    case stillNotPlain
    case stillUnreadable
    case pictureDiffers
    case metadataDiffers([MetadataField])
    case albumsMissing
}

enum MetadataField: CaseIterable {
    case filename
    case date
    case location
    case favorite
    case hidden
    case caption
    case keywords
    case rating
}

/// Decides whether an original may be deleted. Everything is read again from Photos,
/// and anything missing or unreadable is a problem.
struct Verifier {
    let library: any PhotoLibrary
    let reader: ImageReader

    /// `downloadedData` is the original's unmodified image data from earlier in the run, which Photos never changes.
    /// It's used only if Photos hasn't kept that data on this Mac. The still is always read again.
    func problem(
        withStill stillID: Photo.ID,
        ofOriginal originalID: Photo.ID,
        downloadedData: Data? = nil
    ) async -> VerificationProblem? {
        guard let original = library.photo(originalID), original.isLive, original.isDeletable,
              SkipReason(for: original) == nil,
              let wanted = library.details(ofPhoto: originalID)
        else { return .originalChanged }
        guard let still = library.photo(stillID), let found = library.details(ofPhoto: stillID)
        else { return .stillMissing }
        guard !still.isLive, SkipReason(for: still) == nil, library.resources(ofPhoto: stillID) == [.image]
        else { return .stillNotPlain }

        let differences = MetadataField.allCases.filter { !$0.matches(found, wanted) }
        if !differences.isEmpty {
            return .metadataDiffers(differences)
        }
        if !regularAlbumIDs(of: originalID).isSubset(of: regularAlbumIDs(of: stillID)) {
            return .albumsMissing
        }
        guard let originalImage = try? await reader.read(originalID, downloadedEarlier: downloadedData)
        else { return .originalUnreadable }
        guard let stillImage = try? await reader.read(stillID) else { return .stillUnreadable }
        return Picture.isSame(originalImage.data, stillImage.data) ? nil : .pictureDiffers
    }

    func regularAlbumIDs(of photoID: Photo.ID) -> Set<Album.ID> {
        Set(library.albums(containingPhoto: photoID).filter(\.isRegular).map(\.id))
    }
}

extension MetadataField {
    func matches(_ a: PhotoDetails, _ b: PhotoDetails) -> Bool {
        switch self {
        case .filename: a.filename == b.filename
        case .date: isClose(a.date?.timeIntervalSince1970, b.date?.timeIntervalSince1970, within: 0.001)
        // A hundred-thousandth of a degree is about a meter.
        case .location: isClose(a.location?.latitude, b.location?.latitude, within: 0.00001)
            && isClose(a.location?.longitude, b.location?.longitude, within: 0.00001)
        case .favorite: a.isFavorite == b.isFavorite
        case .hidden: a.isHidden == b.isHidden
        case .caption: (a.caption ?? "") == (b.caption ?? "")
        case .keywords: a.keywords == b.keywords
        case .rating: a.rating == b.rating
        }
    }

    private func isClose(_ a: Double?, _ b: Double?, within tolerance: Double) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case (let a?, let b?): abs(a - b) <= tolerance
        default: false
        }
    }
}
