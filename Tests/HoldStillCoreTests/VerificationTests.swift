import Foundation
import HoldStillCore
import Testing

/// Something that goes wrong while "bad" is converted, and what the user should be told.
struct Mishap: CustomTestStringConvertible, Sendable {
    let name: String
    let report: String
    let cause: @Sendable (FakePhotoLibrary) -> Void
    var testDescription: String { name }

    /// Alters the still of "bad" as it is saved.
    static func saving(_ name: String, report: String, _ alter: @escaping @Sendable (inout FakePhoto) -> Void) -> Mishap {
        Mishap(name: name, report: report) { library in
            library.alterStill = { still in
                if still.details.filename == "bad.jpg" { alter(&still) }
            }
        }
    }

    /// Happens once every still in the batch has been made and checked, before the check that precedes deletion.
    static func late(_ name: String, report: String, _ change: @escaping @Sendable (FakePhotoLibrary) -> Void) -> Mishap {
        Mishap(name: name, report: report) { library in
            library.afterCreatingStill = { [unowned library] id in
                if id == "still of good" { change(library) }
            }
        }
    }

    static let picture = "The still's picture differs from the original's or couldn't be compared."

    static let duringConversion: [Mishap] = [
        Mishap(name: "creation fails", report: "The still couldn't be created.") { $0.failsToCreateStillOf = ["bad"] },
        Mishap(name: "original unreadable", report: "The original couldn't be read.") { $0.unreadable["bad"] = FakeError() },
        Mishap(name: "still unreadable", report: "The still couldn't be read for checking.") {
            $0.unreadable["still of bad"] = FakeError()
        },
        Mishap(name: "still can't be downloaded", report: "The still couldn't be read for checking.") {
            $0.onlyInICloud = ["still of bad"]
            $0.failedDownloads["still of bad"] = FakeError()
        },
        Mishap(name: "album missing", report: "The still isn't in all of the original's albums.") {
            $0.addAlbum("Best", photos: ["bad"])
            $0.albumsThatIgnoreStills = ["Best"]
        },
        Mishap(name: "date differs", report: "The still's date didn't match.") {
            $0.failsToSetDate = true
            $0.alterStill = { if $0.details.filename == "bad.jpg" { $0.details.date = nil } }
        },
        Mishap(name: "still missing", report: "The still couldn't be found.") { library in
            library.afterCreatingStill = { [unowned library] in if $0 == "still of bad" { library.remove($0) } }
        },
        .saving("picture differs", report: picture) { $0.imageData = TestImage.jpegWithOneDifferentArea },
        .saving("picture unreadable", report: picture) { $0.imageData = Data("not a picture".utf8) },
        .saving("picture cut short", report: picture) { $0.imageData = $0.imageData.prefix($0.imageData.count * 2 / 3) },
        .saving("picture rotated", report: picture) { $0.imageData = TestImage.rotated($0.imageData) },
        .saving("other format", report: picture) { $0.imageData = TestImage.heic },
        .saving("still has video", report: "The still isn't a plain photo without video.") {
            $0.resources = [.image, .liveVideo]
        },
        .saving("still is live", report: "The still isn't a plain photo without video.") {
            $0.photo = Photo(id: $0.photo.id, isLive: true, isEdited: false, effect: .none, isDeletable: true)
        },
        .saving("location missing", report: "The still's location didn't match.") { $0.details.location = nil },
        .saving("location differs", report: "The still's location didn't match.") {
            $0.details.location = Location(latitude: 48.8584, longitude: 2.3)
        },
        .saving("favorite missing", report: "The still's favorite status didn't match.") { $0.details.isFavorite = false },
        .saving("hidden differs", report: "The still's hidden status didn't match.") { $0.details.isHidden = true },
        .saving("caption missing", report: "The still's caption didn't match.") { $0.details.caption = nil },
        .saving("keyword missing", report: "The still's keywords didn't match.") { $0.details.keywords = ["paris"] },
        .saving("rating missing", report: "The still's rating didn't match.") { $0.details.rating = 0 },
    ]

