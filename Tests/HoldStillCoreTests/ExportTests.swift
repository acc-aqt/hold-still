import Foundation
import HoldStillCore
import Testing

@Suite struct ExportTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("a")
        library.addPhoto("b", imageData: TestImage.heicWithGainMap)
        library.addAlbum("Trip", photos: ["a", "b"])
    }

    @Test func exportsTheImageAndVideoOfEachOriginal() async {
        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.exportedFiles == [
            "a/a.jpg": TestImage.jpeg, "a/a.MOV": Data("video of a".utf8),
            "b/b.jpg": TestImage.heicWithGainMap, "b/b.MOV": Data("video of b".utf8),
        ])
        #expect(Set(library.photos.keys) == ["still of a", "still of b"])
        #expect(output.contains("Exported originals are in: \(library.exportFolder.path)\n"))
    }

    @Test func exportsAnOriginalBeforeMakingItsStill() async {
        var filesWhenMakingStill: [String] = []
        library.onPassing[.beforeRecordingStill] = { [unowned library] in
            if filesWhenMakingStill.isEmpty { filesWhenMakingStill = library.exportedFiles.keys.sorted() }
        }

        _ = await run(library, answers: "1", "y", "unsure", library.exportFolder.path)

        #expect(filesWhenMakingStill == ["a/a.MOV", "a/a.jpg"])
    }

    @Test func readsNoVideosWhenNoExportIsNeeded() async {
        _ = await run(library, answers: "1", "y", "y")

        #expect(library.videoReads.isEmpty)
    }

    @Test func downloadsAVideoStoredOnlyInICloudOnce() async {
        library.videosOnlyInICloud = ["a"]

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.videoDownloads == ["a"])
        #expect(output.contains("Downloading from iCloud: 100%"))
        #expect(library.exportedFiles["a/a.MOV"] == Data("video of a".utf8))
        #expect(library.photos["a"] == nil)
    }

    @Test func noOriginalIsDeletedWithoutAVerifiedExport() async {
        library.videosOnlyInICloud = ["b"]
        library.failedVideoDownloads = ["b": FakeError()]
        var isEveryOriginalExported: [Bool] = []
        library.duringDeletion = { [unowned library] in
            isEveryOriginalExported = library.deletionRequests.last!.map(library.hasExport)
        }

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(isEveryOriginalExported == [true])
        #expect(Set(library.photos.keys) == ["still of a", "b"])
    }

    @Test(arguments: [
        (PhotoLibraryError.networkError as any Error & Sendable, "Check your internet connection."),
        (FakeError(), "The original couldn't be downloaded from iCloud."),
    ])
    func reportsAVideoThatCannotBeDownloaded(error: any Error & Sendable, report: String) async {
        library.videosOnlyInICloud = ["a"]
        library.failedVideoDownloads = ["a": error]

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(Set(library.photos.keys) == ["a", "still of b"])
        #expect(output.contains(report))
        #expect(output.contains("Failed: 1\n"))
        #expect(!output.contains("Its new still may also be in Photos."))
        #expect(library.exportedFiles.keys.allSatisfy { $0.hasPrefix("b/") })
    }

    @Test func reportsAVideoThatCannotBeRead() async {
        library.unreadableVideos = ["a": FakeError()]

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(Set(library.photos.keys) == ["a", "still of b"])
        #expect(output.contains("The original couldn't be read."))
    }

    /// Happens after both photos were exported and have stills.
    @Test(arguments: ["a/a.jpg", "a/a.MOV"], ["removed", "altered", "cut short"])
    func keepsAnOriginalWhoseExportIsDamagedBeforeDeletion(file: String, damage: String) async {
        let url = library.exportFolder.appending(path: file)
        library.afterCreatingStill = { id in
            guard id == "still of b" else { return }
            let data = try! Data(contentsOf: url)
            switch damage {
            case "removed": try! FileManager.default.removeItem(at: url)
            case "altered": try! Data(data.reversed()).write(to: url)
            default: try! data.dropLast().write(to: url)
            }
        }

        let output = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.deletionRequests == [["b"]])
        #expect(output.contains("Its export couldn't be checked or differs from the original."))
        #expect(output.contains("Failed: 1\n"))
    }

    @Test func keepsAnOriginalWhoseVideoNoLongerMatchesTheExport() async {
        library.afterCreatingStill = { [unowned library] id in
            if id == "still of b" { library.change("a") { $0.videoData = Data("other".utf8) } }
        }

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.deletionRequests == [["b"]])
    }

    @Test func neverOverwritesExistingFiles() async throws {
        let files = FileManager.default
        try files.createDirectory(at: library.exportFolder.appending(path: "a"), withIntermediateDirectories: false)
        try Data("mine".utf8).write(to: library.exportFolder.appending(path: "a/a.jpg"))
        try Data("also mine".utf8).write(to: library.exportFolder.appending(path: "B"))

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        let exported = library.exportedFiles
        #expect(exported["a/a.jpg"] == Data("mine".utf8))
        #expect(exported["B"] == Data("also mine".utf8))
        #expect(exported["a (2)/a.jpg"] == TestImage.jpeg)
        #expect(library.photos["a"] == nil)
        #expect(library.photos["b"] == nil)
    }

    @Test func exportsPhotosThatShareAFilename() async {
        library.change("b") { $0.details.filename = "a.jpg" }

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.exportedFiles["a/a.jpg"] == TestImage.jpeg)
        #expect(library.exportedFiles["a (2)/a.jpg"] == TestImage.heicWithGainMap)
        #expect(library.exportedFiles["a (2)/a.MOV"] == Data("video of b".utf8))
    }

    @Test(arguments: [
        ("../../x.jpg", "-..-x/-..-x.jpg"), ("a/b:c?.jpg", "a-b-c-/a-b-c-.jpg"), (".jpg", "jpg/jpg.jpeg"),
        (nil, "Unnamed photo/Unnamed photo.jpeg"),
    ] as [(String?, String)])
    func exportsPhotosWithDifficultFilenames(filename: String?, path: String) async {
        library.change("a") { $0.details.filename = filename }

        _ = await run(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(library.exportedFiles[path] == TestImage.jpeg)
        #expect(library.photos["a"] == nil)
    }

    @Test func stopsWhenTheFolderDisappears() async {
        for id in ["c", "d"] { library.addPhoto(id) }
        library.addAlbum("Home", photos: ["c", "d"])
        let folder = library.exportFolder
        library.duringVideoRead = { id in
            if id == "b" { try? FileManager.default.removeItem(at: folder) }
        }

        let output = await run(library, answers: "1 2", "y", "no", folder.path)

        #expect(library.deletionRequests.isEmpty)
        #expect(Set(library.photos.keys) == ["a", "b", "c", "d", "still of a"])
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(output.contains("The export folder can't be used any more."))
        #expect(output.contains("Failed: 2\n"))
        #expect(output.contains("Not started: 2\n"))
    }

    @Test func stopsWhenTheFolderBecomesUnwritable() async {
        let folder = library.exportFolder
        library.duringVideoRead = { _ in
            try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        }

        let output = await run(library, answers: "1", "y", "no", folder.path)

        #expect(Set(library.photos.keys) == ["a", "b"])
        #expect(output.contains("It couldn't be exported."))
        #expect(output.contains("Not started: 1\n"))
    }
}

