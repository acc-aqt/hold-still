import Foundation

public protocol FolderPicker {
    /// Returns nil if the user cancels.
    func pickFolder() async -> URL?
}
