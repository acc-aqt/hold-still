import Foundation
import HoldStillCore
import Testing

@Suite struct DownloadTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addAlbum("Trip", photos: ["a", "b"])
        library.onlyInICloud = ["a"]
    }

    @Test func convertsAPhotoStoredOnlyInICloud() async {
        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a", "still of b"])
        #expect(library.photos["still of a"]?.imageData == TestImage.jpeg)
        #expect(output.contains("Converted: 2\n"))
        #expect(output.contains("Skipped: 0\n"))
    }

    @Test func downloadsAnOriginalOnlyOnce() async {
        _ = await run(library, answers: "1", "y", "y")

        #expect(library.downloads == ["a"])
    }

    @Test func neverDownloadsPhotosOnThisMac() async {
        library.onlyInICloud = []

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.downloads.isEmpty)
    }

    @Test func checksAStillStoredOnlyInICloud() async {
        library.onlyInICloud = ["still of b"]
        library.afterCreatingStill = { [unowned library] id in
            if id == "still of b" {
                library.change(id) { $0.imageData = TestImage.jpegWithOneDifferentArea }
            }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.photos["b"] != nil)
        #expect(output.contains(Mishap.picture))
    }

    @Test func aFailedDownloadKeepsTheOriginalAndContinues() async {
        library.failedDownloads["a"] = FakeError()

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["a", "still of b"])
        #expect(output.contains("a.jpg"))
        #expect(output.contains("The original couldn't be downloaded from iCloud."))
        #expect(output.contains("Converted: 1\n"))
        #expect(output.contains("Failed: 1\n"))
        #expect(!output.contains("Its new still may also be in Photos."))
    }

    @Test func beingOfflineStillConvertsPhotosOnThisMac() async {
        library.addPhoto("c")
        library.addAlbum("Home", photos: ["c"])
        library.onlyInICloud = ["a", "c"]
        library.failedDownloads = ["a": PhotoLibraryError.networkError, "c": PhotoLibraryError.networkError]

        let output = await run(library, answers: "1 2", "y", "y")

        #expect(Set(library.photos.keys) == ["a", "c", "still of b"])
        #expect(output.contains("The original couldn't be downloaded from iCloud. Check your internet connection."))
        #expect(output.contains("Failed: 2\n"))
    }

    @Test func showsDownloadProgress() async {
        library.downloadProgress = [0.5, 0.501, 1, .nan, 7]

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("""
        Converting 1 of 2: a.jpg
        \r  Downloading from iCloud: 0%\r  Downloading from iCloud: 50%\r  Downloading from iCloud: 100%
        Converting 2 of 2: b.jpg

        """))
    }

    @Test func endsTheProgressLineWhenADownloadFails() async {
        library.failedDownloads["a"] = FakeError()
        library.downloadProgress = [0.5]

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Downloading from iCloud: 50%\nConverting 2 of 2"))
    }

    @Test func previewSaysHowManyPhotosNeedDownloading() async {
        library.addPhoto("edited", isEdited: true)
        library.addAlbum("Home", photos: ["edited"])
        library.onlyInICloud = ["a", "edited"]

        let output = await run(library, answers: "1 2", "n")

        #expect(output.contains("Need downloading from iCloud: 1 photo\n"))
        #expect(library.downloads.isEmpty)
    }

    @Test func previewSaysWhenNoPhotosNeedDownloading() async {
        library.onlyInICloud = []

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Need downloading from iCloud: 0 photos\n"))
    }

    @Test func previewSaysWhenItCannotTellForSomePhotos() async {
        library.unreadable["b"] = FakeError()

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Need downloading from iCloud: at least 1 photo (unknown for 1 photo)\n"))
    }

    @Test func previewClaimsNoCountWhenItCannotTellForAnyPhoto() async {
        library.unreadable = ["a": FakeError(), "b": FakeError()]

        let output = await run(library, answers: "1", "n")

        #expect(output.contains("Need downloading from iCloud: unknown\n"))
    }
}
