import Foundation
import HoldStillCore
import Testing

@Suite struct ResumeTests {
    let library = FakePhotoLibrary()

    init() {
        for id in ["a", "b", "c"] { library.addPhoto(id) }
        library.addAlbum("Trip", photos: ["a", "b", "c"])
    }

    private var identifiers: Set<String> { Set(library.photos.keys) }

    /// Leaves "a" with a verified still, and "b" and "c" not started.
    private func cancelDeletion() async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", "y")
        library.deletionError = nil
    }

    @Test func finishesAfterACancelledPrompt() async {
        await cancelDeletion()
        #expect(identifiers == ["a", "b", "c", "still of a"])

        let output = await run(library, answers: "1", "y", "y")

        #expect(identifiers == ["still of a", "still of b", "still of c"])
        #expect(output.contains("Already have a new still: 1 photo\n"))
        #expect(output.contains("Converted: 3\n"))
    }

    @Test(arguments: CrashPoint.allCases, 1...9)
    func finishesAfterBeingKilled(at point: CrashPoint, time: Int) async throws {
        library.alterStill = { $0.details.date = nil }
        library.crashAfter = [point: time]

        let wasKilled = try await runUntilKilled(library, batchSize: 2, answers: "1", "y", "y")
        for original in ["a", "b", "c"] where library.photos[original] == nil {
            #expect(library.photos["still of \(original)"] != nil)
        }
        let output = await run(library, batchSize: 2, answers: "1", "y", "y", "y")

        let isInterruptedStill = wasKilled && point == .beforeSavingStill
        #expect(output.contains("Make new stills?") == isInterruptedStill)
        let replaced = identifiers.map { $0.replacing("second ", with: "") }
        #expect(replaced.sorted() == ["still of a", "still of b", "still of c"])
    }

    @Test func doesNotDeleteAnUnverifiedStillsOriginalAfterBeingKilled() async throws {
        library.alterStill = { $0.imageData = TestImage.jpegWithOneDifferentArea }
        library.crashAfter = [.afterSavingStill: 1]
        _ = try await runUntilKilled(library, answers: "1", "y", "y")

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests.isEmpty)
        #expect(identifiers == ["a", "b", "c", "still of a", "still of b", "still of c"])
        #expect(output.contains("Failed: 3\n"))
    }

    @Test func aPhotoWhoseStillCouldNotBeCheckedKeepsTheStillItHas() async {
        library.unreadable["still of a"] = FakeError()
        _ = await run(library, answers: "1", "y", "y")
        library.unreadable = [:]

        _ = await run(library, answers: "1", "y", "y")

        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func usesAStillThatPhotosSavedDespiteReportingAnError() async {
        library.reportsErrorAfterCreatingStillOf = ["a"]
        _ = await run(library, answers: "1", "y", "y")
        #expect(identifiers == ["a", "still of a", "still of b", "still of c"])

        _ = await run(library, answers: "1", "y", "y")

        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func asksAboutTheICloudLimitAgain() async {
        await cancelDeletion()

        let output = await run(library, answers: "1", "y", "unsure")

        #expect(output.contains("Are you under your iCloud storage limit?"))
        #expect(identifiers == ["a", "b", "c", "still of a"])
    }

    @Test func runningOnFinishedAlbumsChangesNothing() async {
        _ = await run(library, answers: "1", "y", "y")
        let finished = library.members

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("No eligible photos in the selected albums. Nothing was changed."))
        #expect(library.members == finished)
        #expect(library.deletionRequests.count == 1)
    }

    @Test(arguments: [
        ("picture", "The still's picture differs"),
        ("date", "The still's date didn't match."),
        ("album", "The still isn't in all of the original's albums."),
        ("original", "The still's caption didn't match."),
    ])
    func keepsAnOriginalWhenItOrItsStillWasChanged(change: String, report: String) async {
        await cancelDeletion()
        switch change {
        case "picture": library.change("still of a") { $0.imageData = TestImage.jpegWithOneDifferentArea }
        case "date": library.change("still of a") { $0.details.date = Date(timeIntervalSince1970: 0) }
        case "album": library.removeFromAlbum("Trip", photo: "still of a")
        default: library.change("a") { $0.details.caption = "New" }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(identifiers == ["a", "still of a", "still of b", "still of c"])
        #expect(output.contains("Failed: 1\n"))
        #expect(output.contains(report))
    }

    @Test func reportsAnOriginalThatCanNoLongerBeConverted() async {
        await cancelDeletion()
        library.change("a") {
            $0.photo = Photo(id: "a", isLive: true, isEdited: true, effect: .none, isDeletable: true)
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(identifiers == ["a", "still of a", "still of b", "still of c"])
        #expect(output.contains("these originals have changed and can't be converted now"))
    }

    @Test(arguments: ["n", "", "unsure"])
    func asksBeforeReplacingARemovedStill(answer: String) async {
        await cancelDeletion()
        library.remove("still of a")

        let output = await run(library, answers: "1", "y", "y", answer)

        #expect(identifiers == ["a", "still of b", "still of c"])
        #expect(output.contains("Make new stills?"))
        #expect(output.contains("Its new still is no longer in Photos"))
    }

    @Test func makesARemovedStillAgainWhenTheUserAgrees() async {
        await cancelDeletion()
        library.remove("still of a")

        _ = await run(library, answers: "1", "y", "y", "y")

        #expect(identifiers == ["second still of a", "still of b", "still of c"])
    }

    @Test func asksBeforeMakingAStillThatPhotosMayHaveSaved() async {
        library.losesConnectionCreatingStillOf = ["a"]
        _ = await run(library, answers: "1", "y", "y")

        let output = await run(library, answers: "1", "y", "y", "n")

        #expect(output.contains("Make new stills?"))
        #expect(identifiers == ["a", "still of b", "still of c"])
    }

    @Test func reportsARemovedOriginalOnce() async {
        await cancelDeletion()
        library.remove("a")

        let output = await run(library, answers: "1", "y", "y")
        let nextOutput = await run(library, answers: "1", "y", "y")

        #expect(output.contains("the originals of these photos are now gone"))
        #expect(!nextOutput.contains("now gone"))
        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func reportsAPhotoRemovedTogetherWithItsStillOnce() async {
        await cancelDeletion()
        library.remove("a")
        library.remove("still of a")

        let output = await run(library, answers: "1", "y", "y")
        let nextOutput = await run(library, answers: "1", "y", "y")

        #expect(output.contains("both the original and the still of 1 photo are now gone"))
        #expect(!nextOutput.contains("now gone"))
    }

    @Test func leavesARecoveredOriginalAlone() async {
        _ = await run(library, answers: "1", "y", "y")
        library.addPhoto("a")
        library.addAlbum("Recovered", photos: ["a"])

        let output = await run(library, answers: "2", "y", "y")

        #expect(library.photos["a"] != nil)
        #expect(library.photos["second still of a"] == nil)
        #expect(output.contains("Recovered after Hold Still replaced it: 1 photo"))
    }

    @Test func downloadsAnOriginalAgainOnce() async {
        library.onlyInICloud = ["a"]
        await cancelDeletion()
        #expect(library.downloads == ["a"])

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.downloads == ["a", "a"])
        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func keepsAnOriginalThatCannotBeDownloadedAgain() async {
        library.onlyInICloud = ["a"]
        await cancelDeletion()
        library.failedDownloads["a"] = PhotoLibraryError.networkError

        let output = await run(library, answers: "1", "y", "y")

        #expect(identifiers == ["a", "still of a", "still of b", "still of c"])
        #expect(output.contains("Check your internet connection. Its new still may also be in Photos."))
    }

    /// A killed app's delete prompt stays open, so it can be confirmed during the next run.
    @Test func handlesAnOldDeletePromptConfirmedDuringTheNextRun() async {
        await cancelDeletion()
        library.afterCreatingStill = { [unowned library] id in
            if id == "still of c" { library.remove("a") }
        }

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests.last == ["b", "c"])
        #expect(output.contains("Converted: 3\n"))
        #expect(output.contains("Failed: 0\n"))
    }
}

@Suite struct JournalTests {
    let library = FakePhotoLibrary()

    init() async {
        library.addPhoto("a")
        library.addPhoto("b")
        library.addAlbum("Trip", photos: ["a", "b"])
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", "y")
        library.deletionError = nil
    }

    private var identifiers: Set<String> { Set(library.photos.keys) }

    @Test(arguments: ["not a journal", "", "{}"])
    func aDamagedJournalStopsTheRun(contents: String) async throws {
        let files = try FileManager.default.contentsOfDirectory(
            at: library.journalFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        #expect(!files.isEmpty)
        for file in files { try Data(contents.utf8).write(to: file) }

        let output = await run(library, answers: "1", "y", "y", "y")

        #expect(output.contains("Nothing was changed. Hold Still's journal is damaged:"))
        #expect(identifiers == ["a", "b", "still of a"])
    }

    @Test func aJournalThatCannotBeReadStopsTheRun() async throws {
        try FileManager.default.removeItem(at: library.journalFolder)
        try Data().write(to: library.journalFolder)

        let output = await run(library, answers: "1", "y", "y", "y")

        #expect(output.contains("Nothing was changed. Hold Still can't read its journal."))
        #expect(identifiers == ["a", "b", "still of a"])
    }

    @Test func aJournalThatCannotBeSavedStopsTheRunBeforeAnyChange() async throws {
        let path = library.journalFolder.path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path) }

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Hold Still stopped early. Hold Still can't save its journal."))
        #expect(output.contains("Not started: 1\n"))
        #expect(identifiers == ["a", "b", "still of a"])
    }

    /// The journal becomes read-only once the still of "b" has been recorded, or just before.
    @Test(arguments: [CrashPoint.afterSavingStill, .beforeSavingStill, .beforeRecordingStill])
    func neverMakesASecondStillAfterFailingToSaveTheJournal(point: CrashPoint) async throws {
        let path = library.journalFolder.path
        library.onPassing[point] = {
            try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        }
        let output = await run(library, answers: "1", "y", "y")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        library.onPassing = [:]

        #expect(output.contains("Hold Still stopped early."))
        #expect(output.contains("Awaiting deletion: 1\n"))
        #expect(identifiers.isSuperset(of: ["a", "b"]))
        #expect(identifiers.contains("still of b") == (point != .beforeRecordingStill))

        _ = await run(library, answers: "1", "y", "y")

        #expect(identifiers.count == 2)
        #expect(identifiers.isDisjoint(with: ["a", "b"]))
    }

    @Test func onlyOneRunCanBeActive() async {
        let terminal = ScriptedTerminal(answers: [])
        let other = RunEngine(
            library: FakePhotoLibrary(), terminal: terminal, disks: library.disks, folderPicker: library.folderPicker,
            journalFolder: library.journalFolder
        )
        library.duringDeletion = { await other.run() }

        _ = await run(library, answers: "1", "y", "y")

        #expect(terminal.output.contains("Hold Still is already running."))
    }
}
