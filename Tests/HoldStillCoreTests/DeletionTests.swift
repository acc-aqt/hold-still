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

    @Test func photosNotReachedThatAlreadyHaveStillsAreAwaitingDeletion() async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 2, answers: "1", "y", "y")

        let output = await run(library, batchSize: 1, answers: "1", "y", "y")

        #expect(library.deletionRequests == [["a", "b"], ["a"]])
        #expect(output.contains("Awaiting deletion: 2\n"))
        #expect(output.contains("Not started: 3\n"))
        let cancelled = output.firstRange(of: "Awaiting deletion. The deletion was cancelled.")
        let notReached = output.firstRange(of: "Awaiting deletion. Hold Still didn't get to these originals in this run.")
        guard let cancelled, let notReached else {
            Issue.record("Both reasons should be shown")
            return
        }
        #expect(output[cancelled.upperBound..<notReached.lowerBound].contains("  a.jpg"))
        #expect(!output[cancelled.upperBound..<notReached.lowerBound].contains("  b.jpg"))
        #expect(output[notReached.upperBound...].contains("  b.jpg"))
    }

    @Test func namesStillsThatGotTheirVideoBack() async {
        library.duringDeletion = { [library] in library.change("still of b") { $0.resources = [.image, .liveVideo] } }

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Converted: 5\n"))
        let warning = output.firstRange(of: "Photos put the video back on these stills")
        guard let warning else {
            Issue.record("The warning should be shown")
            return
        }
        #expect(output[warning.upperBound...].contains("  b.jpg"))
        #expect(!output[warning.upperBound...].contains("  a.jpg"))
    }

    @Test func doesNotWarnAboutVideosOtherwise() async {
        let output = await run(library, answers: "1", "y", "y")

        #expect(!output.contains("Photos put the video back"))
    }

    /// The delete prompt of a killed run can be confirmed late.
    @Test func anOriginalDeletedMeanwhileIsNotAwaitingDeletion() async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 2, answers: "1", "y", "y")
        library.duringDeletion = { [library] in library.remove("b") }

        let output = await run(library, batchSize: 1, answers: "1", "y", "y")

        #expect(output.contains("Awaiting deletion: 1\n"))
        #expect(!output.contains("Hold Still didn't get to"))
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
