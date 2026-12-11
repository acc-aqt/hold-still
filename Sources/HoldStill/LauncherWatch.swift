import Foundation

/// Ends the app when the launcher script does. The app isn't part of the terminal's session,
/// so it never receives Ctrl-C or the hangup of a closed terminal itself.
struct LauncherWatch {
    private let source: any DispatchSourceProcess

    init(launcher: pid_t) {
        source = DispatchSource.makeProcessSource(identifier: launcher, eventMask: .exit, queue: .global())
        source.setEventHandler { exit(130) }
        source.resume()
        if kill(launcher, 0) != 0 {
            exit(130)
        }
    }
}
