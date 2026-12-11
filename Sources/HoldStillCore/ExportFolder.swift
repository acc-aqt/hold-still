import Foundation

enum ExportFolderProblem: Error {
    case notAFullPath
    case notAFolder(path: String)
    case insidePhotosLibrary
    case notWritable(String)
}

/// The folder that the user chose for exports.
struct ExportFolder {
    let url: URL
    private let device: dev_t

    init(typedPath: String) throws(ExportFolderProblem) {
        try self.init(anyOf: TypedPath.candidates(for: typedPath).filter { $0.hasPrefix("/") })
    }

    init(picked folder: URL) throws(ExportFolderProblem) {
        try self.init(anyOf: [folder.path])
    }

    /// Fails unless the folder exists and can be written to.
    private init(anyOf candidates: [String]) throws(ExportFolderProblem) {
        guard let last = candidates.last else { throw .notAFullPath }
        guard let path = candidates.first(where: { Self.device(ofFolder: $0) != nil }),
              let resolved = realpath(path, nil)
        else { throw .notAFolder(path: last) }
        defer { free(resolved) }
        url = URL(filePath: String(cString: resolved), directoryHint: .isDirectory)
        guard let device = Self.device(ofFolder: url.path) else { throw .notAFolder(path: last) }
        self.device = device
        if url.pathComponents.contains(where: { $0.lowercased().hasSuffix(".photoslibrary") }) {
            throw .insidePhotosLibrary
        }
        let probe = url.appending(path: ".hold-still-\(UUID())")
        do {
            try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: false)
        } catch {
            throw .notWritable(error.localizedDescription)
        }
        rmdir(probe.path)
    }

    /// False once its drive is gone, even if that left an ordinary folder at the same path.
    var isAvailable: Bool {
        Self.device(ofFolder: url.path) == device && access(url.path, W_OK) == 0
    }

    func contains(_ item: URL) -> Bool {
        item.deletingLastPathComponent().path == url.path
    }

    /// A name in the folder that nothing uses yet.
    func unusedURL(for name: String) -> URL {
        var candidate = url.appending(path: name)
        var number = 2
        var info = stat()
        while lstat(candidate.path, &info) == 0 {
            candidate = url.appending(path: "\(name) (\(number))")
            number += 1
        }
        return candidate
    }

    private static func device(ofFolder path: String) -> dev_t? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return info.st_dev
    }
}

/// Reads a path as the user typed it, or as a terminal pasted it when the user dragged in a folder.
enum TypedPath {
    /// The path as it is, then with quotes and backslashes removed as a shell would.
    static func candidates(for typed: String) -> [String] {
        [typed.trimmingCharacters(in: .whitespaces), withoutQuoting(typed)]
            .compactMap { $0 }
            .map { ($0 as NSString).expandingTildeInPath }
    }

    /// Returns nil if a quote isn't closed. Spaces needn't be escaped, except at the ends.
    private static func withoutQuoting(_ typed: String) -> String? {
        var path = ""
        var spaces = ""
        var quote: Character?
        var rest = typed.makeIterator()
        while let character = rest.next() {
            if quote == nil, character.isWhitespace {
                spaces.append(character)
                continue
            }
            if !path.isEmpty { path += spaces }
            spaces = ""
            if character == "\\", quote != "'" {
                let escaped = rest.next()
                if quote == "\"", escaped.map("\"\\$`".contains) != true { path.append("\\") }
                if let escaped { path.append(escaped) }
            } else if character == quote {
                quote = nil
            } else if quote == nil, character == "'" || character == "\"" {
                quote = character
            } else {
                path.append(character)
            }
        }
        return quote == nil ? path : nil
    }
}
