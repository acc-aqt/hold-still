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

    func imageSize(ofPhoto photoID: Photo.ID) -> Int64? {
        asset(photoID).flatMap(imageResource)?.__dataSize?.int64Value
    }

    func photo(_ photoID: Photo.ID) -> Photo? {
        asset(photoID).map(photo)
    }

    func details(ofPhoto photoID: Photo.ID) -> PhotoDetails? {
        guard let asset = asset(photoID) else { return nil }
        let metadata = asset.extendedMetadata
        return PhotoDetails(
            filename: metadata.originalFilename,
            date: asset.creationDate,
            location: asset.location.map {
                Location(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
            },
            isFavorite: asset.isFavorite,
            isHidden: asset.isHidden,
            caption: metadata.caption,
            keywords: Set(metadata.keywords),
            rating: asset.rating.rawValue
        )
    }

    func resources(ofPhoto photoID: Photo.ID) -> [PhotoResource] {
        guard let asset = asset(photoID) else { return [] }
        return PHAssetResource.assetResources(for: asset).map { resource in
            switch resource.type {
            case .photo: .image
            case .pairedVideo: .liveVideo
            default: .other
            }
        }
    }

    func imageData(ofPhoto photoID: Photo.ID) async throws -> Data {
        for try await event in readImageData(ofPhoto: photoID, usingNetwork: false) {
            if case .finished(let data) = event {
                return data
            }
        }
        throw LibraryFailure.incompleteData
    }

    func isImageDownloaded(ofPhoto photoID: Photo.ID) async -> Bool? {
        await isDownloaded(asset(photoID).flatMap(imageResource))
    }

    func isVideoDownloaded(ofPhoto photoID: Photo.ID) async -> Bool? {
        await isDownloaded(asset(photoID).flatMap(videoResource))
    }

    /// Asks for the data without the network, and stops at the first of it or at Photos' reason for having none.
    private func isDownloaded(_ resource: PHAssetResource?) async -> Bool? {
        guard let resource else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let (answers, continuation) = AsyncStream.makeStream(of: Bool.self)
        let manager = PHAssetResourceManager.default()
        let request = manager.requestData(for: resource, options: options) { _ in
            continuation.yield(true)
        } completionHandler: { error in
            if (error as? PHPhotosError)?.code == .networkAccessRequired {
                continuation.yield(false)
            }
            continuation.finish()
        }
        var iterator = answers.makeAsyncIterator()
        let answer = await iterator.next()
        manager.cancelDataRequest(request)
        return answer
    }

    func downloadImageData(ofPhoto photoID: Photo.ID) -> AsyncThrowingStream<DownloadEvent, any Error> {
        readImageData(ofPhoto: photoID, usingNetwork: true)
    }

    func videoFilename(ofPhoto photoID: Photo.ID) -> String? {
        asset(photoID).flatMap(videoResource)?.filename
    }

    func readVideo(
        ofPhoto photoID: Photo.ID,
        usingNetwork: Bool,
        receive: @escaping @Sendable (Data) throws -> Void
    ) -> AsyncThrowingStream<Double, any Error> {
        read(asset(photoID).flatMap(videoResource), usingNetwork: usingNetwork, receive: receive)
    }

    func createStill(
        ofPhoto originalID: Photo.ID,
        imageData: Data,
        details: PhotoDetails,
        inAlbums albumIDs: [Album.ID],
        willCreate: @escaping (Photo.ID) throws -> Void
    ) async throws -> Photo.ID {
        guard let original = asset(originalID), let resource = imageResource(of: original) else {
            throw LibraryFailure.photoNotFound
        }
        let albums = objects(
            in: PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: albumIDs, options: nil)
        )
        guard albums.count == albumIDs.count, albums.allSatisfy({ $0.canPerform(.addContent) }) else {
            throw LibraryFailure.albumNotWritable
        }
        let contentType = resource.contentType
        var stillID: String?
        var refusal: (any Error)?
        let changes = {
            let request = PHAssetCreationRequest.forAsset()
            // Until this block returns, Photos can't create anything. Without a resource, it refuses to.
            guard let placeholder = request.placeholderForCreatedAsset else {
                refusal = LibraryFailure.stillNotIdentified
                return
            }
            do {
                try willCreate(placeholder.localIdentifier)
            } catch {
                refusal = error
                return
            }
            stillID = placeholder.localIdentifier
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = details.filename
            options.contentType = contentType
            request.addResource(with: .photo, data: imageData, options: options)
            request.location = original.location
            request.isFavorite = details.isFavorite
            request.isHidden = details.isHidden
            request.caption = details.caption
            details.keywords.forEach(request.addKeyword)
            request.rating = original.rating
            albums.forEach { add(placeholder, nextTo: original, in: $0) }
        }
        do {
            try PHPhotoLibrary.shared().performChangesAndWait(changes)
        } catch {
            throw refusal ?? error
        }
        guard let stillID else { throw refusal ?? LibraryFailure.stillNotIdentified }
        return stillID
    }

    func setDate(_ date: Date, ofPhoto photoID: Photo.ID) async throws {
        guard let asset = asset(photoID) else { throw LibraryFailure.photoNotFound }
        try PHPhotoLibrary.shared().performChangesAndWait {
            PHAssetChangeRequest(for: asset).creationDate = date
        }
    }

    func deletePhotos(_ photoIDs: [Photo.ID]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: photoIDs, options: nil)
        try await inFront {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(assets)
                }
            } catch let error as PHPhotosError where error.code == .userCancelled {
                throw PhotoLibraryError.cancelled
            }
        }
    }

    private func askForAccess() async -> PHAuthorizationStatus {
        await inFront { await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
    }

    /// Photos' prompts belong to the app, so the app comes to the front while one may be shown.
    @MainActor
    private func inFront<T: Sendable>(_ showPrompt: @Sendable () async throws -> T) async rethrows -> T {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        defer {
            NSApp.hide(nil)
            NSApp.setActivationPolicy(.accessory)
        }
        return try await showPrompt()
    }

    /// Takes the original's place in the album, pushing the original back by one, where the album allows it.
    private func add(_ still: PHObjectPlaceholder, nextTo original: PHAsset, in album: PHAssetCollection) {
        let current = PHAsset.fetchAssets(in: album, options: includingHidden())
        let request = PHAssetCollectionChangeRequest(for: album, assets: current)
        let position = current.index(of: original)
        if position != NSNotFound, album.canPerform(.rearrangeContent) {
            request?.insertAssets([still] as NSArray, at: IndexSet(integer: position))
        } else {
            request?.addAssets([still] as NSArray)
        }
    }

    private func imageResource(of asset: PHAsset) -> PHAssetResource? {
        PHAssetResource.assetResources(for: asset).first { $0.type == .photo }
    }

    private func videoResource(of asset: PHAsset) -> PHAssetResource? {
        PHAssetResource.assetResources(for: asset).first { $0.type == .pairedVideo }
    }

    private func readImageData(
        ofPhoto photoID: Photo.ID,
        usingNetwork: Bool
    ) -> AsyncThrowingStream<DownloadEvent, any Error> {
        let received = ReceivedData()
        let reading = read(asset(photoID).flatMap(imageResource), usingNetwork: usingNetwork) { received.data.append($0) }
        return AsyncThrowingStream { continuation in
            Task {
                do {
                    for try await fraction in reading {
                        continuation.yield(.progress(fraction))
                    }
                    continuation.yield(.finished(received.data))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Yields the fraction read so far, and ends without an error only after `receive` got all of the resource's data.
    private func read(
        _ resource: PHAssetResource?,
        usingNetwork: Bool,
        receive: @escaping @Sendable (Data) throws -> Void
    ) -> AsyncThrowingStream<Double, any Error> {
        AsyncThrowingStream { continuation in
            guard let resource else {
                continuation.finish(throwing: LibraryFailure.photoNotFound)
                return
            }
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = usingNetwork
            options.progressHandler = { continuation.yield($0) }
            let expectedSize = resource.dataSize ?? 0
            let received = ReceivedCount()
            let manager = PHAssetResourceManager.default()
            let request = manager.requestData(for: resource, options: options) { chunk in
                guard !received.hasFailed else { return }
                do {
                    try receive(chunk)
                    received.count += chunk.count
                } catch {
                    received.hasFailed = true
                    continuation.finish(throwing: error)
                }
            } completionHandler: { error in
                if let error {
                    continuation.finish(throwing: libraryError(for: error))
                } else if received.count < expectedSize {
                    continuation.finish(throwing: LibraryFailure.incompleteData)
                } else {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in manager.cancelDataRequest(request) }
        }
    }

    private func libraryError(for error: any Error) -> any Error {
        switch (error as? PHPhotosError)?.code {
        case .networkAccessRequired: PhotoLibraryError.onlyInICloud
        case .networkError: PhotoLibraryError.networkError
        default: error
        }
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
            effect: effect(for: asset.playbackVariation),
            isDeletable: asset.canPerform(.delete)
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

/// Photos delivers a resource's data in order, one chunk at a time.
private final class ReceivedData: @unchecked Sendable {
    var data = Data()
}

private final class ReceivedCount: @unchecked Sendable {
    var count = 0
    var hasFailed = false
}

private enum LibraryFailure: LocalizedError {
    case photoNotFound
    case incompleteData
    case albumNotWritable
    case stillNotIdentified

    var errorDescription: String? {
        switch self {
        case .photoNotFound: "The photo is no longer in Photos."
        case .incompleteData: "Photos returned incomplete data."
        case .albumNotWritable: "One of its albums can't be changed."
        case .stillNotIdentified: "Photos didn't say which photo it created."
        }
    }
}
