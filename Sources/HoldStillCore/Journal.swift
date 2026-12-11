import Foundation

struct JournalEntry: Codable {
    enum State: String, Codable {
        case planned
        /// Recorded just before Photos is asked to save the still, so the still may not exist.
        case stillCreated
        case verified
        case originalDeleted
        /// Neither the original nor the still could be found.
        case bothMissing
    }

    let originalID: Photo.ID
    var state: State
    var stillID: Photo.ID?

    var isValid: Bool { state == .planned || stillID != nil }
}

enum JournalError: LocalizedError {
    case damaged(path: String)
    case unreadable(String)
    case inUse
    case notSaved(String)

    var errorDescription: String? {
        switch self {
        case .damaged(let path): """
            Hold Still's journal is damaged: \(path)
            It records which still replaces which original, and Hold Still could make second stills without it. \
            Restore that file from a backup. If you can't, finish by hand: in each of your albums, delete either \
            the original or its new still. Then move the folder that holds the file away.
            """
        case .unreadable(let reason): "Hold Still can't read its journal. \(reason)"
        case .inUse: "Hold Still is already running."
        case .notSaved(let reason): "Hold Still can't save its journal. \(reason)"
        }
    }
}

/// The saved record of which still replaces which original. Only one run can have it open at a time.
/// Each original has its own file, replaced in one step, so being killed while saving damages nothing.
final class Journal {
    private let folder: URL
    private let lock: Int32
    private var entries: [Photo.ID: JournalEntry] = [:]

    init(folder: URL) throws {
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw JournalError.unreadable(error.localizedDescription)
        }
        lock = open(folder.appending(path: ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw JournalError.unreadable(Self.lastSystemError) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? JournalError.inUse : .unreadable(Self.lastSystemError)
        }
        try load()
    }

    deinit {
        if lock >= 0 { close(lock) }
    }

    var all: [JournalEntry] { Array(entries.values) }

    func entry(for originalID: Photo.ID) -> JournalEntry? { entries[originalID] }

    /// Returns once the entry is safely on disk.
    func record(_ state: JournalEntry.State, _ originalID: Photo.ID, stillID: Photo.ID? = nil) throws {
        let entry = JournalEntry(
            originalID: originalID, state: state, stillID: stillID ?? entries[originalID]?.stillID
        )
        do {
            try save(entry)
        } catch {
            throw JournalError.notSaved(error.localizedDescription)
        }
        entries[originalID] = entry
    }

    private func load() throws {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch {
            throw JournalError.unreadable(error.localizedDescription)
        }
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let entry = try? JSONDecoder().decode(JournalEntry.self, from: data),
                  entry.isValid, fileName(for: entry.originalID) == file.lastPathComponent
            else { throw JournalError.damaged(path: file.path) }
            entries[entry.originalID] = entry
        }
    }

    private func save(_ entry: JournalEntry) throws {
        let new = folder.appending(path: ".new")
        try JSONEncoder().encode(entry).write(to: new)
        try flush(new)
        guard rename(new.path, folder.appending(path: fileName(for: entry.originalID)).path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try flush(folder)
    }

    /// Waits until a file or folder would survive a power failure.
    private func flush(_ url: URL) throws {
        let file = open(url.path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(file) }
        guard fcntl(file, F_FULLFSYNC) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    private func fileName(for originalID: Photo.ID) -> String {
        let name = originalID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? originalID
        return name + ".json"
    }

    private static var lastSystemError: String { String(cString: strerror(errno)) }
}
