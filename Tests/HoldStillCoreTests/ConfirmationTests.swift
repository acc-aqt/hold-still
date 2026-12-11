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
        "Titles may be lost",
        "deleted from all your devices",
        "Shared Library: Hold Still may not detect shared photos",
        "the new stills go into your personal library",
        "deleting shared photos can affect other people",
        "Disk use rises until you empty Recently Deleted",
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

    @Test(arguments: ["y", "YES", " yes "])
    func continuingSaysThatThisVersionOnlyPreviews(answer: String) async {
        let output = await run(library, answers: "1", answer)

        #expect(output.contains("This version only shows the preview. Nothing was changed."))
        #expect(!output.contains("Cancelled"))
    }
}