@Suite struct ExportFolderTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])
    }

    @Test(arguments: [
        { $0 }, { "  \($0)  " }, { "'\($0)' " }, { "\"\($0)\"" },
        { $0.replacing(" ", with: "\\ ") + " " },
    ] as [@Sendable (String) -> String])
    func acceptsAPathHoweverItWasTypedOrPasted(typed: @Sendable (String) -> String) async {
        _ = await run(library, answers: "1", "y", "no", typed(library.exportFolder.path))

        #expect(library.exportedFiles["a/a.jpg"] == TestImage.jpeg)
    }

    /// PLAIN and ESCAPED stand for the folder that contains the named one.
    @Test(arguments: [
        (#"Bob's "photos" (1) "#, #"ESCAPED/Bob\'s\ \"photos\"\ \(1\)\  "#),
        ("Bob's", #"'PLAIN/Bob'\''s' "#),
        ("Bob's", "PLAIN/Bob's"),
        (#"a\b"#, #"ESCAPED/a\\b"#),
        (#"a\b"#, #"'PLAIN/a\b'"#),
        (#"a\b"#, #"PLAIN/a\b"#),
    ])
    func acceptsFoldersWithSpecialCharacters(name: String, typed: String) async throws {
        let parent = library.exportFolder.path
        let folder = library.exportFolder.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let path = typed.replacing("PLAIN", with: parent)
            .replacing("ESCAPED", with: parent.replacing(" ", with: "\\ "))

        _ = await run(library, answers: "1", "y", "no", path)

        #expect(library.exportedFiles["\(name)/a/a.jpg"] == TestImage.jpeg)
    }

    @Test func asksAgainUntilTheFolderCanBeUsed() async throws {
        let files = FileManager.default
        let readOnly = library.exportFolder.appending(path: "Read only")
        let photos = library.exportFolder.appending(path: "Test.photoslibrary/originals")
        let file = library.exportFolder.appending(path: "file")
        try files.createDirectory(at: readOnly, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
        try files.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data().write(to: file)

        let output = await run(
            library, answers: "1", "y", "no",
            "Export", "/missing \(UUID())", file.path, readOnly.path, photos.path, library.exportFolder.path
        )

        #expect(output.contains("Enter a full path"))
        #expect(output.contains("There's no folder at: /missing"))
        #expect(output.contains("There's no folder at: \(file.path)"))
        #expect(output.contains("Hold Still can't save files in that folder."))
        #expect(output.contains("That folder is inside a Photos library."))
        #expect(try files.contentsOfDirectory(atPath: photos.path).isEmpty)
        #expect(library.photos["a"] == nil)
        #expect(library.exportedFiles["a/a.jpg"] == TestImage.jpeg)
    }

    @Test func pressingReturnOpensTheFolderPicker() async {
        library.folderPicker.picks = [library.exportFolder]

        _ = await run(library, answers: "1", "y", "no", "")

        #expect(library.exportedFiles["a/a.jpg"] == TestImage.jpeg)
    }

    @Test(arguments: ["Bob's \"photos\"", #"a\b"#, "'quoted'", " spaces "])
    func acceptsAPickedFolderWithSpecialCharacters(name: String) async throws {
        let folder = library.exportFolder.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        library.folderPicker.picks = [folder]

        _ = await run(library, answers: "1", "y", "no", "")

        #expect(library.exportedFiles["\(name)/a/a.jpg"] == TestImage.jpeg)
    }

    @Test func asksAgainWhenThePickedFolderCannotBeUsed() async throws {
        let photos = library.exportFolder.appending(path: "Test.photoslibrary")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: false)
        library.folderPicker.picks = [photos, library.exportFolder]

        let output = await run(library, answers: "1", "y", "no", "", "")

        #expect(output.contains("That folder is inside a Photos library."))
        #expect(library.exportedFiles["a/a.jpg"] == TestImage.jpeg)
    }

    @Test func closingThePickerAsksAgain() async {
        library.folderPicker.picks = [nil]

        _ = await run(library, answers: "1", "y", "no", "", library.exportFolder.path)

        #expect(library.exportedFiles["a/a.jpg"] == TestImage.jpeg)
    }

    @Test(arguments: ["cancel", " Cancel "])
    func typingCancelChangesNothing(answer: String) async {
        let output = await run(library, answers: "1", "y", "no", answer, library.exportFolder.path)

        #expect(output.contains("Cancelled. Nothing was changed."))
        #expect(Set(library.photos.keys) == ["a"])
        #expect(library.exportedFiles.isEmpty)
    }

    @Test func endOfInputChangesNothing() async {
        let output = await run(library, answers: "1", "y", "no", "/missing")

        #expect(output.contains("Cancelled. Nothing was changed."))
        #expect(Set(library.photos.keys) == ["a"])
    }
}

@Suite struct ExportResumeTests {
    let library = FakePhotoLibrary()

    init() {
        for id in ["a", "b", "c"] { library.addPhoto(id) }
        library.addAlbum("Trip", photos: ["a", "b", "c"])
    }

    private var identifiers: Set<String> { Set(library.photos.keys) }

    private func resume(to folder: URL? = nil) async -> String {
        library.deletionError = nil
        return await run(library, answers: "1", "y", "no", (folder ?? library.exportFolder).path)
    }

    private func cancelDeletion(iCloudAnswer: String = "no") async {
        library.deletionError = PhotoLibraryError.cancelled
        _ = await run(library, batchSize: 1, answers: "1", "y", iCloudAnswer, library.exportFolder.path)
        library.videosOnlyInICloud = ["a"]
    }

    @Test(arguments: CrashPoint.allCases, 1...6)
    func exportsEveryOriginalDespiteBeingKilled(at point: CrashPoint, time: Int) async throws {
        library.crashAfter = [point: time]
        let folder = library.exportFolder.path

        _ = try await runUntilKilled(library, batchSize: 2, answers: "1", "y", "no", folder)
        library.duringDeletion = { [unowned library] in
            #expect(library.deletionRequests.last!.allSatisfy(library.hasExport))
        }
        _ = await run(library, batchSize: 2, answers: "1", "y", "no", folder, "y")

        #expect(Set(identifiers.map { $0.replacing("second ", with: "") }) == ["still of a", "still of b", "still of c"])
        #expect(identifiers.count == 3)
        for id in ["a", "b", "c"] {
            #expect(library.exportedFiles["\(id)/\(id).MOV"] == Data("video of \(id)".utf8))
            #expect(library.exportedFiles["\(id)/\(id).jpg"] == TestImage.jpeg)
            #expect(library.exportedFiles["\(id) (2)/\(id).jpg"] == nil)
        }
    }

    @Test func aPartialExportIsNeverUsed() async throws {
        library.crashAfter = [.readingVideo: 1]
        let wasKilled = try await runUntilKilled(library, answers: "1", "y", "no", library.exportFolder.path)

        #expect(wasKilled)
        #expect(library.exportedFiles.keys.allSatisfy { $0.hasPrefix("Hold Still unfinished export") })
    }

    @Test func usesAVerifiedExportAgainWithoutDownloading() async {
        await cancelDeletion()

        _ = await resume()

        #expect(identifiers == ["still of a", "still of b", "still of c"])
        #expect(library.videoDownloads.isEmpty)
        #expect(library.exportedFiles["a (2)/a.jpg"] == nil)
    }

    @Test(arguments: ["removed", "altered"])
    func exportsAgainWhenAnExportWasDamaged(damage: String) async throws {
        await cancelDeletion()
        let url = library.exportFolder.appending(path: "a/a.MOV")
        if damage == "removed" {
            try FileManager.default.removeItem(at: url)
        } else {
            try Data("damaged".utf8).write(to: url)
        }

        _ = await resume()

        #expect(library.exportedFiles["a (2)/a.MOV"] == Data("video of a".utf8))
        #expect(library.exportedFiles["a/a.MOV"] == (damage == "removed" ? nil : Data("damaged".utf8)))
        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func exportsToADifferentFolder() async throws {
        await cancelDeletion()
        let other = library.exportFolder.appending(path: "Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)

        _ = await resume(to: other)

        for id in ["a", "b", "c"] {
            #expect(library.exportedFiles["Other/\(id)/\(id).MOV"] == Data("video of \(id)".utf8))
        }
        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func exportsWhenTheEarlierRunDidNot() async {
        await cancelDeletion(iCloudAnswer: "yes")
        #expect(library.videoReads.isEmpty)

        _ = await resume()

        #expect(library.exportedFiles["a/a.MOV"] == Data("video of a".utf8))
        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }

    @Test func keepsAnOriginalWithAStillWhenItsExportFails() async {
        await cancelDeletion(iCloudAnswer: "yes")
        library.failedVideoDownloads = ["a": FakeError()]

        let output = await resume()

        #expect(identifiers == ["a", "still of a", "still of b", "still of c"])
        #expect(output.contains("Its new still may also be in Photos."))
    }

    @Test func needsNoExportWhenNoLongerOverTheLimit() async throws {
        await cancelDeletion()
        library.deletionError = nil
        try FileManager.default.removeItem(at: library.exportFolder)

        _ = await run(library, answers: "1", "y", "yes")

        #expect(identifiers == ["still of a", "still of b", "still of c"])
    }
}

extension FakePhotoLibrary {
    /// The contents of the files in the export folder, by path.
    var exportedFiles: [String: Data] {
        let paths = FileManager.default.enumerator(atPath: exportFolder.path)?.allObjects as? [String] ?? []
        var files: [String: Data] = [:]
        for path in paths { files[path] = try? Data(contentsOf: exportFolder.appending(path: path)) }
        return files
    }

    func hasExport(of id: String) -> Bool {
        guard let photo = photos[id] else { return false }
        let files = exportedFiles
        return files.contains { path, data in
            data == photo.videoData && files.contains {
                $0.value == photo.imageData && ($0.key as NSString).deletingLastPathComponent
                    == (path as NSString).deletingLastPathComponent
            }
        }
    }
}
