import Foundation
import HoldStillCore

struct StandardTerminal: Terminal {
    func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    func readLine() -> String? {
        Swift.readLine()
    }
}
