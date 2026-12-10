import Foundation

enum ScoreUnit: Int, CaseIterable, Identifiable {
    case note = 1
    case tick = 2
    case span = 3
    case all = 4
    case split = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .note: return "Note"
        case .tick: return "Tick"
        case .span: return "Span"
        case .all: return "All"
        case .split: return "Split"
        }
    }

    var detail: String {
        switch self {
        case .note:
            return "Each channel walks on its own dragon. Channel 1 follows the phrase. Channel 2 is the mirror, and they alternate. A note stays on its channel."
        case .tick:
            return "Every note that starts on one tick moves together. A chord stays a chord."
        case .span:
            return "A short stretch of the score moves together, so scraps of the tune stay recognizable."
        case .all:
            return "Note, then tick, then span, on the same passes. Odd channels still walk the mirror for the note. Tick and span use the phrase on every channel. Restore undoes the span, then the tick, then the note."
        case .split:
            return "Pitches follow the phrase. Durations follow the mirror. The attacks stay, so each channel keeps its rhythm. Velocity walks with the pitch. The release walks with the duration."
        }
    }

    /// Span length and right turns belong to the span stage. All includes that stage.
    var usesSpan: Bool {
        self == .span || self == .all
    }

    /// These units move pitches. Leave the kit applies to them.
    var holdsKit: Bool {
        switch self {
        case .note, .split, .all: return true
        case .tick, .span: return false
        }
    }
}

enum SpanChoice: Int, CaseIterable, Identifiable {
    case eighth
    case quarter
    case half
    case bar

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .eighth: return "Eighth"
        case .quarter: return "Quarter"
        case .half: return "Half"
        case .bar: return "Bar"
        }
    }
}

struct FoldMark: Equatable {
    var unit: ScoreUnit
    var spanTicks: Int
    var passes: Int
    var keyed: Bool
    /// The span stage plays from its far end when that step turns right. Note and tick leave this off.
    var reverseRight: Bool
    /// The phrase chose 4 to 7 passes. Restore uses that plan, not the numbered one.
    var automatic: Bool
    /// Channel 10 stayed on its attacks. Note, Split, and All set this. Tick and Span do not.
    var holdDrums: Bool
    /// Sustain, expression, and pitch bend inside a span moved with that span.
    var walkPedal: Bool
    var division: Int
    var format: Int
    var segments: Int
    var horizon: Int
    var crc: UInt32

    var unitLine: String {
        let base: String
        switch unit {
        case .note: base = "note, each channel"
        case .tick: base = "tick"
        case .span: base = "span \(spanTicks)"
        case .all: base = "note, tick, and span \(spanTicks)"
        case .split: base = "split, pitch and duration"
        }
        var line = holdDrums ? "\(base), kit stays" : base
        if walkPedal { line += ", pedal walks" }
        return line
    }
}

enum NoteCRC {
    static func hash(_ notes: [Note]) -> UInt32 {
        var data = Data()
        data.reserveCapacity(notes.count * 16)
        let ordered = notes.sorted { lhs, rhs in
            if lhs.track != rhs.track { return lhs.track < rhs.track }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.channel != rhs.channel { return lhs.channel < rhs.channel }
            if lhs.pitch != rhs.pitch { return lhs.pitch < rhs.pitch }
            if lhs.duration != rhs.duration { return lhs.duration < rhs.duration }
            if lhs.velocity != rhs.velocity { return lhs.velocity < rhs.velocity }
            if lhs.offVelocity != rhs.offVelocity { return lhs.offVelocity < rhs.offVelocity }
            return lhs.sequence < rhs.sequence
        }
        for note in ordered {
            append(&data, UInt16(clamping: note.track))
            data.append(note.channel)
            data.append(note.pitch)
            data.append(note.velocity)
            data.append(note.offVelocity)
            data.append(0)
            data.append(0)
            append(&data, UInt32(clamping: max(0, note.start)))
            append(&data, UInt32(clamping: max(0, note.duration)))
        }
        return crc32(data)
    }

