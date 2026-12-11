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

    public init(id: String, isLive: Bool, isEdited: Bool, effect: LiveEffect) {
        self.id = id
        self.isLive = isLive
        self.isEdited = isEdited
        self.effect = effect
    }
}

/// The only route to the user's photos. Implementations report what Photos says and leave policy to `RunEngine`.
public protocol PhotoLibrary {
    func requestAccess() async -> PhotosAccess
    func albums() -> [Album]
    func photos(inAlbum albumID: Album.ID) -> [Photo]
    func albums(containingPhoto photoID: Photo.ID) -> [Album]
    /// Total size in bytes of the photo's video data, or nil when Photos doesn't report it.
    func videoSize(ofPhoto photoID: Photo.ID) -> Int64?
}
