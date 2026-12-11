import Foundation

public protocol Terminal {
    func write(_ text: String)
    /// Returns nil at end of input.
    func readLine() -> String?
}

enum AlbumChoice {
    case selected([Album])
    case nothing
    case cancelled
}

enum ExportChoice {
    case notNeeded
    case to(ExportFolder)
    case cancelled
}

enum Ending {
    case accessDenied
    case accessLimited
    case accessRestricted
    case noAlbums
    case nothingSelected
    case nothingEligible
    case cancelled
    case notEnoughSpace([DiskShortage])
    case journalUnusable(String)
    case finished(Summary)
}

struct CommandLineInterface {
    let terminal: any Terminal

    func chooseAlbums(from albums: [Album]) -> AlbumChoice {
        let titleCounts = Dictionary(albums.map { ($0.title, 1) }, uniquingKeysWith: +)
        show("Albums:")
        for (index, album) in albums.enumerated() {
            let isTitleShared = titleCounts[album.title, default: 0] > 1
            show("  \(index + 1). \(describe(album, inDetail: isTitleShared))")
        }
        while let answer = ask("\nAlbum numbers, separated by commas (press Return for none): ") {
            let words = answer.split { $0 == "," || $0.isWhitespace }
            if words.isEmpty {
                return .nothing
            }
            let numbers = words.compactMap { Int($0) }.filter { (1...albums.count).contains($0) }
            if numbers.count == words.count {
                return .selected(Set(numbers).sorted().map { albums[$0 - 1] })
            }
            show("Enter album numbers between 1 and \(albums.count), such as: 1")
        }
        return .cancelled
    }

    func show(_ earlier: EarlierRuns) {
        if !earlier.replaced.isEmpty {
            show("""
            From an earlier run, the originals of these photos are now gone. Check that you're happy with their \
            stills before you empty Recently Deleted:
            """)
            earlier.replaced.forEach { show("  \(describe($0))") }
        }
        if earlier.bothMissing > 0 {
            show("From an earlier run, both the original and the still of \(count(earlier.bothMissing, "photo")) are now gone.")
        }
        if !earlier.changed.isEmpty {
            show("""
            From an earlier run, these originals have changed and can't be converted now. Both the original \
            and its new still are in Photos. Delete the one you don't want:
            """)
            earlier.changed.forEach { show("  \(describe($0))") }
        }
    }

    func showReadingPhotos() {
        show("\nReading photos...")
    }

    func show(_ preview: Preview) {
        show("\nPhotos to convert: \(preview.eligible.photoCount)")
        if preview.eligible.photoCount > 0 {
            show("Estimated savings: \(savings(preview.eligible))")
            show("Need downloading from iCloud: \(describe(preview.downloads))")
            show("Also in albums you didn't select: \(count(preview.alsoInOtherAlbums, "photo"))")
        }
        if preview.alreadyHaveStills > 0 {
            show("Already have a new still: \(count(preview.alreadyHaveStills, "photo"))")
        }
        if !preview.skipped.isEmpty {
            show("Skipped:")
            for reason in SkipReason.allCases {
                guard let skipped = preview.skipped[reason] else { continue }
                show("  \(name(of: reason)): \(count(skipped.photoCount, "photo")), \(wouldFree(skipped))")
            }
        }
    }

    func showWarnings() {
        show("""

        Before you continue:
        - Hold Still hasn't been fully tested yet. Use it only on disposable photos.
        - Each Live Photo is replaced by a new still. "Date added" and the names on faces will be lost.
        - Titles may be lost.
        - With iCloud Photos, the originals are deleted from all your devices.
        - Shared Library: Hold Still may not detect shared photos. If you use one, avoid albums with shared \
        photos: the new stills go into your personal library, and deleting shared photos can affect other people.
        - Disk use rises until you empty Recently Deleted. Savings on this Mac may be smaller if it uses \
        Optimize Mac Storage.
        - If a run is interrupted, finish it on this Mac. Hold Still doesn't know about it on another Mac, and \
        could make second stills there.

        """)
    }

    func confirm() -> Bool {
        let answer = ask("Continue? [y/N] ") ?? ""
        return isYes(answer)
    }

    func askWhetherToExport() -> ExportChoice {
        show("""

        If your iCloud storage is over its limit, originals are deleted for good at once, without going to \
        Recently Deleted. If you don't use iCloud Photos, answer yes.
        """)
        guard let answer = ask("Are you under your iCloud storage limit? [yes/no/unsure] ") else { return .cancelled }
        return isYes(answer) ? .notNeeded : askForExportFolder()
    }

