import Foundation

enum AppInfo {
    static let name = "Dragonscore"
    static let version = "1.0.6"
    static let build = "7"
    static let bundleID = "com.tim.dragonscore"

    /// One dragon walk stops here. A longer score needs a coarser unit.
    static let maxUnits = 2_000_000
    /// A MIDI file larger than this is refused. The rest of the disk is not read.
    static let maxFileBytes = 48_000_000
    /// The picture draws at most this many segments of the chosen pass.
    static let drawSegments = 4_096

    static func grouped(_ value: Int) -> String {
        let digits = String(abs(value))
        var out = value < 0 ? "-" : ""
        for (offset, character) in digits.enumerated() {
            if offset > 0, (digits.count - offset) % 3 == 0 {
                out.append(",")
            }
            out.append(character)
        }
        return out
    }
}
