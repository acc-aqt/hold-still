import CryptoKit
import Foundation

/// The saved record of an original's export: a folder holding its image and video.
struct Export: Codable {
    let path: String
    let imageName: String
    let videoName: String
    /// Digests of the original's data, as Photos delivered it.
    let imageDigest: String
    let videoDigest: String

    var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}

/// Copies originals to the folder that the user chose.
struct Exporter {
    let folder: ExportFolder
    let library: any PhotoLibrary
    let interface: CommandLineInterface
    let journal: Journal

    /// Whether the folder seems to hold an export from an earlier run, without checking what's in it.
    func mayHaveExport(_ photoID: Photo.ID) -> Bool {
        guard let export = journal.entry(for: photoID)?.export, folder.contains(export.url) else { return false }
        return [export.imageName, export.videoName].allSatisfy {
            FileManager.default.fileExists(atPath: export.url.appending(path: $0).path)
        }
    }

    func export(_ photoID: Photo.ID, filename: String?, imageData: Data) async throws {
        do {
            try await makeExport(photoID, filename: filename, imageData: imageData)
        } catch let error as JournalError {
            throw error
        } catch let error as ConversionFailure {
            throw error
        } catch {
            throw ConversionFailure.exportFailed(error.localizedDescription)
        }
        guard await hasVerifiedExport(photoID) else { throw ConversionFailure.exportNotVerified }
        if journal.entry(for: photoID)?.state == .planned {
            try journal.record(.exported, photoID)
        }
    }

    /// Reads the exported files back and compares them with the original. Photos never changes the original's data,
    /// so for data that isn't on this Mac, comparing with what Photos delivered earlier avoids another download.
    func hasVerifiedExport(_ photoID: Photo.ID) async -> Bool {
        guard let export = journal.entry(for: photoID)?.export, folder.contains(export.url),
              (try? digest(ofFile: export.url.appending(path: export.imageName))) == export.imageDigest,
              (try? digest(ofFile: export.url.appending(path: export.videoName))) == export.videoDigest
        else { return false }
        do {
            let image = try await library.imageData(ofPhoto: photoID)
            guard SHA256.hash(data: image).hexadecimal == export.imageDigest else { return false }
        } catch PhotoLibraryError.onlyInICloud {
        } catch {
            return false
        }
        do {
            let video = DigestedData()
            for try await _ in library.readVideo(ofPhoto: photoID, usingNetwork: false, receive: video.add) {}
            return video.digest == export.videoDigest
        } catch PhotoLibraryError.onlyInICloud {
            return true
        } catch {
            return false
        }
    }

    /// The export gets its final name only once it's complete, so that being killed can't leave a partial one under it.
    private func makeExport(_ photoID: Photo.ID, filename: String?, imageData: Data) async throws {
        let name = filename.flatMap(Self.safeName) ?? "Unnamed photo"
        let baseName = (name as NSString).deletingPathExtension
        let nameExtension = (name as NSString).pathExtension
        let imageExtension = nameExtension.isEmpty ? Picture.filenameExtension(of: imageData) : nameExtension
        let videoExtension = library.videoFilename(ofPhoto: photoID).flatMap(Self.safeName)
            .map { ($0 as NSString).pathExtension } ?? ""
        let imageName = "\(baseName).\(imageExtension)"
        let videoName = "\(baseName).\(videoExtension.isEmpty ? "MOV" : videoExtension)"

        let unfinished = folder.url.appending(path: "Hold Still unfinished export \(UUID())")
        try FileManager.default.createDirectory(at: unfinished, withIntermediateDirectories: false)
        do {
            let image = try NewFile(at: unfinished.appending(path: imageName))
            try image.write(imageData)
            try image.finish()
            let videoDigest = try await copyVideo(of: photoID, to: unfinished.appending(path: videoName))
            try unfinished.flushToDisk()

            let final = folder.unusedURL(for: baseName)
            try journal.record(
                journal.entry(for: photoID)?.state ?? .planned,
                photoID,
                export: Export(
                    path: final.path, imageName: imageName, videoName: videoName,
                    imageDigest: image.digest, videoDigest: videoDigest
                )
            )
            // If something takes the name meanwhile, this fails: a folder can only replace an empty folder.
            guard rename(unfinished.path, final.path) == 0 else { throw POSIXError.last }
            try folder.url.flushToDisk()
        } catch {
            try? FileManager.default.removeItem(at: unfinished)
            throw error
        }
    }

    private func copyVideo(of photoID: Photo.ID, to url: URL) async throws -> String {
        let local = try NewFile(at: url)
        do {
            for try await _ in library.readVideo(ofPhoto: photoID, usingNetwork: false, receive: local.write) {}
            try local.finish()
            return local.digest
        } catch PhotoLibraryError.onlyInICloud {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw local.writeError ?? ConversionFailure.originalUnreadable(error.localizedDescription)
        }
        let downloaded = try NewFile(at: url)
        let progress = DownloadProgress(interface: interface)
        defer { progress.end() }
        do {
            for try await fraction in library.readVideo(ofPhoto: photoID, usingNetwork: true, receive: downloaded.write) {
                progress.show(fraction)
            }
            try downloaded.finish()
        } catch PhotoLibraryError.networkError {
            throw ConversionFailure.offline
        } catch {
            throw downloaded.writeError ?? ConversionFailure.downloadFailed(error.localizedDescription)
        }
        return downloaded.digest
    }

    private func digest(ofFile url: URL) throws -> String {
        let file = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { throw POSIXError.last }
        // Reads from the disk itself where possible.
        _ = fcntl(file, F_NOCACHE, 1)
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var hash = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 20) }), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().hexadecimal
    }

    /// A name that any disk accepts, or nil if nothing is left of it.
    private static func safeName(_ filename: String) -> String? {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let name = filename.components(separatedBy: forbidden).joined(separator: "-") as NSString
        let trimmed = CharacterSet(charactersIn: ". ")
        var base = name.deletingPathExtension.trimmingCharacters(in: trimmed)
        while base.utf8.count > 180 { base.removeLast() }
        let nameExtension = name.pathExtension.trimmingCharacters(in: trimmed)
        guard !base.isEmpty else { return nil }
        return nameExtension.isEmpty || nameExtension.utf8.count > 20 ? base : "\(base).\(nameExtension)"
    }
}

/// A file that didn't exist before. Its data arrives in order, one chunk at a time.
private final class NewFile: @unchecked Sendable {
    private let url: URL
    private let handle: FileHandle
    private let digestedData = DigestedData()
    private(set) var writeError: (any Error)?

    init(at url: URL) throws {
        let file = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard file >= 0 else { throw POSIXError.last }
        self.url = url
        handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    }

    var digest: String { digestedData.digest }

    @Sendable func write(_ data: Data) throws {
        if let writeError { throw writeError }
        do {
            try handle.write(contentsOf: data)
        } catch {
            writeError = error
            throw error
        }
        digestedData.add(data)
    }

    /// Returns once the file is safely on disk.
    func finish() throws {
        do {
            try handle.close()
            try url.flushToDisk()
        } catch {
            writeError = error
            throw error
        }
    }
}

private final class DigestedData: @unchecked Sendable {
    private var hash = SHA256()

    var digest: String { hash.finalize().hexadecimal }

    @Sendable func add(_ data: Data) { hash.update(data: data) }
}

private extension SHA256.Digest {
    var hexadecimal: String { map { String(format: "%02x", $0) }.joined() }
}
