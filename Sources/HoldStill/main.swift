import AppKit
import Foundation
import HoldStillCore

let launcher = pid_t(UserDefaults.standard.integer(forKey: "launcher-pid"))
guard launcher > 0, isatty(STDIN_FILENO) == 1 else {
    FileHandle.standardError.write(Data("Start Hold Still from a terminal with the hold-still command.\n".utf8))
    exit(1)
}

let launcherWatch = LauncherWatch(launcher: launcher)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

Task.detached {
    await RunEngine(
        library: PhotosPhotoLibrary(),
        terminal: StandardTerminal(),
        disks: MacDisks(),
        folderPicker: MacFolderPicker(),
        journalFolder: .applicationSupportDirectory.appending(path: "Hold Still/Journal")
    ).run()
    exit(0)
}

app.run()
