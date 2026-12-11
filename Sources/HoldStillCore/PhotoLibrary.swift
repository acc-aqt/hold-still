import Foundation

public enum PhotosAccess: Sendable {
    case full
    case limited
    case denied
    case restricted
}

public struct Album: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let isRegular: Bool
    public let folder: String?
    public let photoCount: Int
    public let dates: ClosedRange<Date>?

    public init(
        id: String,
        title: String,
        isRegular: Bool,
        folder: String?,
        photoCount: Int,
        dates: ClosedRange<Date>?
    ) {
        self.id = id
        self.title = title
        self.isRegular = isRegular
        self.folder = folder
        self.photoCount = photoCount
        self.dates = dates
    }
}

public enum LiveEffect: Sendable {
    case none
    case loop
    case bounce
    case longExposure
    case unknown
}

public struct Photo: Sendable, Identifiable {
    public let id: String
    public let isLive: Bool
    public let isEdited: Bool
    public let effect: LiveEffect
    public let isDeletable: Bool

    public init(id: String, isLive: Bool, isEdited: Bool, effect: LiveEffect, isDeletable: Bool) {
        self.id = id
        self.isLive = isLive
        self.isEdited = isEdited
        self.effect = effect
        self.isDeletable = isDeletable
    }
}

/// The metadata that a still must share with its original.
public struct PhotoDetails: Sendable {
    public var filename: String?
    public var date: Date?
    public var location: Location?
    public var isFavorite: Bool
    public var isHidden: Bool
    public var caption: String?
    public var keywords: Set<String>
    public var rating: Int

    public init(
        filename: String?,
        date: Date?,
        location: Location?,
        isFavorite: Bool,
        isHidden: Bool,
        caption: String?,
        keywords: Set<String>,
        rating: Int
    ) {
        self.filename = filename
        self.date = date
        self.location = location
        self.isFavorite = isFavorite
        self.isHidden = isHidden
        self.caption = caption
        self.keywords = keywords
        self.rating = rating
    }
}

public struct Location: Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum PhotoResource: Sendable {
    case image
    case liveVideo
    case other
}

public enum PhotoLibraryError: Error {
    case onlyInICloud
    /// The user declined macOS's delete prompt.
    case cancelled
    /// iCloud couldn't be reached.
    case networkError
}

public enum DownloadEvent: Sendable {
    /// The fraction downloaded so far, from 0 to 1.
    case progress(Double)
    case finished(Data)
}

/// The only route to the user's photos. Implementations report what Photos says and leave policy to `RunEngine`.
public protocol PhotoLibrary {
    func requestAccess() async -> PhotosAccess
    func albums() -> [Album]
    func photos(inAlbum albumID: Album.ID) -> [Photo]
    func albums(containingPhoto photoID: Photo.ID) -> [Album]
    /// Total size in bytes of the photo's video data, or nil when Photos doesn't report it.
    func videoSize(ofPhoto photoID: Photo.ID) -> Int64?
    /// Size in bytes of the photo's unmodified image data, or nil when Photos doesn't report it.
    func imageSize(ofPhoto photoID: Photo.ID) -> Int64?

    func photo(_ photoID: Photo.ID) -> Photo?
    func details(ofPhoto photoID: Photo.ID) -> PhotoDetails?
    func resources(ofPhoto photoID: Photo.ID) -> [PhotoResource]
    /// The photo's unmodified image data as Photos stores it, read without using the network.
    func imageData(ofPhoto photoID: Photo.ID) async throws -> Data
    /// Whether the photo's unmodified image data can be read without using the network, or nil when Photos doesn't say.
    func isImageDownloaded(ofPhoto photoID: Photo.ID) async -> Bool?
    /// The same for the photo's unmodified video.
    func isVideoDownloaded(ofPhoto photoID: Photo.ID) async -> Bool?
    /// Downloads the photo's unmodified image data from iCloud, without its video.
    func downloadImageData(ofPhoto photoID: Photo.ID) -> AsyncThrowingStream<DownloadEvent, any Error>
    func videoFilename(ofPhoto photoID: Photo.ID) -> String?
    /// Passes the photo's unmodified video to `receive` in order, one chunk at a time, and yields the fraction
    /// read so far. Ends without an error only after all of it was received. Ends with any error `receive` throws.
    func readVideo(
        ofPhoto photoID: Photo.ID,
        usingNetwork: Bool,
        receive: @escaping @Sendable (Data) throws -> Void
    ) -> AsyncThrowingStream<Double, any Error>
    /// Adds a photo made only from `imageData`, with the original's details and next to it in each album.
    /// The date comes from the image data itself, as Photos reads it.
    /// Passes the still's identifier to `willCreate` before the still can exist. If that throws, no still is made.
    func createStill(
        ofPhoto originalID: Photo.ID,
        imageData: Data,
        details: PhotoDetails,
        inAlbums albumIDs: [Album.ID],
        willCreate: @escaping (Photo.ID) throws -> Void
    ) async throws -> Photo.ID
    func setDate(_ date: Date, ofPhoto photoID: Photo.ID) async throws
    /// Makes one deletion request, which macOS asks the user to confirm.
    func deletePhotos(_ photoIDs: [Photo.ID]) async throws
}
