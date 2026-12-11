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

enum Ending {
    case accessDenied
    case accessLimited
    case accessRestricted
    case noAlbums
    case nothingSelected
    case nothingEligible
    case cancelled
    case previewOnly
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

    func showReadingPhotos() {
        show("\nReading photos...")
    }

    func show(_ preview: Preview) {
        show("\nPhotos to convert: \(preview.eligible.photoCount)")
        if preview.eligible.photoCount > 0 {
            show("Estimated savings: \(savings(preview.eligible))")
            show("Also in albums you didn't select: \(count(preview.alsoInOtherAlbums, "photo"))")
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
        - Each Live Photo is replaced by a new still. "Date added" and the names on faces will be lost.
        - Titles may be lost.
        - With iCloud Photos, the originals are deleted from all your devices.
        - Shared Library: Hold Still may not detect shared photos. If you use one, avoid albums with shared \
        photos: the new stills go into your personal library, and deleting shared photos can affect other people.
        - Disk use rises until you empty Recently Deleted. Savings on this Mac may be smaller if it uses \
        Optimize Mac Storage.

        """)
    }

    func confirm() -> Bool {
        let answer = ask("Continue? [y/N] ") ?? ""
        return ["y", "yes"].contains(answer.trimmingCharacters(in: .whitespaces).lowercased())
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
        case .previewOnly:
            show("This version only shows the preview. Nothing was changed.")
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