    private func askForExportFolder() -> ExportChoice {
        show("""

        To continue, choose a folder to export the originals to. Each image and video is copied there and checked \
        before its original is deleted. Videos stored only in iCloud are downloaded first.
        """)
        while let path = ask("Export folder (type its full path or drag it here, or press Return to cancel): ") {
            if path.allSatisfy(\.isWhitespace) { break }
            do {
                let folder = try ExportFolder(typedPath: path)
                show("Originals will be exported to: \(folder.url.path)")
                return .to(folder)
            } catch {
                show(describe(error))
            }
        }
        return .cancelled
    }

    private func describe(_ problem: ExportFolderProblem) -> String {
        switch problem {
        case .notAFullPath: "Enter a full path, such as: /Volumes/Backup/Originals"
        case .notAFolder(let path): "There's no folder at: \(path)"
        case .insidePhotosLibrary: "That folder is inside a Photos library. Choose another one."
        case .notWritable(let reason): "Hold Still can't save files in that folder. \(reason)"
        }
    }

    func chooseLibraryDisk(from disks: [Disk]) -> Disk? {
        show("""

        Which disk holds your photo library? If you aren't sure, look in Photos > Settings > General.
        """)
        for (index, disk) in disks.enumerated() {
            show("  \(index + 1). \(disk.name)")
        }
        while let answer = ask("Disk number: ") {
            if let number = Int(answer.trimmingCharacters(in: .whitespaces)), (1...disks.count).contains(number) {
                return disks[number - 1]
            }
            show("Enter a number between 1 and \(disks.count).")
        }
        return nil
    }

    func showCheckingSpace() {
        show("\nChecking free space...")
    }

    func showSpaceForOnly(_ fittingCount: Int, of total: Int) {
        show("""
        There may be enough free space for only \(fittingCount) of the \(count(total, "photo")). Hold Still keeps \
        at least \(bytes(SpaceGuard.minimumFree)) free, so it may stop before the end. You can then make space and continue.
        """)
    }

    private func show(_ shortages: [DiskShortage]) {
        show("""

        There isn't enough free space to continue. Hold Still keeps at least \(bytes(SpaceGuard.minimumFree)) free on each disk it uses.
        """)
        for shortage in shortages {
            let disk = shortage.diskName
            let state = shortage.free.map { "\(disk) has \(bytes($0)) free." }
                ?? "Hold Still couldn't check the free space on \(disk)."
            switch shortage.role {
            case .library:
                show("""

                \(state) Your photo library is on this disk. To make space, empty Recently Deleted in Photos. Check \
                your new stills first: emptying it ends your chance to recover those originals.
                """)
                if shortage.isSharedWithExports {
                    show("The export folder is on the same disk. You can also free up other space there.")
                } else {
                    show("If that isn't enough, free up other space on the disk.")
                }
            case .export:
                show("\n\(state) Free up space there, or choose an export folder on another disk.")
            }
        }
        show("""

        Finder may show more free space, because it counts space that macOS could still clear. Space you free can \
        take a while to become available.

        Then run Hold Still again and choose the same albums.
        """)
    }

    func confirmRemakingStills(of photos: [PhotoName]) -> Bool {
        show("\nHold Still started making stills of these photos earlier, but can't find them now:")
        photos.forEach { show("  \(describe($0))") }
        show("""
        If you deleted them, or the run was interrupted, new ones can be made. First check that Photos doesn't \
        have them, or you may end up with two.
        """)
        return isYes(ask("Make new stills? [y/N] ") ?? "")
    }

    func showConverting(_ photo: PhotoName, position: Int, total: Int) {
        show("Converting \(position) of \(total): \(photo.filename ?? "unnamed photo")")
    }

    /// Replaces the percentage shown before on the same line.
    func showDownloading(percent: Int) {
        terminal.write("\r  Downloading from iCloud: \(percent)%")
    }

    func showDownloadEnded() {
        terminal.write("\n")
    }

    func showCheckingBeforeDeletion(_ stillCount: Int, withExports: Bool) {
        let exports = withExports ? " and \(count(stillCount, "export"))" : ""
        show("\nChecking \(count(stillCount, "still"))\(exports) again before deleting...")
    }

    func showAskingToDelete(_ originalCount: Int) {
        show("Deleting \(count(originalCount, "original")). macOS will ask you to confirm.")
    }

