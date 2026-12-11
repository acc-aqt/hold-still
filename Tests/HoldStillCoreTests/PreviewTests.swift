import HoldStillCore
import Testing

@Suite struct PreviewTests {
    let library = FakePhotoLibrary()

    @Test func showsEligiblePhotosAndEstimatedSavings() async {
        library.addPhoto("a", videoSize: 2_000_000)
        library.addPhoto("b", videoSize: 3_500_000)
        library.addAlbum("Trip", photos: ["a", "b"])

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("1. Trip (2 items)"))
        #expect(output.contains("Photos to convert: 2"))
        #expect(output.contains("Estimated savings: about 5.5 MB"))
    }

    @Test func countsAPhotoInSeveralSelectedAlbumsOnce() async {
        library.addPhoto("a", videoSize: 2_000_000)
        library.addPhoto("b", videoSize: 3_000_000)
        library.addAlbum("Trip", photos: ["a", "b"])
        library.addAlbum("Best", photos: ["b"])

        let output = await run(library, answers: "1, 2", "n")

        #expect(output.contains("Photos to convert: 2"))
        #expect(output.contains("Estimated savings: about 5 MB"))
    }

    @Test func ignoresPhotosThatAreNotLive() async {
        library.addPhoto("live")
        library.addPhoto("ordinary", isLive: false)
        library.addPhoto("edited ordinary", isLive: false, isEdited: true)
        library.addAlbum("Trip", photos: ["live", "ordinary", "edited ordinary"])

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Photos to convert: 1"))
        #expect(!output.contains("Skipped"))
    }

    @Test func listsSkippedPhotosByReasonWithTheSpaceTheyWouldFree() async {
        library.addPhoto("plain", videoSize: 1_000_000)
        library.addPhoto("edit 1", isEdited: true, videoSize: 2_000_000)
        library.addPhoto("edit 2", isEdited: true, videoSize: 2_000_000)
        library.addPhoto("loop", isEdited: true, effect: .loop, videoSize: 5_000_000)
        library.addPhoto("bounce", effect: .bounce, videoSize: 6_000_000)
        library.addPhoto("long", effect: .longExposure, videoSize: nil)
        library.addPhoto("new effect", effect: .unknown, videoSize: 7_000_000)
        library.addAlbum("Trip", photos: ["plain", "edit 1", "edit 2", "loop", "bounce", "long", "new effect"])

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Photos to convert: 1\n"))
        #expect(output.contains("Estimated savings: about 1 MB"))
        #expect(output.contains("Edited: 2 photos, would free about 4 MB"))
        #expect(output.contains("Loop: 1 photo, would free about 5 MB"))
        #expect(output.contains("Bounce: 1 photo, would free about 6 MB"))
        #expect(output.contains("Long Exposure: 1 photo, space unknown"))
        #expect(output.contains("Unrecognized Live effect: 1 photo, would free about 7 MB"))
    }

    @Test func listsPhotosThatCannotBeDeletedOrReplacedAsSkipped() async {
        library.addPhoto("plain", videoSize: 1_000_000)
        library.addPhoto("locked", isDeletable: false, videoSize: 2_000_000)
        library.addPhoto("raw", videoSize: 3_000_000, resources: [.image, .liveVideo, .other])
        library.addAlbum("Trip", photos: ["plain", "locked", "raw"])

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Photos to convert: 1\n"))
        #expect(output.contains("Estimated savings: about 1 MB\n"))
        #expect(output.contains("Photos doesn't allow deleting: 1 photo, would free about 2 MB\n"))
        #expect(output.contains("Format that can't be converted and checked safely: 1 photo, would free about 3 MB\n"))
    }

    @Test func hasNothingToConvertWhenNoPhotoCanBeDeleted() async {
        library.addPhoto("locked", isDeletable: false)
        library.addAlbum("Trip", photos: ["locked"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("No eligible photos in the selected albums. Nothing was changed."))
        #expect(!output.contains("Continue?"))
    }

    @Test func saysWhenSomeSizesAreUnknown() async {
        library.addPhoto("a", videoSize: 2_000_000)
        library.addPhoto("b", videoSize: nil)
        library.addAlbum("Trip", photos: ["a", "b"])

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Estimated savings: at least 2 MB (size unknown for 1 photo)"))
    }

    @Test func saysWhenEverySizeIsUnknown() async {
        library.addPhoto("a", videoSize: nil)
        library.addAlbum("Trip", photos: ["a"])

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Estimated savings: unknown"))
    }

    @Test func countsEligiblePhotosAlsoInOtherRegularAlbums() async {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addPhoto("edited", isEdited: true)
        library.addAlbum("Trip", photos: ["a", "b", "edited"])
        library.addAlbum("Best", photos: ["a"])
        library.addAlbum("Beach", photos: ["a", "edited"])
        library.addAlbum("Family", isRegular: false, photos: ["b"])

        let output = await run(library, answers: "1 2", "n")

        #expect(output.contains("Also in albums you didn't select: 1 photo\n"))
    }
}
