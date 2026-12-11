import HoldStillCore
import Testing

@Suite struct ConfirmationTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])
    }

    @Test(arguments: [
        "\"Date added\" and the names on faces will be lost",
        "Hold Still hasn't been fully tested yet. Use it only on disposable photos",
        "Titles may be lost",
        "deleted from all your devices",
        "Shared Library: Hold Still may not detect shared photos",
        "the new stills go into your personal library",
        "deleting shared photos can affect other people",
        "Disk use rises until you empty Recently Deleted",
        "If a run is interrupted, finish it on this Mac. Hold Still doesn't know about it on another Mac",
    ])
    func warnsBeforeAskingToContinue(warning: String) async throws {
        let output = await run(library, answers: "1", "n")

        let warningPosition = try #require(output.range(of: warning)).lowerBound
        let promptPosition = try #require(output.range(of: "Continue?")).lowerBound
        #expect(warningPosition < promptPosition)
    }

    @Test(arguments: ["n", "", "no", "maybe"])
    func anythingButYesCancels(answer: String) async {
        let output = await run(library, answers: "1", answer)

        #expect(output.contains("Cancelled. Nothing was changed."))
    }

    @Test func endOfInputAtThePreviewCancels() async {
        let output = await run(library, answers: "1")

        #expect(output.contains("Cancelled. Nothing was changed."))
    }

    @Test(arguments: ["n", "no", "unsure", "", "maybe"])
    func notBeingSurelyUnderTheICloudLimitRequiresAnExportFolder(answer: String) async {
        let output = await run(library, answers: "1", "y", answer, "cancel")

        #expect(output.contains("Are you under your iCloud storage limit?"))
        #expect(output.contains("Export folder"))
        #expect(output.contains("Nothing was changed."))
        #expect(Set(library.photos.keys) == ["a"])
    }

    @Test func endOfInputAtTheICloudQuestionStopsTheRun() async {
        _ = await run(library, answers: "1", "y")

        #expect(Set(library.photos.keys) == ["a"])
    }

    @Test(arguments: ["y", "YES", " yes "])
    func confirmingBothQuestionsConverts(answer: String) async {
        _ = await run(library, answers: "1", answer, answer)

        #expect(Set(library.photos.keys) == ["still of a"])
    }

    @Test func everyRunAsksAboutTheICloudLimit() async {
        _ = await run(library, answers: "1", "y", "y")
        library.addPhoto("b")
        library.addAlbum("Home", photos: ["b"])

        let output = await run(library, answers: "2", "y", "no")

        #expect(output.contains("Are you under your iCloud storage limit?"))
        #expect(library.photos["b"] != nil)
    }
}