    private func show(_ summary: Summary) {
        showEarlyStop(summary)
        showCounts(summary)
        showSkipped(summary.skipped)
        showFailed(summary.failed)
        showAwaitingDeletion(summary.awaitingDeletion, because: explain(summary.deletionProblem))
        showAwaitingDeletion(summary.notReached, because: "Hold Still didn't get to these originals in this run.")
        showNextSteps(summary)
        showResults(summary)
    }

    private func showEarlyStop(_ summary: Summary) {
        if case .notRecorded(let reason) = summary.deletionProblem {
            show("\nHold Still stopped early. \(reason)")
        }
        if summary.isExportFolderLost {
            show("""

            Hold Still stopped early. The export folder can't be used any more. If it's on a drive, reconnect it. \
            Then run Hold Still again and choose the same albums.
            """)
        }
    }

    private func showCounts(_ summary: Summary) {
        show("""

        Summary
          Converted: \(summary.converted)
          Skipped: \(summary.skipped.values.reduce(0, +))
          Failed: \(summary.failed.count)
          Awaiting deletion: \(summary.awaitingDeletion.count + summary.notReached.count)
        """)
        if summary.notStarted > 0 {
            show("  Not started: \(summary.notStarted)")
        }
    }

    private func showSkipped(_ skipped: [SkipReason: Int]) {
        if skipped.isEmpty { return }
        show("\nSkipped:")
        for reason in SkipReason.allCases {
            guard let photoCount = skipped[reason] else { continue }
            show("  \(name(of: reason)): \(count(photoCount, "photo"))")
        }
    }

    private func showFailed(_ failed: [FailedPhoto]) {
        if failed.isEmpty { return }
        show("\nFailed. Hold Still didn't delete these originals:")
        for photo in failed {
            let extra = photo.hasStill ? " Its new still may also be in Photos." : ""
            show("  \(describe(photo.name)): \(describe(photo.failure))\(extra)")
        }
    }

    private func showAwaitingDeletion(_ photos: [PhotoName], because reason: String) {
        if photos.isEmpty { return }
        show("\nAwaiting deletion. \(reason) Both the original and its new still are in Photos:")
        photos.forEach { show("  \(describe($0))") }
    }

    private func showNextSteps(_ summary: Summary) {
        if !summary.awaitingDeletion.isEmpty || !summary.notReached.isEmpty {
            show("\nTo finish, run Hold Still again and choose the same albums.")
        }
        if summary.failed.contains(where: \.hasStill) {
            show("""

            Hold Still keeps using the still it already made of a photo. If that still is wrong, delete it and \
            run Hold Still again to make a new one.
            """)
        }
    }

    private func showResults(_ summary: Summary) {
        if let folder = summary.exportFolder {
            show("\nExported originals are in: \(folder.path)")
        }
        if !summary.shortages.isEmpty {
            show(summary.shortages)
        }
        if !summary.reorderedAlbums.isEmpty {
            let titles = summary.reorderedAlbums.map(\.title).joined(separator: ", ")
            show("\nAlbum order may have changed in: \(titles)")
        }
        if summary.converted > 0 {
            show("""

            Space returns only after Recently Deleted is emptied in Photos. Check your new stills first: \
            emptying it ends your chance to recover the originals.
            """)
        }
    }

    func show(_ ending: Ending) {
        switch ending {
        case .accessDenied:
            show("Hold Still doesn't have access to Photos. \(howToAllowAccess)")
        case .accessLimited:
            show("Hold Still only has access to some of your photos. \(howToAllowAccess)")
        case .accessRestricted:
            show("This Mac's restrictions prevent Hold Still from using Photos.")
        case .noAlbums:
            show("There are no regular albums in Photos. Nothing was changed.")
        case .nothingSelected:
            show("No albums selected. Nothing was changed.")
        case .nothingEligible:
            show("No eligible photos in the selected albums. Nothing was changed.")
        case .cancelled:
            show("\nCancelled. Nothing was changed.")
        case .notEnoughSpace(let shortages):
            show(shortages)
            show("Nothing was changed.")
        case .journalUnusable(let reason):
            show("Nothing was changed. \(reason)")
        case .finished(let summary):
            show(summary)
        }
    }

    private func isYes(_ answer: String) -> Bool {
        ["y", "yes"].contains(answer.trimmingCharacters(in: .whitespaces).lowercased())
    }

    private func describe(_ photo: PhotoName) -> String {
        let filename = photo.filename ?? "Unnamed photo"
        guard let date = photo.date else { return filename }
        return "\(filename) (\(date.formatted(date: .abbreviated, time: .standard)))"
    }

