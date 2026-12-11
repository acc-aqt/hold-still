import HoldStillCore
import Testing

@Suite struct DeletionTests {
    let library = FakePhotoLibrary()

    init() {
        for id in ["a", "b", "c", "d", "e"] { library.addPhoto(id) }
        library.addAlbum("Trip", photos: ["a", "b", "c", "d", "e"])
    }

    @Test func asksOncePerBatch() async {
        _ = await run(library, batchSize: 2, answers: "1", "y", "y")

        #expect(library.deletionRequests == [["a", "b"], ["c", "d"], ["e"]])
    }

    @Test func cancellingKeepsTheOriginalsAndStops() async {
        library.deletionError = PhotoLibraryError.cancelled

        let output = await run(library, batchSize: 2, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["a", "b", "c", "d", "e", "still of a", "still of b"])
        #expect(output.contains("Converted: 0\n"))
        #expect(output.contains("Failed: 0\n"))
        #expect(output.contains("Awaiting deletion: 2\n"))
        #expect(output.contains("Not started: 3\n"))
        #expect(output.contains("The deletion was cancelled."))
        #expect(output.contains("a.jpg"))
        #expect(output.contains("run Hold Still again and choose the same albums"))
        #expect(!output.contains("Space returns"))
    }

    @Test func anyOtherDeletionErrorKeepsTheOriginalsAndStops() async {
        library.deletionError = FakeError()

        let output = await run(library, batchSize: 2, answers: "1", "y", "y")

        #expect(library.deletionRequests.count == 1)
        #expect(output.contains("Awaiting deletion: 2\n"))
        #expect(output.contains("Photos couldn't delete the originals."))
    }

    @Test func anOriginalThatRemainsAfterDeletionIsAwaitingDeletion() async {
        library.ignoresDeletionOf = ["b"]

        let output = await run(library, batchSize: 2, answers: "1", "y", "y")

        #expect(output.contains("Converted: 1\n"))
        #expect(output.contains("Awaiting deletion: 1\n"))
        #expect(output.contains("Not started: 3\n"))
    }
}
