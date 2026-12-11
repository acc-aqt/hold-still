import AppKit
import HoldStillCore

struct MacFolderPicker: FolderPicker {
    @MainActor
    func pickFolder() async -> URL? {
        let previousApp = NSWorkspace.shared.frontmostApplication
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose a folder to export the originals to."
        panel.prompt = "Choose"
        // macOS may refuse to activate an app that was started in the background.
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        let response = await panel.begin()
        if let previousApp {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate(from: .current)
        }
        return response == .OK ? panel.url : nil
    }
}
