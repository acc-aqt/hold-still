import Foundation
import HoldStillCore
import Testing

private let gigabyte: Int64 = 1_000_000_000

/// Each still takes 1 GB, and each export 2 GB.
@Suite struct SpaceTests {
    let library = FakePhotoLibrary()
    var disks: FakeDisks { library.disks }

    init() {
        for id in ["a", "b", "c", "d"] { add(id) }
        library.addAlbum("Trip", photos: ["a", "b", "c", "d"])
    }

    private func add(_ id: String, videoSize: Int64? = gigabyte, imageSize: Int64? = gigabyte) {
        library.addPhoto(id, videoSize: videoSize, imageSize: imageSize)
    }

    private func stillsMade() -> Set<String> {
        Set(library.photos.keys.filter { $0.contains("still of") })
    }

    private func useSeparateExportDisk(free: Int64) {
        disks.exportDisk = "export"
        disks.free["export"] = free
    }

    @Test func tooLittleSpaceAtTheStartIsReportedBeforeAnyChange() async {
        disks.free["library"] = 6 * gigabyte - 1

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["a", "b", "c", "d"])
        #expect(library.deletionRequests.isEmpty)
        #expect(output.contains("Nothing was changed."))
        #expect(output.contains("Hold Still keeps at least 5 GB free"))
        #expect(output.contains("empty Recently Deleted in Photos"))
        #expect(output.contains("ends your chance to recover those originals"))
        #expect(!output.contains("Summary"))
    }

    @Test func aBatchShrinksToFitAndTheRunStops() async {
        disks.free["library"] = 7 * gigabyte

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests == [["a", "b"]])
        #expect(Set(library.photos.keys) == ["still of a", "still of b", "c", "d"])
        #expect(disks.free["library"] == 5 * gigabyte)
        #expect(output.contains("There may be enough free space for only 2 of the 4 photos."))
        #expect(output.contains("Converted: 2\n"))
        #expect(output.contains("Failed: 0\n"))
        #expect(output.contains("Not started: 2\n"))
        #expect(output.contains("empty Recently Deleted in Photos"))
        #expect(output.contains("run Hold Still again and choose the same albums"))
    }

    @Test func saysNothingAboutSpaceWhenThereIsEnough() async {
        disks.free["library"] = 9 * gigabyte

        let output = await run(library, answers: "1", "y", "y")

        #expect(stillsMade().count == 4)
        #expect(!output.contains("5 GB"))
        #expect(!output.contains("enough free space"))
    }

    @Test func resumesOnceThereIsSpace() async {
        disks.free["library"] = 7 * gigabyte
        _ = await run(library, answers: "1", "y", "y")
        disks.free["library"] = 7 * gigabyte

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a", "still of b", "still of c", "still of d"])
        #expect(output.contains("Converted: 2\n"))
    }

    @Test func anotherProgramUsingTheDiskCutsTheBatchShort() async {
        library.afterCreatingStill = { [disks] id in
            if id == "still of b" { disks.free["library"] = 5 * gigabyte }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests == [["a", "b"]])
        #expect(Set(library.photos.keys) == ["still of a", "still of b", "c", "d"])
        #expect(output.contains("Not started: 2\n"))
        #expect(output.contains("Failed: 0\n"))
        #expect(output.contains("empty Recently Deleted in Photos"))
    }

    @Test func stillsLargerThanEstimatedCutTheBatchShort() async {
        disks.free["library"] = 10 * gigabyte
        library.sizeOfNewStills = 4 * gigabyte

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests == [["a", "b"]])
    }

    @Test func spaceLostWhileDownloadingIsNoticedBeforeMakingTheStill() async {
        library.onPassing[.readingImage] = { [disks] in disks.free["library"] = 5 * gigabyte }

        let output = await run(library, answers: "1", "y", "y")

        #expect(stillsMade().isEmpty)
        #expect(library.deletionRequests.isEmpty)
        #expect(output.contains("Not started: 4\n"))
    }

    @Test func aPhotoThatDoesNotFitDoesNotHoldBackSmallerOnes() async {
        add("a", imageSize: 10 * gigabyte)
        disks.free["library"] = 9 * gigabyte

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["a", "still of b", "still of c", "still of d"])
        #expect(output.contains("Not started: 1\n"))
    }

    @Test func downloadedOriginalsTakeSpaceToo() async {
        library.onlyInICloud = ["a", "b", "c", "d"]
        disks.free["library"] = 9 * gigabyte

        _ = await run(library, answers: "1", "y", "y")

        #expect(stillsMade() == ["still of a", "still of b"])
        #expect(library.downloads == ["a", "b"])
        #expect(disks.free["library"] == 5 * gigabyte)
    }

    @Test(arguments: [nil, 0] as [Int64?])
    func unknownSizesAreAssumedToBeLarge(size: Int64?) async {
        for id in ["a", "b", "c", "d"] { add(id, imageSize: size) }
        disks.free["library"] = 5 * gigabyte + 50_000_000

        let output = await run(library, answers: "1", "y", "y")

        #expect(stillsMade().isEmpty)
        #expect(output.contains("Nothing was changed."))
    }

    @Test func unreadableFreeSpaceStopsTheRun() async {
        disks.free["library"] = nil

        let output = await run(library, answers: "1", "y", "y")

        #expect(stillsMade().isEmpty)
        #expect(output.contains("couldn't check the free space on Disk library"))
    }

    @Test func existingStillsCostNothingOnAResumedRun() async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", "y")
        library.deletionError = nil
        disks.free["library"] = gigabyte

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a", "b", "c", "d"])
        #expect(output.contains("Converted: 1\n"))
        #expect(output.contains("Not started: 3\n"))
    }

    @Test func anExistingStillThatMustBeDownloadedToCheckItTakesSpace() async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", "y")
        library.deletionError = nil
        library.onlyInICloud = ["still of a"]
        disks.free["library"] = gigabyte

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.downloads.isEmpty)
        #expect(library.photos["a"] != nil)
    }

    /// The space runs out either before the batch is chosen or while it's converted.
    @Test(arguments: [true, false])
    func aStillThatDoesNotFitToBeCheckedLeavesItsOriginalAwaitingDeletion(isFullAtTheStart: Bool) async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 2, answers: "1", "y", "y")
        library.deletionError = nil
        library.onlyInICloud = ["still of b"]
        if isFullAtTheStart {
            disks.free["library"] = 5 * gigabyte
        } else {
            library.onPassing[.readingImage] = { [disks] in disks.free["library"] = 5 * gigabyte }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(Set(library.photos.keys) == ["still of a", "b", "still of b", "c", "d"])
        #expect(output.contains("Converted: 1\n"))
        #expect(output.contains("Awaiting deletion: 1\n"))
        #expect(output.contains("Not started: 2\n"))
        #expect(output.contains("Hold Still didn't get to these originals in this run."))
        #expect(!output.contains("Photos didn't delete these originals."))
    }

    @Test func exportsOnTheLibraryDiskShareItsSpace() async {
        disks.free["library"] = 11 * gigabyte

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.deletionRequests == [["a", "b"]])
        #expect(disks.freeSpace(on: disks.possibleLibraryDisks()[0]) == 5 * gigabyte)
        #expect(output.contains("empty Recently Deleted in Photos"))
        #expect(output.contains("The export folder is on the same disk."))
    }

    @Test func aFullExportDiskAsksForSpaceThere() async {
        useSeparateExportDisk(free: 9 * gigabyte)

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.deletionRequests == [["a", "b"]])
        #expect(output.contains("Disk export has 5 GB free. Free up space there"))
        #expect(!output.contains("empty Recently Deleted in Photos"))
    }

    @Test func aFullExportDiskAtTheStartIsReportedBeforeAnyChange() async {
        useSeparateExportDisk(free: 5 * gigabyte)

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(Set(library.photos.keys) == ["a", "b", "c", "d"])
        #expect(library.exportedFiles.isEmpty)
        #expect(output.contains("Nothing was changed."))
        #expect(output.contains("Free up space there"))
    }

    @Test func aSeparateExportDiskDoesNotUseTheLibraryDisksSpace() async {
        useSeparateExportDisk(free: 13 * gigabyte)
        disks.free["library"] = 9 * gigabyte

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(stillsMade().count == 4)
    }

    @Test func bothDisksCanBeFull() async {
        useSeparateExportDisk(free: 5 * gigabyte)
        disks.free["library"] = 5 * gigabyte

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(output.contains("empty Recently Deleted in Photos"))
        #expect(output.contains("Free up space there"))
    }

    @Test func videosDownloadedForAnExportTakeSpaceOnTheLibraryDisk() async {
        useSeparateExportDisk(free: 100 * gigabyte)
        library.videosOnlyInICloud = ["a", "b", "c", "d"]
        disks.free["library"] = 9 * gigabyte

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(stillsMade() == ["still of a", "still of b"])
        #expect(disks.free["library"] == 5 * gigabyte)
    }

    @Test func verifiedExportsCostNothingOnAResumedRun() async {
        useSeparateExportDisk(free: 100 * gigabyte)
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", "no", library.exportFolder.path)
        library.deletionError = nil
        disks.free["export"] = 3 * gigabyte

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(Set(library.photos.keys) == ["still of a", "b", "c", "d"])
    }

    @Test func remakingADamagedExportNeedsSpace() async throws {
        useSeparateExportDisk(free: 100 * gigabyte)
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", "no", library.exportFolder.path)
        library.deletionError = nil
        try Data("damaged".utf8).write(to: library.exportFolder.appending(path: "a/a.MOV"))
        disks.free["export"] = 3 * gigabyte

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.exportedFiles["a (2)/a.jpg"] == nil)
        #expect(library.photos["a"] != nil)
    }

    @Test func asksWhichDiskHoldsTheLibraryWhenItCouldBeOnSeveral() async {
        disks.libraryDisks = ["library", "external"]
        disks.free["external"] = 5 * gigabyte

        let output = await run(library, answers: "1", "y", "y", "", "3", "2")

        #expect(output.contains("Which disk holds your photo library?"))
        #expect(output.contains("2. Disk external\n"))
        #expect(output.contains("Disk external has 5 GB free."))
        #expect(stillsMade().isEmpty)
    }

    @Test func notSayingWhichDiskHoldsTheLibraryCancels() async {
        disks.libraryDisks = ["library", "external"]

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Cancelled. Nothing was changed."))
        #expect(stillsMade().isEmpty)
    }
}
