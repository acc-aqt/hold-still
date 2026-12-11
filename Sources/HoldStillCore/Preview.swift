enum SkipReason: CaseIterable {
    case edited
    case loop
    case bounce
    case longExposure
    case unknownEffect
    case notDeletable
    case unsupported
    case recovered

    /// The effect comes first because Photos also reports photos with an effect as edited.
    init?(for photo: Photo) {
        switch photo.effect {
        case .loop: self = .loop
        case .bounce: self = .bounce
        case .longExposure: self = .longExposure
        case .unknown: self = .unknownEffect
        case .none:
            guard photo.isEdited else { return nil }
            self = .edited
        }
    }

    /// Covers everything that can be told without reading the image data.
    init?(for photo: Photo, in library: any PhotoLibrary) {
        if let reason = SkipReason(for: photo) {
            self = reason
        } else if !photo.isDeletable {
            self = .notDeletable
        } else {
            let resources = library.resources(ofPhoto: photo.id)
            let isPlain = resources == [.image, .liveVideo] || resources == [.liveVideo, .image]
            if isPlain { return nil }
            self = .unsupported
        }
    }
}

/// The video space used by a group of photos.
struct SpaceEstimate {
    var photoCount = 0
    var unknownCount = 0
    var knownBytes: Int64 = 0

    mutating func add(_ size: Int64?) {
        photoCount += 1
        if let size {
            knownBytes += size
        } else {
            unknownCount += 1
        }
    }
}

/// How many photos must be downloaded from iCloud.
struct DownloadEstimate {
    var photoCount = 0
    var neededCount = 0
    var unknownCount = 0

    mutating func add(isDownloaded: Bool?) {
        photoCount += 1
        switch isDownloaded {
        case true?: break
        case false?: neededCount += 1
        case nil: unknownCount += 1
        }
    }
}

struct Preview {
    var photosToConvert: [SelectedPhoto] = []
    var eligible = SpaceEstimate()
    var downloads = DownloadEstimate()
    var alsoInOtherAlbums = 0
    var alreadyHaveStills = 0
    var skipped: [SkipReason: SpaceEstimate] = [:]
}

/// Photos left unfinished by earlier runs that have changed since.
struct EarlierRuns {
    /// Only the still remains.
    var replaced: [PhotoName] = []
    var bothMissing = 0
    /// Both remain, but the original can no longer be converted.
    var changed: [PhotoName] = []
}
