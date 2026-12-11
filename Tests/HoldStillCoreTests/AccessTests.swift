import HoldStillCore
import Testing

@Suite struct AccessTests {
    let library = FakePhotoLibrary()

    init() {
        library.addPhoto("a")
        library.addAlbum("Trip", photos: ["a"])
    }

    @Test(arguments: [
        (PhotosAccess.denied, "Hold Still doesn't have access to Photos."),
        (.limited, "Hold Still only has access to some of your photos."),
    ])
    func missingOrLimitedAccessSaysHowToFixIt(access: PhotosAccess, message: String) async {
        library.access = access

        let output = await run(library, answers: "1", "y")

        #expect(output.contains(message))
        #expect(output.contains("System Settings > Privacy & Security > Photos"))
        #expect(output.contains("Full Access"))
        #expect(!output.contains("Trip"))
        #expect(!output.contains("no regular albums"))
    }

    @Test func restrictedAccessSaysTheMacBlocksIt() async {
        library.access = .restricted

        let output = await run(library)

        #expect(output.contains("This Mac's restrictions prevent Hold Still from using Photos."))
        #expect(!output.contains("Trip"))
    }
}