    private static func append(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8(value >> 8))
    }

    private static func append(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private static let table: [UInt32] = {
        (0..<256).map { index in
            var byte = UInt32(index)
            for _ in 0..<8 {
                byte = (byte & 1) == 1 ? (0xEDB8_8320 ^ (byte >> 1)) : (byte >> 1)
            }
            return byte
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// Which release belongs to which attack when one pitch overlaps itself.
/// MIDI labels a release only by channel and pitch, so file order pairs the
/// earliest open attack with the next release. A long note laid over a shorter
/// one of the same pitch would come back with the wrong length, and the checksum
/// would no longer match. `closes[i]` is the attack, in attack order, closed by
/// release `i` in release order. Identity is omitted: file order was already right.
struct NoteTies: Equatable {
    struct Group: Equatable {
        var track: Int
        var channel: UInt8
        var pitch: UInt8
        var closes: [Int]
    }

    var groups: [Group]

    static func capture(_ notes: [Note]) -> NoteTies {
        var buckets: [PitchKey: [Note]] = [:]
        var order: [PitchKey] = []
        for note in notes {
            let key = PitchKey(
                track: note.track,
                channel: note.channel & 0x0F,
                pitch: note.pitch & 0x7F
            )
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(note)
        }
        var groups: [Group] = []
        for key in order {
            guard let bucket = buckets[key], bucket.count > 1 else { continue }
            let closes = releaseOwners(bucket)
            guard closes != Array(0..<bucket.count) else { continue }
            groups.append(Group(
                track: key.track,
                channel: key.channel,
                pitch: key.pitch,
                closes: closes
            ))
        }
        groups.sort { lhs, rhs in
            if lhs.track != rhs.track { return lhs.track < rhs.track }
            if lhs.channel != rhs.channel { return lhs.channel < rhs.channel }
            return lhs.pitch < rhs.pitch
        }
        return NoteTies(groups: groups)
    }

    /// Attack index, in written attack order, for each release in written release order.
    /// File order pairs release i with attack i when every length is zero or more,
    /// because each release is written at or after its own attack.
    private static func releaseOwners(_ notes: [Note]) -> [Int] {
        struct Stamp {
            var tick: Int
            var rank: Int
            var sequence: Int
            var index: Int
        }
        func before(_ lhs: Stamp, _ rhs: Stamp) -> Bool {
            if lhs.tick != rhs.tick { return lhs.tick < rhs.tick }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
            return lhs.index < rhs.index
        }
        var attacks: [Stamp] = []
        var releases: [Stamp] = []
        attacks.reserveCapacity(notes.count)
        releases.reserveCapacity(notes.count)
        for (index, note) in notes.enumerated() {
            let start = max(0, note.start)
            let duration = max(0, note.duration)
            attacks.append(Stamp(
                tick: start,
                rank: MIDIScore.attackRank,
                sequence: note.sequence,
                index: index
            ))
            releases.append(Stamp(
                tick: start + duration,
                rank: MIDIScore.releaseRank(duration: note.duration),
                sequence: note.sequence,
                index: index
            ))
        }
        attacks.sort(by: before)
        releases.sort(by: before)
        var attackAt = Array(repeating: 0, count: notes.count)
        for (position, stamp) in attacks.enumerated() {
            attackAt[stamp.index] = position
        }
        return releases.map { attackAt[$0.index] }
    }
}

struct PitchKey: Hashable {
    var track: Int
    var channel: UInt8
    var pitch: UInt8
}

struct FoldPayload: Equatable {
    var mark: FoldMark
    var ties: NoteTies
    /// False when version 2's pairing bytes are present but not a permutation.
    var tiesReadable: Bool
}

enum FoldNote {
    static func encode(_ mark: FoldMark, ties: NoteTies) -> [UInt8] {
        var bytes = Array("dsc1".utf8)
        bytes.append(ties.groups.isEmpty ? 1 : 2)
        bytes.append(UInt8(mark.unit.rawValue))
        bytes.append(UInt8(clamping: mark.passes))
        var flags: UInt8 = 0
        if mark.keyed { flags |= 1 }
        if mark.reverseRight { flags |= 2 }
        if mark.automatic { flags |= 4 }
        if mark.holdDrums { flags |= 8 }
        if mark.walkPedal { flags |= 16 }
        bytes.append(flags)
        bytes.append(contentsOf: le32(mark.spanTicks))
        bytes.append(contentsOf: le16(mark.division))
        bytes.append(contentsOf: le16(mark.format))
        bytes.append(contentsOf: le32(mark.segments))
        bytes.append(contentsOf: le32(mark.horizon))
        bytes.append(contentsOf: le32(mark.crc))
        if !ties.groups.isEmpty {
            bytes.append(contentsOf: encode(ties))
        }
        return bytes
    }

    static func decode(_ data: Data) -> FoldPayload? {
        let bytes = Array(data)
        guard let mark = mark(bytes) else { return nil }
        if bytes[4] == 1 {
            guard bytes.count == 28 else { return nil }
            return FoldPayload(mark: mark, ties: NoteTies(groups: []), tiesReadable: true)
        }
        guard bytes[4] == 2 else { return nil }
        guard let ties = ties(bytes, offset: 28) else {
            return FoldPayload(mark: mark, ties: NoteTies(groups: []), tiesReadable: false)
        }
        return FoldPayload(mark: mark, ties: ties, tiesReadable: true)
    }

    private static func mark(_ bytes: [UInt8]) -> FoldMark? {
        guard bytes.count >= 28 else { return nil }
        guard bytes[0] == 0x64, bytes[1] == 0x73, bytes[2] == 0x63, bytes[3] == 0x31 else { return nil }
        guard bytes[4] == 1 || bytes[4] == 2 else { return nil }
        guard let unit = ScoreUnit(rawValue: Int(bytes[5])) else { return nil }
        let passes = Int(bytes[6])
        guard (1...7).contains(passes) else { return nil }
        let flags = bytes[7]
        guard flags & ~0x1F == 0 else { return nil }
        let span = Int(u32(bytes, 8))
        guard span >= 1 else { return nil }
        let division = Int(u16(bytes, 12))
        guard division > 0 else { return nil }
        let format = Int(u16(bytes, 14))
        guard format == 0 || format == 1 else { return nil }
        let segments = Int(u32(bytes, 16))
        let horizon = Int(u32(bytes, 20))
        guard segments >= 0, horizon >= 0 else { return nil }
        return FoldMark(
            unit: unit,
            spanTicks: span,
            passes: passes,
            keyed: flags & 1 != 0,
            reverseRight: flags & 2 != 0,
            automatic: flags & 4 != 0,
            holdDrums: flags & 8 != 0,
            walkPedal: flags & 16 != 0,
            division: division,
            format: format,
            segments: segments,
            horizon: horizon,
            crc: u32(bytes, 24)
        )
    }

    private static func encode(_ ties: NoteTies) -> [UInt8] {
        var bytes = le32(ties.groups.count)
        for group in ties.groups {
            bytes.append(contentsOf: le16(group.track))
            bytes.append(group.channel & 0x0F)
            bytes.append(group.pitch & 0x7F)
            bytes.append(contentsOf: le32(group.closes.count))
            for index in group.closes {
                bytes.append(contentsOf: le32(index))
            }
        }
        return bytes
    }

    /// The bytes after the 28-byte header. Nil when they are not a complete permutation table.
    private static func ties(_ bytes: [UInt8], offset: Int) -> NoteTies? {
        guard offset + 4 <= bytes.count else { return nil }
        let count = Int(u32(bytes, offset))
        guard count >= 1, count <= 1_000_000 else { return nil }
        var cursor = offset + 4
        var groups: [NoteTies.Group] = []
        var seen = Set<PitchKey>()
        groups.reserveCapacity(count)
        for _ in 0..<count {
            guard cursor + 8 <= bytes.count else { return nil }
            let track = Int(u16(bytes, cursor))
            let channel = bytes[cursor + 2] & 0x0F
            let pitch = bytes[cursor + 3] & 0x7F
            let noteCount = Int(u32(bytes, cursor + 4))
            cursor += 8
            guard noteCount >= 2, noteCount <= AppInfo.maxUnits else { return nil }
            guard cursor + noteCount * 4 <= bytes.count else { return nil }
            var closes: [Int] = []
            var used = Set<Int>()
            closes.reserveCapacity(noteCount)
            for _ in 0..<noteCount {
                let index = Int(u32(bytes, cursor))
                cursor += 4
                guard index >= 0, index < noteCount, used.insert(index).inserted else { return nil }
                closes.append(index)
            }
            let key = PitchKey(track: track, channel: channel, pitch: pitch)
            guard seen.insert(key).inserted else { return nil }
            groups.append(NoteTies.Group(track: track, channel: channel, pitch: pitch, closes: closes))
        }
        guard cursor == bytes.count else { return nil }
        return NoteTies(groups: groups)
    }

    private static func le16(_ value: Int) -> [UInt8] {
        let value = UInt16(clamping: max(0, value))
        return [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    private static func le32(_ value: Int) -> [UInt8] {
        le32(UInt32(clamping: max(0, value)))
    }

    private static func le32(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ]
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}

enum ScoreFold {
    /// General MIDI percussion. A sequencer calls this channel 10.
    static let drumChannel: UInt8 = 9

    /// Notes this fold will walk. Tick and span keep the kit in the list.
    static func pitched(_ notes: [Note], holding: Bool) -> [Note] {
        guard holding else { return notes }
        return notes.filter { $0.channel != drumChannel }
    }

    struct SpanLayout: Equatable {
        var units: Int
        var block: Int
        var tailTicks: Int
    }

    static func horizon(notes: [Note], tracks: [[FixedEvent]]) -> Int {
        var end = 0
        for note in notes {
            let close = note.start + max(note.duration, 1)
            if close > end { end = close }
        }
        for track in tracks {
            for event in track where event.tick + 1 > end {
                end = event.tick + 1
            }
        }
        return max(0, end)
    }

    static func spanLayout(horizon: Int, span: Int) -> SpanLayout {
        let span = max(1, span)
        if horizon <= 0 {
            return SpanLayout(units: 0, block: span, tailTicks: 0)
        }
        if horizon <= span {
            return SpanLayout(units: 1, block: horizon, tailTicks: 0)
        }
        let units = horizon / span
        return SpanLayout(units: units, block: span, tailTicks: horizon % span)
    }

    static func segments(notes: [Note], horizon: Int, unit: ScoreUnit, spanTicks: Int) -> Int {
        switch unit {
        case .note, .split:
            return notes.count
        case .tick:
            return Set(notes.map(\.start)).count
        case .span, .all:
            return spanLayout(horizon: horizon, span: spanTicks).units
        }
    }

    /// How many segments the picture walks. Note and Split draw the longest channel.
    /// With the kit held, that channel is a pitched one. All draws the longest of its three walks.
    static func pictureSegments(
        notes: [Note],
        horizon: Int,
        unit: ScoreUnit,
        spanTicks: Int,
        holdDrums: Bool = true
    ) -> Int {
        switch unit {
        case .note, .split:
            var counts: [UInt8: Int] = [:]
            for note in notes where !holdDrums || note.channel != drumChannel {
                counts[note.channel, default: 0] += 1
            }
            return counts.values.max() ?? 0
        case .tick, .span:
            return segments(notes: notes, horizon: horizon, unit: unit, spanTicks: spanTicks)
        case .all:
            let walking = holdDrums ? notes.filter { $0.channel != drumChannel } : notes
            return max(
                pictureSegments(notes: walking, horizon: horizon, unit: .note, spanTicks: spanTicks, holdDrums: holdDrums),
                pictureSegments(notes: walking, horizon: horizon, unit: .tick, spanTicks: spanTicks, holdDrums: holdDrums),
                pictureSegments(notes: walking, horizon: horizon, unit: .span, spanTicks: spanTicks, holdDrums: holdDrums)
            )
        }
    }

    static func limitMessage(
        notes: [Note],
        horizon: Int,
        unit: ScoreUnit,
        spanTicks: Int,
        holdDrums: Bool = true
    ) -> String? {
        let cap = AppInfo.grouped(AppInfo.maxUnits)
        switch unit {
        case .note, .split:
            var counts: [UInt8: Int] = [:]
            for note in notes where !holdDrums || note.channel != drumChannel {
                counts[note.channel, default: 0] += 1
            }
            guard let busiest = counts.max(by: { $0.value < $1.value }), busiest.value > AppInfo.maxUnits else {
                return nil
            }
            let name = unit == .split ? "Split" : "Note mode"
            return "Channel \(Int(busiest.key) + 1) has \(AppInfo.grouped(busiest.value)) notes. \(name) stops at \(cap). Tick or Span will fold it."
        case .tick:
            let count = Set(notes.map(\.start)).count
            guard count > AppInfo.maxUnits else { return nil }
            return "This score has \(AppInfo.grouped(count)) moments. Tick mode stops at \(cap). A span will fold it."
        case .span:
            let count = spanLayout(horizon: horizon, span: spanTicks).units
            guard count > AppInfo.maxUnits else { return nil }
            return "Span \(spanTicks) still makes \(AppInfo.grouped(count)) segments. The curve stops at \(cap). Choose a longer span."
        case .all:
            let walking = holdDrums ? notes.filter { $0.channel != drumChannel } : notes
            if let note = limitMessage(notes: walking, horizon: horizon, unit: .note, spanTicks: spanTicks, holdDrums: holdDrums) {
                return note
            }
            if let tick = limitMessage(notes: walking, horizon: horizon, unit: .tick, spanTicks: spanTicks, holdDrums: holdDrums) {
                return tick
            }
            return limitMessage(notes: walking, horizon: horizon, unit: .span, spanTicks: spanTicks, holdDrums: holdDrums)
        }
    }

    static func permute(
        notes: [Note],
        tracks: [[FixedEvent]],
        format: Int,
        division: Int,
        key: String,
        passes: Int?,
        unit: ScoreUnit,
        spanTicks: Int,
        reverseRight: Bool,
        reverse: Bool,
        holdDrums: Bool? = nil,
        walkPedal: Bool = false,
        onPass: ((Int, Int) -> Void)? = nil
    ) throws -> (notes: [Note], tracks: [[FixedEvent]], mark: FoldMark) {
        guard !notes.isEmpty else {
            throw FoldError(message: "That score has no notes.")
        }
        let horizon = horizon(notes: notes, tracks: tracks)
        let span = max(1, spanTicks)
        let hold = holdDrums ?? unit.holdsKit
        // The cap follows the notes that will actually walk. A long kit must not
        // refuse a fold that leaves channel 10 alone. All's span grid is that same length.
        let walking = hold ? notes.filter { $0.channel != drumChannel } : notes
        let walkingHorizon = hold ? ScoreFold.horizon(notes: walking, tracks: tracks) : horizon
        if let limit = limitMessage(notes: walking, horizon: walkingHorizon, unit: unit, spanTicks: span, holdDrums: hold) {
            throw FoldError(message: limit)
        }
        let plan = try Curve.plan(key: key, passes: passes)
        let turns = reverseRight && unit.usesSpan
        let pedal = walkPedal && unit.usesSpan
        let folded = try apply(
            notes: notes,
            tracks: tracks,
            passes: plan,
            unit: unit,
            spanTicks: span,
            horizon: horizon,
            reverseRight: turns,
            holdDrums: hold,
            walkPedal: pedal,
            reverse: reverse,
            onPass: onPass
        )
        // All measures its spans after the note and tick have moved, so the
        // stored length is the one the span stage used, not the length we started with.
        let mark = FoldMark(
            unit: unit,
            spanTicks: unit.usesSpan ? span : 1,
            passes: plan.count,
            keyed: !key.isEmpty,
            reverseRight: turns,
            automatic: passes == nil && !key.isEmpty,
            holdDrums: hold,
            walkPedal: pedal,
            division: division,
            format: format,
            segments: segments(notes: notes, horizon: folded.horizon, unit: unit, spanTicks: span),
            horizon: folded.horizon,
            crc: NoteCRC.hash(folded.notes)
        )
        return (folded.notes, folded.tracks, mark)
    }

    static func restore(
        notes: [Note],
        tracks: [[FixedEvent]],
        format: Int,
        division: Int,
        mark: FoldMark,
        phrase: String,
        onPass: ((Int, Int) -> Void)? = nil
    ) throws -> [Note] {
        try restoring(
            notes: notes,
            tracks: tracks,
            format: format,
            division: division,
            mark: mark,
            phrase: phrase,
            onPass: onPass
        ).notes
    }

    /// The notes undone, and the controllers put back when the pedal walked.
    static func restoring(
        notes: [Note],
        tracks: [[FixedEvent]],
        format: Int,
        division: Int,
        mark: FoldMark,
        phrase: String,
        onPass: ((Int, Int) -> Void)? = nil
    ) throws -> (notes: [Note], tracks: [[FixedEvent]]) {
        if mark.keyed != !phrase.isEmpty {
            throw FoldError(message: mark.keyed
                ? "This fold used a phrase."
                : "This fold used no phrase. Clear the phrase and restore again.")
        }
        guard mark.division == division, mark.format == format else {
            throw FoldError(message: "The fold note does not match this file.")
        }
        guard mark.crc == NoteCRC.hash(notes) else {
            throw FoldError(message: "The fold note does not match the notes. The file still plays.")
        }
        // The horizon is the length the fold used. Moving a long note past the
        // old end does not change it, or the same spans could not be found again.
        guard segments(notes: notes, horizon: mark.horizon, unit: mark.unit, spanTicks: mark.spanTicks) == mark.segments else {
            throw FoldError(message: "The fold note does not match this file.")
        }
        let plan = try Curve.plan(key: phrase, passes: mark.automatic ? nil : mark.passes)
        let walked = try apply(
            notes: notes,
            tracks: tracks,
            passes: plan,
            unit: mark.unit,
            spanTicks: mark.spanTicks,
            horizon: mark.horizon,
            reverseRight: mark.reverseRight,
            holdDrums: mark.holdDrums,
            walkPedal: mark.walkPedal,
            reverse: true,
            onPass: onPass
        )
        return (walked.notes, walked.tracks)
    }

    // MARK: - Apply

    private struct Body {
        var pitch: UInt8
        var velocity: UInt8
        var offVelocity: UInt8
        var duration: Int
    }

    private static func apply(
        notes: [Note],
        tracks: [[FixedEvent]],
        passes: [Curve.Pass],
        unit: ScoreUnit,
        spanTicks: Int,
        horizon: Int,
        reverseRight: Bool,
        holdDrums: Bool,
        walkPedal: Bool,
        reverse: Bool,
        onPass: ((Int, Int) -> Void)?
    ) throws -> (notes: [Note], tracks: [[FixedEvent]], horizon: Int) {
        switch unit {
        case .note:
            return (try foldNotes(notes, passes: passes, holdDrums: holdDrums, reverse: reverse, onPass: onPass), tracks, horizon)
        case .split:
            return (try foldSplit(notes, passes: passes, holdDrums: holdDrums, reverse: reverse, onPass: onPass), tracks, horizon)
        case .tick:
            return (try foldTicks(notes, passes: passes, reverse: reverse, onPass: onPass), tracks, horizon)
        case .span:
            let spanned = try foldSpans(
                notes,
                tracks: tracks,
                passes: passes,
                span: spanTicks,
                horizon: horizon,
                reverseRight: reverseRight,
                walkPedal: walkPedal,
                reverse: reverse,
                onPass: onPass
            )
            return (spanned.notes, spanned.tracks, horizon)
        case .all:
            return try foldAll(
                notes,
                tracks: tracks,
                passes: passes,
                span: spanTicks,
                horizon: horizon,
                reverseRight: reverseRight,
                holdDrums: holdDrums,
                walkPedal: walkPedal,
                reverse: reverse,
                onPass: onPass
            )
        }
    }

    /// Note, then tick, then span. Undo runs the other way. The span grid is the
    /// length after the note and tick have moved. That length is what Restore is given.
    /// When the kit is held, channel 10 is copied through and the grid ignores it.
    private static func foldAll(
        _ notes: [Note],
        tracks: [[FixedEvent]],
        passes: [Curve.Pass],
        span: Int,
        horizon: Int,
        reverseRight: Bool,
        holdDrums: Bool,
        walkPedal: Bool,
        reverse: Bool,
        onPass: ((Int, Int) -> Void)?
    ) throws -> (notes: [Note], tracks: [[FixedEvent]], horizon: Int) {
        let kit = holdDrums ? notes.filter { $0.channel == drumChannel } : []
        var current = holdDrums ? notes.filter { $0.channel != drumChannel } : notes
        if reverse {
            let spanned = try foldSpans(
                current,
                tracks: tracks,
                passes: passes,
                span: span,
                horizon: horizon,
                reverseRight: reverseRight,
                walkPedal: walkPedal,
                reverse: true,
                onPass: onPass
            )
            current = try foldTicks(spanned.notes, passes: passes, reverse: true, onPass: onPass)
            current = try foldNotes(current, passes: passes, holdDrums: false, reverse: true, onPass: onPass)
            return (current + kit, spanned.tracks, horizon)
        }
        current = try foldNotes(current, passes: passes, holdDrums: false, reverse: false, onPass: onPass)
        current = try foldTicks(current, passes: passes, reverse: false, onPass: onPass)
        let spanHorizon = ScoreFold.horizon(notes: current, tracks: tracks)
        if let limit = limitMessage(notes: current, horizon: spanHorizon, unit: .span, spanTicks: span) {
            throw FoldError(message: limit)
        }
        let spanned = try foldSpans(
            current,
            tracks: tracks,
            passes: passes,
            span: span,
            horizon: spanHorizon,
            reverseRight: reverseRight,
            walkPedal: walkPedal,
            reverse: false,
            onPass: onPass
        )
        return (spanned.notes + kit, spanned.tracks, spanHorizon)
    }

    /// Pitch, velocity, and duration move. The start, the track, and the channel stay.
    /// Channel 0 keeps the phrase. Each odd channel walks the same passes with the fold turned over.
    /// Channel 10 stays when the fold says so. A snare would otherwise become some other drum.
    private static func foldNotes(
        _ notes: [Note],
        passes: [Curve.Pass],
        holdDrums: Bool,
        reverse: Bool,
        onPass: ((Int, Int) -> Void)?
    ) throws -> [Note] {
        let channels = Array(Set(notes.map(\.channel))).sorted()
        var slots: [UInt8: [Note]] = [:]
        var bodies: [UInt8: [Body]] = [:]
        for channel in channels {
            let group = notes.filter { $0.channel == channel }.sorted(by: slotOrder)
            slots[channel] = group
            bodies[channel] = group.map {
                Body(pitch: $0.pitch, velocity: $0.velocity, offVelocity: $0.offVelocity, duration: $0.duration)
            }
        }
        let sequence = reverse ? Array(passes.reversed()) : passes
        for (offset, pass) in sequence.enumerated() {
            onPass?(offset + 1, sequence.count)
            for channel in channels {
                if holdDrums, channel == drumChannel { continue }
                guard var current = bodies[channel], current.count > 1 else { continue }
                let shaped = channel % 2 == 0 ? pass : mirror(pass)
                let order = try Curve.segmentOrder(count: current.count, pass: shaped)
                current = moved(current, order: order, reverse: reverse)
                bodies[channel] = current
            }
        }
        var result: [Note] = []
        result.reserveCapacity(notes.count)
        for channel in channels {
            guard let group = slots[channel], let folded = bodies[channel] else { continue }
            for index in group.indices {
                var note = group[index]
                let body = folded[index]
                note.pitch = body.pitch
                note.velocity = body.velocity
                note.offVelocity = body.offVelocity
                note.duration = body.duration
                result.append(note)
            }
        }
        return result
    }

    /// Pitches follow the phrase. Durations follow the mirror. Attacks stay on their slots.
    /// Velocity stays with the pitch. The release stays with the duration.
    /// Channel 10 stays when the fold says so.
    private static func foldSplit(
        _ notes: [Note],
        passes: [Curve.Pass],
        holdDrums: Bool,
        reverse: Bool,
        onPass: ((Int, Int) -> Void)?
    ) throws -> [Note] {
        struct Melody {
            var pitch: UInt8
            var velocity: UInt8
        }
        struct Rhythm {
            var duration: Int
            var offVelocity: UInt8
        }
        let channels = Array(Set(notes.map(\.channel))).sorted()
        var slots: [UInt8: [Note]] = [:]
        var melodies: [UInt8: [Melody]] = [:]
        var rhythms: [UInt8: [Rhythm]] = [:]
        for channel in channels {
            let group = notes.filter { $0.channel == channel }.sorted(by: slotOrder)
            slots[channel] = group
            melodies[channel] = group.map { Melody(pitch: $0.pitch, velocity: $0.velocity) }
            rhythms[channel] = group.map { Rhythm(duration: $0.duration, offVelocity: $0.offVelocity) }
        }
        let sequence = reverse ? Array(passes.reversed()) : passes
        for (offset, pass) in sequence.enumerated() {
            onPass?(offset + 1, sequence.count)
            for channel in channels {
                if holdDrums, channel == drumChannel { continue }
                guard var melody = melodies[channel], melody.count > 1, var rhythm = rhythms[channel] else { continue }
                let phraseOrder = try Curve.segmentOrder(count: melody.count, pass: pass)
                let mirrorOrder = try Curve.segmentOrder(count: rhythm.count, pass: mirror(pass))
                melody = moved(melody, order: phraseOrder, reverse: reverse)
                rhythm = moved(rhythm, order: mirrorOrder, reverse: reverse)
                melodies[channel] = melody
                rhythms[channel] = rhythm
            }
        }
        var result: [Note] = []
        result.reserveCapacity(notes.count)
        for channel in channels {
            guard let group = slots[channel], let melody = melodies[channel], let rhythm = rhythms[channel] else { continue }
            for index in group.indices {
                var note = group[index]
                note.pitch = melody[index].pitch
                note.velocity = melody[index].velocity
                note.duration = rhythm[index].duration
                note.offVelocity = rhythm[index].offVelocity
                result.append(note)
            }
        }
        return result
    }

    /// One moment is one segment. Notes that share a start stay together and take a new start.
    private static func foldTicks(
        _ notes: [Note],
        passes: [Curve.Pass],
        reverse: Bool,
        onPass: ((Int, Int) -> Void)?
    ) throws -> [Note] {
        let starts = Array(Set(notes.map(\.start))).sorted()
        guard starts.count > 1 else {
            let sequence = reverse ? Array(passes.reversed()) : passes
            for (offset, _) in sequence.enumerated() {
                onPass?(offset + 1, sequence.count)
            }
            return notes
        }
        var groups: [[Note]] = starts.map { start in
            notes.filter { $0.start == start }.sorted(by: chordOrder)
        }
        let sequence = reverse ? Array(passes.reversed()) : passes
        for (offset, pass) in sequence.enumerated() {
            onPass?(offset + 1, sequence.count)
            let order = try Curve.segmentOrder(count: groups.count, pass: pass)
            groups = moved(groups, order: order, reverse: reverse)
        }
        var result: [Note] = []
        result.reserveCapacity(notes.count)
        for index in groups.indices {
            let start = starts[index]
            for var note in groups[index] {
                note.start = start
                result.append(note)
            }
        }
        return result
    }

    private struct PedalStamp {
        var track: Int
        var index: Int
        var tick: Int
    }

    /// Sustain (CC 64), expression (CC 11), and pitch bend. Other messages stay.
    private static func isPedal(_ message: MIDIMessage) -> Bool {
        guard case .channel(let status, let data) = message else { return false }
        switch status & 0xF0 {
        case 0xE0:
            return true
        case 0xB0:
            return data.count >= 2 && (data[0] == 11 || data[0] == 64)
        default:
            return false
        }
    }

    /// Equal spans of the timeline trade places. A remainder shorter than one span stays at the end.
    /// A right turn mirrors each attack inside that span. Doing it again puts the attack back.
    /// When the pedal walks, sustain, expression, and pitch bend in a span use that same move.
    private static func foldSpans(
        _ notes: [Note],
        tracks: [[FixedEvent]],
        passes: [Curve.Pass],
        span: Int,
        horizon: Int,
        reverseRight: Bool,
        walkPedal: Bool,
        reverse: Bool,
        onPass: ((Int, Int) -> Void)?
    ) throws -> (notes: [Note], tracks: [[FixedEvent]]) {
        let layout = spanLayout(horizon: horizon, span: span)
        let tailStart = layout.units * layout.block
        var spans = Array(repeating: [Note](), count: layout.units)
        var tail: [Note] = []
        for note in notes {
            if layout.units == 0 || note.start >= tailStart {
                tail.append(note)
            } else {
                let index = note.start / layout.block
                if spans.indices.contains(index) {
                    spans[index].append(note)
                } else {
                    tail.append(note)
                }
            }
        }
        var pedalSpans = Array(repeating: [PedalStamp](), count: layout.units)
        var pedalTail: [PedalStamp] = []
        if walkPedal {
            for (track, events) in tracks.enumerated() {
                for (index, event) in events.enumerated() where isPedal(event.message) {
                    let pedal = PedalStamp(track: track, index: index, tick: event.tick)
                    if layout.units == 0 || event.tick >= tailStart {
                        pedalTail.append(pedal)
                    } else {
                        let slot = event.tick / layout.block
                        if pedalSpans.indices.contains(slot) {
                            pedalSpans[slot].append(pedal)
                        } else {
                            pedalTail.append(pedal)
                        }
                    }
                }
            }
        }
        let sequence = reverse ? Array(passes.reversed()) : passes
        let spin = reverseRight && layout.block > 1
        func written() -> (notes: [Note], tracks: [[FixedEvent]]) {
            var rebuilt = tracks
            if walkPedal {
                for pedal in pedalSpans.flatMap({ $0 }) + pedalTail {
                    rebuilt[pedal.track][pedal.index].tick = pedal.tick
                }
            }
            return (spans.flatMap { $0 } + tail, rebuilt)
        }
        guard layout.units > 1 else {
            guard layout.units == 1, spin else {
                for (offset, _) in sequence.enumerated() {
                    onPass?(offset + 1, sequence.count)
                }
                return (notes, tracks)
            }
            for (offset, pass) in sequence.enumerated() {
                onPass?(offset + 1, sequence.count)
                guard playsBackward(pass, segment: 0) else { continue }
                spans[0] = relocate(spans[0], from: 0, to: 0, flip: true, block: layout.block)
                if walkPedal {
                    pedalSpans[0] = relocatePedal(pedalSpans[0], from: 0, to: 0, flip: true, block: layout.block)
                }
            }
            return written()
        }
        for (offset, pass) in sequence.enumerated() {
            onPass?(offset + 1, sequence.count)
            let order = try Curve.segmentOrder(count: layout.units, pass: pass)
            let backward: [Bool]? = spin ? (0..<layout.units).map { playsBackward(pass, segment: $0) } : nil
            var next = Array(repeating: [Note](), count: layout.units)
            var nextPedal = Array(repeating: [PedalStamp](), count: layout.units)
            if reverse {
                for rank in 0..<layout.units {
                    let segment = Int(order[rank])
                    let flip = backward?[segment] == true
                    next[segment] = relocate(spans[rank], from: rank, to: segment, flip: flip, block: layout.block)
                    if walkPedal {
                        nextPedal[segment] = relocatePedal(pedalSpans[rank], from: rank, to: segment, flip: flip, block: layout.block)
                    }
                }
            } else {
                for rank in 0..<layout.units {
                    let segment = Int(order[rank])
                    let flip = backward?[segment] == true
                    next[rank] = relocate(spans[segment], from: segment, to: rank, flip: flip, block: layout.block)
                    if walkPedal {
                        nextPedal[rank] = relocatePedal(pedalSpans[segment], from: segment, to: rank, flip: flip, block: layout.block)
                    }
                }
            }
            spans = next
            if walkPedal { pedalSpans = nextPedal }
        }
        return written()
    }

    private static func relocate(_ notes: [Note], from: Int, to: Int, flip: Bool, block: Int) -> [Note] {
        notes.map { note in
            var note = note
            note.start = place(tick: note.start, from: from, to: to, flip: flip, block: block)
            return note
        }
    }

    private static func relocatePedal(
        _ pedals: [PedalStamp],
        from: Int,
        to: Int,
        flip: Bool,
        block: Int
    ) -> [PedalStamp] {
        pedals.map { pedal in
            var pedal = pedal
            pedal.tick = place(tick: pedal.tick, from: from, to: to, flip: flip, block: block)
            return pedal
        }
    }

    private static func place(tick: Int, from: Int, to: Int, flip: Bool, block: Int) -> Int {
        guard block > 0 else { return tick }
        let offset = tick - from * block
        let landed = flip ? (block - 1 - offset) : offset
        return to * block + min(max(0, landed), block - 1)
    }

    private static func moved<T>(_ values: [T], order: [UInt32], reverse: Bool) -> [T] {
        guard values.count == order.count, values.count > 1 else { return values }
        var next = values
        if reverse {
            for rank in 0..<values.count {
                next[Int(order[rank])] = values[rank]
            }
        } else {
            for rank in 0..<values.count {
                next[rank] = values[Int(order[rank])]
            }
        }
        return next
    }

    private static func mirror(_ pass: Curve.Pass) -> Curve.Pass {
        Curve.Pass(fold: -pass.fold, heading: pass.heading, skip: pass.skip, view: pass.view)
    }

    /// The turn after this segment. Right on the page reads the span from its far end.
    private static func playsBackward(_ pass: Curve.Pass, segment: Int) -> Bool {
        let turn = Curve.paperTurn(pass.skip &+ UInt64(segment) &+ 1)
        return pass.fold * turn == -1
    }

    private static func slotOrder(_ lhs: Note, _ rhs: Note) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.track != rhs.track { return lhs.track < rhs.track }
        if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
        return lhs.pitch < rhs.pitch
    }

    private static func chordOrder(_ lhs: Note, _ rhs: Note) -> Bool {
        if lhs.track != rhs.track { return lhs.track < rhs.track }
        if lhs.channel != rhs.channel { return lhs.channel < rhs.channel }
        if lhs.sequence != rhs.sequence { return lhs.sequence < rhs.sequence }
        return lhs.pitch < rhs.pitch
    }
}