    static let beforeDeletion: [Mishap] = [
        .late("still removed", report: "The still couldn't be found.") { $0.remove("still of bad") },
        .late("still taken out of album", report: "The still isn't in all of the original's albums.") {
            $0.removeFromAlbum("Trip", photo: "still of bad")
        },
        .late("still's picture changes", report: picture) { library in
            library.change("still of bad") { $0.imageData = TestImage.jpegWithOneDifferentArea }
        },
        .late("still's filename changes", report: "The still's filename didn't match.") { library in
            library.change("still of bad") { $0.details.filename = "other.jpg" }
        },
        .late("still becomes unreadable", report: "The still couldn't be read for checking.") {
            $0.unreadable["still of bad"] = FakeError()
        },
        .late("original becomes unreadable", report: "The original couldn't be read for checking.") {
            $0.unreadable["bad"] = FakeError()
        },
        .late("original edited", report: "The original was changed or removed during the run.") { library in
            library.change("bad") {
                $0.photo = Photo(id: "bad", isLive: true, isEdited: true, effect: .none, isDeletable: true)
            }
        },
        .late("original gets a new caption", report: "The still's caption didn't match.") { library in
            library.change("bad") { $0.details.caption = "New" }
        },
    ]
}

@Suite struct VerificationTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("bad")
        library.addPhoto("good")
        library.addAlbum("Trip", photos: ["bad", "good"])
    }

    @Test(arguments: Mishap.duringConversion + Mishap.beforeDeletion)
    func keepsAnOriginalWhoseStillIsNotVerified(mishap: Mishap) async {
        mishap.cause(library)

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.photos["bad"] != nil)
        #expect(library.deletionRequests == [["good"]])
        #expect(library.photos["still of good"] != nil)
        #expect(output.contains("bad.jpg"))
        #expect(output.contains(mishap.report))
        #expect(output.contains("Converted: 1\n"))
        #expect(output.contains("Failed: 1\n"))
    }

    @Test func asksForNoDeletionWhenNothingIsVerified() async {
        library.alterStill = { $0.details.caption = nil }

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests.isEmpty)
        #expect(output.contains("Failed: 2\n"))
        #expect(!output.contains("Space returns"))
    }

    @Test func warnsThatAFailedPhotoMayHaveAStill() async {
        library.alterStill = { $0.details.caption = nil }

        let output = await run(library, answers: "1", "y", "y")

        #expect(output.contains("Its new still may also be in Photos."))
        #expect(output.contains("delete their new stills"))
    }

    @Test(arguments: [TestImage.jpeg, TestImage.heicWithGainMap])
    func acceptsTheSamePictureWithRewrittenMetadata(original: Data) async {
        library.change("bad") { $0.imageData = original }
        library.alterStill = { $0.imageData = TestImage.withRewrittenMetadata($0.imageData) }

        _ = await run(library, answers: "1", "y", "y")

        #expect(library.photos["still of bad"]?.imageData != original)
        #expect(library.photos["bad"] == nil)
    }

    @Test(arguments: [
        (TestImage.heicWithGainMap, TestImage.heic),
        (TestImage.heicWithGainMap, TestImage.heicWithOtherGainMap),
        (TestImage.heic, TestImage.heicWithGainMap),
        (TestImage.heic, TestImage.heicWithUnknownAuxiliaryImage),
        (TestImage.jpegWithGainMap, TestImage.jpeg),
    ])
    func keepsAnOriginalWhoseAuxiliaryImagesDiffer(original: Data, still: Data) async {
        library.change("bad") { $0.imageData = original }
        library.alterStill = { if $0.details.filename == "bad.jpg" { $0.imageData = still } }

        let output = await run(library, answers: "1", "y", "y")

        #expect(library.deletionRequests == [["good"]])
        #expect(output.contains(Mishap.picture))
    }
}
