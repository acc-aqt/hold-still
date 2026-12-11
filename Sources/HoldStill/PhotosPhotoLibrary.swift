import AppKit
import HoldStillCore
import Photos

struct PhotosPhotoLibrary: PhotoLibrary {
    func requestAccess() async -> PhotosAccess {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return access(for: status == .notDetermined ? await askForAccess() : status)
    }

    func albums() -> [Album] {
        objects(in: PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)).map(album)
    }

    func photos(inAlbum albumID: Album.ID) -> [Photo] {
        let found = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil)
        guard let collection = found.firstObject else { return [] }
        return objects(in: PHAsset.fetchAssets(in: collection, options: includingHidden())).map(photo)
    }

    func albums(containingPhoto photoID: Photo.ID) -> [Album] {
        guard let asset = asset(photoID) else { return [] }
        let found = PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
        return objects(in: found).map(album)
    }

    func videoSize(ofPhoto photoID: Photo.ID) -> Int64? {
        guard let asset = asset(photoID) else { return nil }
        let videos = PHAssetResource.assetResources(for: asset).filter(isVideo)
        let sizes = videos.compactMap { $0.__dataSize?.int64Value }
        guard !videos.isEmpty, sizes.count == videos.count else { return nil }
        return sizes.reduce(0, +)
    }

    /// The access prompt belongs to the app, so the app comes to the front while it is shown.
    @MainActor
    private func askForAccess() async -> PHAuthorizationStatus {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        NSApp.hide(nil)
        NSApp.setActivationPolicy(.accessory)
        return status
    }

    private func access(for status: PHAuthorizationStatus) -> PhotosAccess {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .restricted: .restricted
        case .denied, .notDetermined: .denied
        @unknown default: .denied
        }
    }

    private func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private func album(_ collection: PHAssetCollection) -> Album {
        let options = includingHidden()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(in: collection, options: options)
        return Album(
            id: collection.localIdentifier,
            title: collection.localizedTitle ?? "Untitled Album",
            isRegular: collection.assetCollectionSubtype == .albumRegular,
            folder: folderPath(of: collection),
            photoCount: assets.count,
            dates: dates(from: assets.firstObject?.creationDate, to: assets.lastObject?.creationDate)
        )
    }

    private func dates(from first: Date?, to last: Date?) -> ClosedRange<Date>? {
        guard let first, let last, first <= last else { return nil }
        return first...last
    }

    private func folderPath(of collection: PHCollection) -> String? {
        let parents = PHCollectionList.fetchCollectionListsContaining(collection, options: nil)
        guard let parent = parents.firstObject, let title = parent.localizedTitle else { return nil }
        return [folderPath(of: parent), title].compactMap { $0 }.joined(separator: " / ")
    }

    private func photo(_ asset: PHAsset) -> Photo {
        Photo(
            id: asset.localIdentifier,
            isLive: asset.mediaSubtypes.contains(.photoLive),
            isEdited: asset.hasAdjustments || asset.adjustmentsState != .none,
            effect: effect(for: asset.playbackVariation)
        )
    }

    private func effect(for variation: PHAsset.PlaybackVariation) -> LiveEffect {
        switch variation {
        case .none: .none
        case .autoloop: .loop
        case .mirror: .bounce
        case .longExposure: .longExposure
        @unknown default: .unknown
        }
    }

    private func isVideo(_ resource: PHAssetResource) -> Bool {
        switch resource.type {
        case .pairedVideo, .fullSizePairedVideo, .adjustmentBasePairedVideo,
             .video, .fullSizeVideo, .adjustmentBaseVideo:
            true
        default:
            false
        }
    }

    private func includingHidden() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        return options
    }

    private func objects<T: PHObject>(in result: PHFetchResult<T>) -> [T] {
        result.objects(at: IndexSet(integersIn: 0..<result.count))
    }
}
