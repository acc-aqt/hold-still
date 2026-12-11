import Foundation
import HoldStillCore
import Testing

@Suite struct AlbumSelectionTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addPhoto("c")
    }

    @Test func listsOnlyRegularAlbums() async {
        library.addAlbum("Shared", isRegular: false, photos: ["a"])
        library.addAlbum("Trip", photos: ["a"])

        let output = await run(library)

        #expect(output.contains("1. Trip (1 item)"))
        #expect(!output.contains("Shared"))
    }

    @Test func tellsSameNamedAlbumsApart() async {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        library.addAlbum("1", title: "Trip", folder: "2024 / Summer", photos: ["a"])
        library.addAlbum("2", title: "Trip", dates: start...start.addingTimeInterval(3600), photos: ["b"])
        library.addAlbum("3", title: "Trip", dates: start...start.addingTimeInterval(7200), photos: ["c"])
        library.addAlbum("4", title: "Home", dates: start...start, photos: ["c"])

        let lines = await run(library).split(separator: "\n")
        let trips = lines.filter { $0.contains("Trip") }.map { $0.drop { $0 != "T" } }

        #expect(Set(trips).count == 3)
        #expect(trips[0] == "Trip (1 item, in folder 2024 / Summer)")
        #expect(lines.contains { $0.hasSuffix("4. Home (1 item)") })
    }

    @Test(arguments: ["0", "3", "x", "1 x", "-1"])
    func asksAgainAfterAnInvalidAnswer(invalid: String) async {
        library.addAlbum("Trip", photos: ["a"])
        library.addAlbum("Best", photos: ["b", "c"])

        let output = await run(library, answers: invalid, "2", "n")

        #expect(output.contains("Enter album numbers between 1 and 2"))
        #expect(output.contains("Photos to convert: 2"))
    }

    @Test func selectingNothingEndsTheRun() async {
        library.addAlbum("Trip", photos: ["a"])

        let output = await run(library, answers: " ")

        #expect(output.contains("No albums selected. Nothing was changed."))
        #expect(!output.contains("Photos to convert"))
    }

    @Test func endOfInputAtTheAlbumListCancels() async {
        library.addAlbum("Trip", photos: ["a"])

        let output = await run(library)

        #expect(output.contains("Cancelled. Nothing was changed."))
    }

    @Test func aLibraryWithoutRegularAlbumsEndsTheRun() async {
        library.addAlbum("Shared", isRegular: false, photos: ["a"])

        let output = await run(library)

        #expect(output.contains("There are no regular albums in Photos. Nothing was changed."))
    }

    @Test func aSelectionWithoutEligiblePhotosEndsTheRun() async {
        library.addPhoto("edited", isEdited: true, videoSize: 2_000_000)
        library.addAlbum("Trip", photos: ["edited"])

        let output = await run(library, answers: "1")

        #expect(output.contains("No eligible photos in the selected albums. Nothing was changed."))
        #expect(output.contains("Edited: 1 photo, would free about 2 MB"))
        #expect(!output.contains("Continue?"))
    }
}
