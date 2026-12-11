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

    func confirmRemakingStills(of photos: [PhotoName]) -> Bool {
        show("\nHold Still started making stills of these photos earlier, but can't find them now:")
        photos.forEach { show("  \(describe($0))") }
        show("""
        If you deleted them, or the run was interrupted, new ones can be made. First check that Photos doesn't \
        have them, or you may end up with two.
        """)
        return isYes(ask("Make new stills? [y/N] ") ?? "")
    }

    private func isYes(_ answer: String) -> Bool {
        ["y", "yes"].contains(answer.trimmingCharacters(in: .whitespaces).lowercased())
    }

    func describe(_ photo: PhotoName) -> String {
        let filename = photo.filename ?? "Unnamed photo"
        guard let date = photo.date else { return filename }
        return "\(filename) (\(date.formatted(date: .abbreviated, time: .standard)))"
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

    func count(_ number: Int, _ noun: String) -> String {
        number == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }

    func show(_ line: String) {
        terminal.write(line + "\n")
    }

    private func ask(_ prompt: String) -> String? {
        terminal.write(prompt)
        return terminal.readLine()
    }
}