    private func describe(_ failure: ConversionFailure) -> String {
        switch failure {
        case .originalUnreadable(let reason): "The original couldn't be read. \(reason)"
        case .offline: "The original couldn't be downloaded from iCloud. Check your internet connection."
        case .downloadFailed(let reason): "The original couldn't be downloaded from iCloud. \(reason)"
        case .albumsUnreadable: "Its albums couldn't be read."
        case .exportFailed(let reason): "It couldn't be exported. \(reason)"
        case .exportNotVerified: "Its export couldn't be checked or differs from the original."
        case .stillNotCreated(let reason): "The still couldn't be created. \(reason)"
        case .notVerified(let problem): describe(problem)
        case .stillGone: "Its new still is no longer in Photos, and you chose not to make another."
        case .notRecorded: "Hold Still couldn't save its progress."
        }
    }

    private func describe(_ problem: VerificationProblem) -> String {
        switch problem {
        case .originalChanged: "The original was changed or removed."
        case .originalUnreadable: "The original couldn't be read for checking."
        case .stillMissing: "The still couldn't be found."
        case .stillNotPlain: "The still isn't a plain photo without video."
        case .stillUnreadable: "The still couldn't be read for checking."
        case .pictureDiffers: "The still's picture differs from the original's or couldn't be compared."
        case .metadataDiffers(let fields): "The still's \(fields.map(name).joined(separator: ", ")) didn't match."
        case .albumsMissing: "The still isn't in all of the original's albums."
        }
    }

    private func explain(_ problem: DeletionProblem?) -> String {
        switch problem {
        case .cancelled: "The deletion was cancelled."
        case .failed(let reason): "Photos couldn't delete the originals. \(reason)"
        case .notRecorded: "Hold Still stopped before deleting these originals."
        case .incomplete, nil: "Photos didn't delete these originals."
        }
    }

    private func name(of field: MetadataField) -> String {
        switch field {
        case .filename: "filename"
        case .date: "date"
        case .location: "location"
        case .favorite: "favorite status"
        case .hidden: "hidden status"
        case .caption: "caption"
        case .keywords: "keywords"
        case .rating: "rating"
        }
    }

    private var howToAllowAccess: String {
        "In System Settings > Privacy & Security > Photos, give Hold Still Full Access, then run it again."
    }

    private func describe(_ album: Album, inDetail: Bool) -> String {
        var details = [count(album.photoCount, "item")]
        if inDetail {
            if let folder = album.folder {
                details.append("in folder \(folder)")
            }
            if let dates = album.dates {
                let first = dates.lowerBound.formatted(date: .abbreviated, time: .standard)
                let last = dates.upperBound.formatted(date: .abbreviated, time: .standard)
                details.append("\(first) to \(last)")
            }
        }
        return "\(album.title) (\(details.joined(separator: ", ")))"
    }

    private func describe(_ downloads: DownloadEstimate) -> String {
        if downloads.unknownCount == 0 {
            return count(downloads.neededCount, "photo")
        }
        if downloads.unknownCount == downloads.photoCount {
            return "unknown"
        }
        let unknown = count(downloads.unknownCount, "photo")
        return "at least \(count(downloads.neededCount, "photo")) (unknown for \(unknown))"
    }

    private func savings(_ estimate: SpaceEstimate) -> String {
        if estimate.unknownCount == 0 {
            return "about \(bytes(estimate.knownBytes))"
        }
        if estimate.unknownCount == estimate.photoCount {
            return "unknown"
        }
        return "at least \(bytes(estimate.knownBytes)) (size unknown for \(count(estimate.unknownCount, "photo")))"
    }

    private func wouldFree(_ estimate: SpaceEstimate) -> String {
        estimate.unknownCount == estimate.photoCount ? "space unknown" : "would free \(savings(estimate))"
    }

    private func name(of reason: SkipReason) -> String {
        switch reason {
        case .edited: "Edited"
        case .loop: "Loop"
        case .bounce: "Bounce"
        case .longExposure: "Long Exposure"
        case .unknownEffect: "Unrecognized Live effect"
        case .notDeletable: "Photos doesn't allow deleting"
        case .unsupported: "Format that can't be converted and checked safely"
        case .recovered: "Recovered after Hold Still replaced it"
        }
    }

    private func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }

    private func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US")))
    }

    private func show(_ line: String) {
        terminal.write(line + "\n")
    }

    private func ask(_ prompt: String) -> String? {
        terminal.write(prompt)
        return terminal.readLine()
    }
}
