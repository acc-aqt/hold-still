import Foundation
import HoldStillCore
import Testing

@Suite struct ConversionTests {
    let library = FakePhotoLibrary()

    @Test func replacesEligiblePhotosWithStills() async {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addPhoto("edited", isEdited: true)
        library.addAlbum("Trip", photos: ["a", "edited", "b"])
        library.addAlbum("Best", photos: ["b"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a", "still of b", "edited"])
        #expect(library.members["Trip"] == ["still of a", "edited", "still of b"])
        #expect(library.members["Best"] == ["still of b"])
        #expect(library.deletionRequests == [["a", "b"]])
        #expect(output.contains("Converted: 2\n"))
        #expect(output.contains("Skipped: 1\n"))
        #expect(output.contains("Failed: 0\n"))
        #expect(output.contains("Awaiting deletion: 0\n"))
    }

    @Test func makesTheStillFromTheOriginalImageDataWithoutVideo() async throws {
        library.addPhoto("a", imageData: TestImage.heicWithGainMap)
        library.addAlbum("Trip", photos: ["a"])

        _ = await run(library, answers: "1", "y", "y")

        let still = try #require(library.photos["still of a"])
        #expect(still.imageData.starts(with: TestImage.heicWithGainMap))
        #expect(still.resources == [.image])
        #expect(!still.photo.isLive)
    }

    @Test func usesTheOriginalFileForAJPEG() async throws {
        library.addPhoto("a", imageData: TestImage.jpeg)
        library.addAlbum("Trip", photos: ["a"])

        _ = await run(library, answers: "1", "y", "y")

        #expect(try #require(library.photos["still of a"]).imageData == TestImage.jpeg)
    }

    /// Photos shares the original's video with a new photo made from an identical HEIC file.
    @Test func keepsPhotosFromGivingAHEICStillTheVideoBack() async {
        library.addPhoto("a", imageData: TestImage.heicWithGainMap)
        library.addAlbum("Trip", photos: ["a"])
        library.alterStill = { still in
            if still.imageData == TestImage.heicWithGainMap { still.resources = [.image, .liveVideo] }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a"])
        #expect(output.contains("Converted: 1\n"))
    }

    @Test func carriesOverMetadata() async throws {
        library.addPhoto("a", details: PhotoDetails(
            filename: "IMG_1.HEIC", date: Date(timeIntervalSince1970: 5), location: Location(latitude: 1, longitude: 2),
            isFavorite: true, isHidden: true, caption: "Dune", keywords: ["sand"], rating: 4
        ))
        library.addAlbum("Trip", photos: ["a"])

        _ = await run(library, answers: "1", "y", "y")

        let details = try #require(library.photos["still of a"]).details
        #expect(details.filename == "IMG_1.HEIC")
        #expect(details.date == Date(timeIntervalSince1970: 5))
        #expect(details.location?.latitude == 1)
        #expect(details.location?.longitude == 2)
        #expect(details.isFavorite)
        #expect(details.isHidden)
        #expect(details.caption == "Dune")
        #expect(details.keywords == ["sand"])
        #expect(details.rating == 4)
    }

    @Test func carriesOverADateChangedInPhotos() async {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])
        library.alterStill = { $0.details.date = Date(timeIntervalSince1970: 0) }

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.photos["still of a"]?.details.date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(library.photos["a"] == nil)
    }

    @Test func leavesAlbumsThatAreNotRegularOut() async {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])
        library.addAlbum("Shared", isRegular: false, photos: ["a"])

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.members["Shared"] == [])
        #expect(library.photos["a"] == nil)
    }

    @Test func reportsAlbumsWhoseOrderWasLostButStillConverts() async {
        for id in ["a", "b", "c", "d"] { library.addPhoto(id) }
        library.addAlbum("Trip", photos: ["a", "b", "c"])
        library.addAlbum("Home", photos: ["d"])
        library.putsStillsLast = true

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Album order may have changed in: Trip\n"))
        #expect(output.contains("Converted: 3\n"))
    }

    @Test func doesNotReportAlbumOrderWhenItWasKept() async {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addAlbum("Trip", photos: ["a", "b"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(!output.contains("Album order"))
    }

    @Test func skipsPhotosThatAStillCannotReplace() async {
        library.addPhoto("raw", resources: [.image, .liveVideo, .other])
        library.addPhoto("png", imageData: TestImage.png)
        library.addPhoto("uncheckable", imageData: TestImage.heicWithUnknownAuxiliaryImage)
        library.addPhoto("cut short", imageData: TestImage.heic.prefix(TestImage.heic.count * 3 / 4))
        library.addPhoto("locked", isDeletable: false)
        library.addAlbum("Trip", photos: ["raw", "png", "uncheckable", "cut short", "locked"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["raw", "png", "uncheckable", "cut short", "locked"])
        #expect(output.contains("Format that can't be converted and checked safely: 4 photos\n"))
        #expect(output.contains("Photos doesn't allow deleting: 1 photo\n"))
    }

    @Test func skipsPhotosThatBecomeUnsuitableDuringTheRun() async {
        for id in ["a", "b", "c"] { library.addPhoto(id) }
        library.addAlbum("Trip", photos: ["a", "b", "c"])
        library.afterCreatingStill = { [unowned library] id in
            guard id == "still of a" else { return }
            library.change("b") {
                $0.photo = Photo(id: "b", isLive: true, isEdited: false, effect: .none, isDeletable: false)
            }
            library.change("c") { $0.resources.append(.other) }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a", "b", "c"])
        #expect(output.contains("Skipped: 2\n"))
        #expect(output.contains("Photos doesn't allow deleting: 1 photo\n"))
        #expect(output.contains("Format that can't be converted and checked safely: 1 photo\n"))
    }

    /// Photos might not report the albums of some photos, such as hidden ones.
    @Test func keepsAPhotoWhoseAlbumsCannotBeRead() async {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])
        library.photosWithUnreportedAlbums = ["a"]

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["a"])
        #expect(output.contains("Its albums couldn't be read."))
    }

    @Test func showsProgress() async {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addAlbum("Trip", photos: ["a", "b"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Converting 1 of 2: a.jpg\n"))
        #expect(output.contains("Converting 2 of 2: b.jpg\n"))
    }

    @Test func explainsWhenSpaceReturns() async {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Space returns only after Recently Deleted is emptied"))
    }
}
