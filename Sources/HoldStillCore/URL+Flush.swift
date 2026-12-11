import Foundation

extension URL {
    /// Waits until a file or folder would survive a power failure.
    func flushToDisk() throws {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { throw POSIXError.last }
        defer { close(file) }
        if fcntl(file, F_FULLFSYNC) == 0 { return }
        guard POSIXError.last.isUnsupported else { throw POSIXError.last }
        // Some disks, such as network drives, can only do this, or not even this.
        if fsync(file) == 0 { return }
        guard POSIXError.last.isUnsupported else { throw POSIXError.last }
    }
}

extension POSIXError {
    static var last: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    fileprivate var isUnsupported: Bool { [.ENOTSUP, .EINVAL, .ENOTTY].contains(code) }
}
