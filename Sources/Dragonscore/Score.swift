import Foundation

struct ScoreError: Error, Equatable, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

struct Note: Equatable {
    var track: Int
    var channel: UInt8
    var pitch: UInt8
    var velocity: UInt8
    var offVelocity: UInt8
    var start: Int
    var duration: Int
    var sequence: Int
}

struct TempoMark: Equatable {
    var tick: Int
    var microsecondsPerQuarter: Int
}

enum MIDIMessage: Equatable {
    case channel(status: UInt8, data: [UInt8])
    case meta(type: UInt8, data: [UInt8])
    case sysex(status: UInt8, data: [UInt8])
}

struct FixedEvent: Equatable {
    var tick: Int
    var sequence: Int
    var message: MIDIMessage
}

struct Score: Equatable {
    var format: Int
    var ticksPerQuarter: Int
    var tracks: [[FixedEvent]]
    var name: String
    var numerator: Int
    var denominator: Int
    var tempos: [TempoMark]

    var openingMicroseconds: Int {
        if let atStart = tempos.first(where: { $0.tick == 0 }) {
            return atStart.microsecondsPerQuarter
        }
        return tempos.first?.microsecondsPerQuarter ?? 500_000
    }

    var tempoChanges: Bool {
        Set(tempos.map(\.microsecondsPerQuarter)).count > 1
    }
}

struct LoadedScore: Equatable {
    var score: Score
    var notes: [Note]
    var mark: FoldMark?
    /// False when a fold note is present but the notes, the division, or the length do not match it.
    var markMatches: Bool
}

enum MIDIScore {
    static func load(url: URL) throws -> LoadedScore {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values.isDirectory == true {
            throw ScoreError(message: "That is a folder. Open a MIDI file.")
        }
        if let size = values.fileSize, size > AppInfo.maxFileBytes {
            throw ScoreError(message: "That MIDI file is larger than \(AppInfo.grouped(AppInfo.maxFileBytes)) bytes.")
        }
        let data = try Data(contentsOf: url)
        if data.count > AppInfo.maxFileBytes {
            throw ScoreError(message: "That MIDI file is larger than \(AppInfo.grouped(AppInfo.maxFileBytes)) bytes.")
        }
        var loaded = try parse(data: data)
        if loaded.score.name.isEmpty {
            loaded.score.name = url.deletingPathExtension().lastPathComponent
        }
        return loaded
    }

    static func parse(data: Data) throws -> LoadedScore {
        var reader = Reader(data: data)
        guard try reader.ascii(4) == "MThd" else {
            throw ScoreError(message: "This is not a MIDI file.")
        }
        let headerLength = Int(try reader.u32())
        guard headerLength >= 6 else { throw ScoreError(message: "The MIDI file is incomplete.") }
        let format = Int(try reader.u16())
        let trackCount = Int(try reader.u16())
        let division = try reader.u16()
        if headerLength > 6 { try reader.skip(headerLength - 6) }
        guard division & 0x8000 == 0 else {
            throw ScoreError(message: "SMPTE time is not supported.")
        }
        let ticksPerQuarter = Int(division)
        guard ticksPerQuarter > 0 else { throw ScoreError(message: "The MIDI file is incomplete.") }
        guard format == 0 || format == 1 else {
            throw ScoreError(message: "Format 2 MIDI is a set of separate sequences. Save it as format 0 or 1 and open it again.")
        }

        var tempos: [TempoMark] = []
        var numerator = 4
        var denominator = 4
        var name = ""
        var sawMeter = false
        var mark: FoldMark?
        var ties = NoteTies(groups: [])
        var tiesReadable = true
        var rawTracks: [[Raw]] = []
        rawTracks.reserveCapacity(trackCount)

        for _ in 0..<trackCount {
            guard reader.remaining >= 8 else { throw ScoreError(message: "The MIDI file is incomplete.") }
            guard try reader.ascii(4) == "MTrk" else {
                throw ScoreError(message: "The MIDI file is incomplete.")
            }
            let trackLength = Int(try reader.u32())
            guard trackLength >= 0, reader.remaining >= trackLength else {
                throw ScoreError(message: "The MIDI file is incomplete.")
            }
            let trackEnd = reader.offset + trackLength
            let parsed = try parseTrack(reader: &reader, trackEnd: trackEnd)
            if reader.offset < trackEnd {
                try reader.skip(trackEnd - reader.offset)
            }
            rawTracks.append(parsed.raw)
            if !sawMeter, let meter = parsed.meter {
                numerator = meter.numerator
                denominator = meter.denominator
                sawMeter = true
            }
            tempos.append(contentsOf: parsed.tempos)
            if name.isEmpty, let title = parsed.title, !title.isEmpty {
                name = title
            }
            if mark == nil, let found = parsed.mark {
                mark = found
                ties = parsed.ties
                tiesReadable = parsed.tiesReadable
            }
        }
        let assembled = assemble(raws: rawTracks, ties: ties, readable: tiesReadable)
        let tracks = assembled.events
        let notes = assembled.notes
        tempos.sort { lhs, rhs in
            if lhs.tick != rhs.tick { return lhs.tick < rhs.tick }
            return lhs.microsecondsPerQuarter < rhs.microsecondsPerQuarter
        }

        let score = Score(
            format: format,
            ticksPerQuarter: ticksPerQuarter,
            tracks: tracks,
            name: name,
            numerator: max(1, numerator),
            denominator: max(1, denominator),
            tempos: tempos
        )
        let matches = mark.map { note in
            assembled.held
                && note.division == ticksPerQuarter
                && note.format == format
                && note.crc == NoteCRC.hash(notes)
                && note.segments == ScoreFold.segments(
                    notes: notes,
                    horizon: note.horizon,
                    unit: note.unit,
                    spanTicks: note.spanTicks
                )
        } ?? false
        return LoadedScore(score: score, notes: notes, mark: mark, markMatches: matches)
    }

    static func encode(score: Score, notes: [Note], mark: FoldMark?, includeNote: Bool) throws -> Data {
        guard score.format == 0 || score.format == 1 else {
            throw ScoreError(message: "Format 2 MIDI is a set of separate sequences. Save it as format 0 or 1 and open it again.")
        }
        guard score.ticksPerQuarter > 0, score.ticksPerQuarter < 0x8000 else {
            throw ScoreError(message: "That score has no time division.")
        }
        var trackCount = score.tracks.count
        if trackCount == 0 { trackCount = 1 }
        var byTrack = Array(repeating: [OutEvent](), count: trackCount)
        for (index, events) in score.tracks.enumerated() where index < trackCount {
            for event in events {
                guard event.tick >= 0 else { continue }
                byTrack[index].append(OutEvent(
                    tick: event.tick,
                    rank: 1,
                    sequence: event.sequence,
                    bytes: encode(event.message)
                ))
            }
        }
        for note in notes {
            guard note.track >= 0 else {
                throw ScoreError(message: "A note names a track this file does not have.")
            }
            if note.track >= byTrack.count {
                throw ScoreError(message: "A note names a track this file does not have.")
            }
            let channel = note.channel & 0x0F
            let pitch = note.pitch & 0x7F
            let velocity = note.velocity & 0x7F
            let offVelocity = note.offVelocity & 0x7F
            let start = max(0, note.start)
            let end = start + max(0, note.duration)
            byTrack[note.track].append(OutEvent(
                tick: start,
                rank: attackRank,
                sequence: note.sequence,
                bytes: [0x90 | channel, pitch, velocity == 0 ? 1 : velocity]
            ))
            // A zero-length note releases after the note-ons at this tick, so the
            // parser still pairs it with the note that just started.
            byTrack[note.track].append(OutEvent(
                tick: end,
                rank: releaseRank(duration: note.duration),
                sequence: note.sequence,
                bytes: [0x80 | channel, pitch, offVelocity]
            ))
        }
        if includeNote, let mark {
            let payload = FoldNote.encode(mark, ties: NoteTies.capture(notes))
            byTrack[0].append(OutEvent(
                tick: 0,
                rank: -1,
                sequence: Int.min,
                bytes: encode(.meta(type: 0x7F, data: payload))
            ))
        }

        var body = Data()
        for track in byTrack {
            let chunk = try trackChunk(track)
            body.append(contentsOf: chunk)
        }
        var data = Data()
        data.append(contentsOf: Array("MThd".utf8))
        data.append(contentsOf: be32(6))
        data.append(contentsOf: be16(score.format))
        data.append(contentsOf: be16(trackCount))
        data.append(contentsOf: be16(score.ticksPerQuarter))
        data.append(body)
        return data
    }

    static func write(_ data: Data, to url: URL, replacing opened: URL?) throws {
        if let opened, sameFile(url, opened) {
            throw ScoreError(message: "Dragonscore leaves the original file alone.")
        }
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temp = folder.appendingPathComponent(".dragonscore-\(UUID().uuidString).tmp")
        try data.write(to: temp, options: .atomic)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw ScoreError(message: "Couldn't write \(url.lastPathComponent).")
        }
    }

    static func sameFile(_ left: URL, _ right: URL) -> Bool {
        let a = left.standardizedFileURL.resolvingSymlinksInPath()
        let b = right.standardizedFileURL.resolvingSymlinksInPath()
        if a == b { return true }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let idA = try? a.resourceValues(forKeys: keys).fileResourceIdentifier,
              let idB = try? b.resourceValues(forKeys: keys).fileResourceIdentifier else {
            return false
        }
        return (idA as AnyObject).isEqual(idB)
    }

    static func ticks(for choice: SpanChoice, score: Score) -> Int {
        let quarter = max(1, score.ticksPerQuarter)
        switch choice {
        case .eighth:
            return max(1, quarter / 2)
        case .quarter:
            return quarter
        case .half:
            return quarter * 2
        case .bar:
            let beat = max(1, quarter * 4 / max(score.denominator, 1))
            return max(1, max(score.numerator, 1) * beat)
        }
    }

    static func choice(matching ticks: Int, score: Score) -> SpanChoice? {
        for choice in SpanChoice.allCases where Self.ticks(for: choice, score: score) == ticks {
            return choice
        }
        return nil
    }

    // MARK: - Track parse

    private enum RawKind {
        case noteOn(channel: UInt8, pitch: UInt8, velocity: UInt8)
        case noteOff(channel: UInt8, pitch: UInt8, velocity: UInt8)
        case message(MIDIMessage)
    }

    private struct Raw {
        var tick: Int
        var sequence: Int
        var kind: RawKind
    }

    /// Same ranks the writer sorts by. The pairing table uses this order.
    static let attackRank = 2

    static func releaseRank(duration: Int) -> Int {
        duration == 0 ? 3 : 0
    }

    private struct TrackParse {
        var raw: [Raw]
        var tempos: [TempoMark]
        var meter: (numerator: Int, denominator: Int)?
        var title: String?
        var mark: FoldMark?
        var ties: NoteTies
        var tiesReadable: Bool
    }

    private static func parseTrack(reader: inout Reader, trackEnd: Int) throws -> TrackParse {
        var tick = 0
        var running: UInt8 = 0
        var sequence = 0
        var raw: [Raw] = []
        var meter: (numerator: Int, denominator: Int)?
        var title: String?
        var tempos: [TempoMark] = []
        var mark: FoldMark?
        var ties = NoteTies(groups: [])
        var tiesReadable = true

        while reader.offset < trackEnd {
            let delta = try reader.vlq()
            if tick > Int.max - delta { throw ScoreError(message: "That score is too long for this curve.") }
            tick += delta
            guard reader.offset < trackEnd else { break }
            var status = try reader.peek()
            if status < 0x80 {
                // A byte below 0x80 continues the previous channel message.
                // Meta and system events do not replace that remembered status.
                guard running >= 0x80 else { throw ScoreError(message: "The MIDI file is incomplete.") }
                status = running
            } else {
                _ = try reader.u8()
                if status < 0xF0 {
                    running = status
                }
            }

            if status == 0xFF {
                let type = try reader.u8()
                let length = try reader.vlq()
                let payload = try reader.bytes(length)
                if type == 0x2F { break }
                if type == 0x7F, let note = FoldNote.decode(Data(payload)), mark == nil {
                    mark = note.mark
                    ties = note.ties
                    tiesReadable = note.tiesReadable
                    continue
                }
                if type == 0x7F, FoldNote.decode(Data(payload)) != nil {
                    continue
                }
                if type == 0x51, payload.count == 3 {
                    let microseconds = (Int(payload[0]) << 16) | (Int(payload[1]) << 8) | Int(payload[2])
                    if microseconds > 0 {
                        tempos.append(TempoMark(tick: tick, microsecondsPerQuarter: microseconds))
                    }
                } else if type == 0x58, payload.count >= 2, meter == nil {
                    let power = Int(payload[1])
                    if (0...8).contains(power) {
                        meter = (max(1, Int(payload[0])), 1 << power)
                    }
                } else if type == 0x03, title == nil {
                    title = decodeText(payload)
                }
                raw.append(Raw(tick: tick, sequence: sequence, kind: .message(.meta(type: type, data: payload))))
                sequence += 1
                continue
            }

            if status == 0xF0 || status == 0xF7 {
                let length = try reader.vlq()
                let payload = try reader.bytes(length)
                raw.append(Raw(tick: tick, sequence: sequence, kind: .message(.sysex(status: status, data: payload))))
                sequence += 1
                continue
            }

            guard let length = channelLength(status) else {
                throw ScoreError(message: "The MIDI file is incomplete.")
            }
            let data = try reader.bytes(length)
            let channel = status & 0x0F
            let kind = status >> 4
            if kind == 0x8 || (kind == 0x9 && (data.count < 2 || data[1] == 0)) {
                let velocity: UInt8 = kind == 0x8 && data.count > 1 ? data[1] : 0
                raw.append(Raw(
                    tick: tick,
                    sequence: sequence,
                    kind: .noteOff(channel: channel, pitch: data.first ?? 0, velocity: velocity)
                ))
            } else if kind == 0x9, data.count > 1 {
                raw.append(Raw(
                    tick: tick,
                    sequence: sequence,
                    kind: .noteOn(channel: channel, pitch: data[0], velocity: data[1])
                ))
            } else {
                raw.append(Raw(tick: tick, sequence: sequence, kind: .message(.channel(status: status, data: data))))
            }
            sequence += 1
        }

        return TrackParse(
            raw: raw,
            tempos: tempos,
            meter: meter,
            title: title,
            mark: mark,
            ties: ties,
            tiesReadable: tiesReadable
        )
    }

    private struct Assembly {
        var notes: [Note]
        var events: [[FixedEvent]]
        var held: Bool
    }

    private struct Attack {
        var tick: Int
        var sequence: Int
        var velocity: UInt8
    }

    private struct Release {
        var tick: Int
        var velocity: UInt8
    }

    /// Pair releases in file order unless the fold note names a permutation for that pitch.
    private static func assemble(raws: [[Raw]], ties: NoteTies, readable: Bool) -> Assembly {
        func inFileOrder() -> (notes: [Note], events: [[FixedEvent]]) {
            var notes: [Note] = []
            var events: [[FixedEvent]] = []
            for (track, raw) in raws.enumerated() {
                let paired = pairInFileOrder(raw, track: track)
                notes.append(contentsOf: paired.notes)
                events.append(paired.events)
            }
            return (notes, events)
        }
        guard readable else {
            let plain = inFileOrder()
            return Assembly(notes: plain.notes, events: plain.events, held: false)
        }
        if ties.groups.isEmpty {
            let plain = inFileOrder()
            return Assembly(notes: plain.notes, events: plain.events, held: true)
        }
        if ties.groups.contains(where: { $0.track < 0 || $0.track >= raws.count }) {
            let plain = inFileOrder()
            return Assembly(notes: plain.notes, events: plain.events, held: false)
        }
        var notes: [Note] = []
        var events: [[FixedEvent]] = []
        for (track, raw) in raws.enumerated() {
            let mine = ties.groups.filter { $0.track == track }
            if mine.isEmpty {
                let paired = pairInFileOrder(raw, track: track)
                notes.append(contentsOf: paired.notes)
                events.append(paired.events)
                continue
            }
            guard let paired = pairWithTies(raw, track: track, groups: mine) else {
                let plain = inFileOrder()
                return Assembly(notes: plain.notes, events: plain.events, held: false)
            }
            notes.append(contentsOf: paired.notes)
            events.append(paired.events)
        }
        return Assembly(notes: notes, events: events, held: true)
    }

    private static func pairInFileOrder(_ raw: [Raw], track: Int) -> (notes: [Note], events: [FixedEvent]) {
        var events: [FixedEvent] = []
        var notes: [Note] = []
        var open: [UInt16: [(tick: Int, velocity: UInt8, sequence: Int)]] = [:]
        var lastTick = 0
        for item in raw {
            lastTick = max(lastTick, item.tick)
            switch item.kind {
            case .noteOn(let channel, let pitch, let velocity):
                let key = noteKey(channel, pitch)
                open[key, default: []].append((item.tick, velocity, item.sequence))
            case .noteOff(let channel, let pitch, let velocity):
                let key = noteKey(channel, pitch)
                if var queue = open[key], !queue.isEmpty {
                    let first = queue.removeFirst()
                    open[key] = queue.isEmpty ? nil : queue
                    let duration = item.tick - first.tick
                    guard duration >= 0 else { continue }
                    notes.append(Note(
                        track: track,
                        channel: channel,
                        pitch: pitch & 0x7F,
                        velocity: first.velocity & 0x7F,
                        offVelocity: velocity & 0x7F,
                        start: first.tick,
                        duration: duration,
                        sequence: first.sequence
                    ))
                } else {
                    events.append(FixedEvent(
                        tick: item.tick,
                        sequence: item.sequence,
                        message: .channel(status: 0x80 | channel, data: [pitch & 0x7F, velocity & 0x7F])
                    ))
                }
            case .message(let message):
                events.append(FixedEvent(tick: item.tick, sequence: item.sequence, message: message))
            }
        }
        for (key, queue) in open {
            let channel = UInt8(key >> 8)
            let pitch = UInt8(key & 0xFF)
            for item in queue {
                let end = max(item.tick + 1, lastTick)
                notes.append(Note(
                    track: track,
                    channel: channel,
                    pitch: pitch,
                    velocity: item.velocity & 0x7F,
                    offVelocity: 0,
                    start: item.tick,
                    duration: end - item.tick,
                    sequence: item.sequence
                ))
            }
        }
        return (notes, events)
    }

    /// Nil when a saved permutation does not match the attacks and releases on this track.
    private static func pairWithTies(
        _ raw: [Raw],
        track: Int,
        groups: [NoteTies.Group]
    ) -> (notes: [Note], events: [FixedEvent])? {
        var byKey: [PitchKey: NoteTies.Group] = [:]
        for group in groups {
            let key = PitchKey(track: track, channel: group.channel & 0x0F, pitch: group.pitch & 0x7F)
            if byKey.updateValue(group, forKey: key) != nil { return nil }
        }
        var attacks: [PitchKey: [Attack]] = [:]
        var releases: [PitchKey: [Release]] = [:]
        var rest: [Raw] = []
        for item in raw {
            switch item.kind {
            case .noteOn(let channel, let pitch, let velocity):
                let key = PitchKey(track: track, channel: channel & 0x0F, pitch: pitch & 0x7F)
                if byKey[key] != nil {
                    attacks[key, default: []].append(Attack(
                        tick: item.tick,
                        sequence: item.sequence,
                        velocity: velocity
                    ))
                } else {
                    rest.append(item)
                }
            case .noteOff(let channel, let pitch, let velocity):
                let key = PitchKey(track: track, channel: channel & 0x0F, pitch: pitch & 0x7F)
                if byKey[key] != nil {
                    releases[key, default: []].append(Release(tick: item.tick, velocity: velocity))
                } else {
                    rest.append(item)
                }
            case .message:
                rest.append(item)
            }
        }
        let plain = pairInFileOrder(rest, track: track)
        var notes = plain.notes
        for group in groups {
            let key = PitchKey(track: track, channel: group.channel & 0x0F, pitch: group.pitch & 0x7F)
            let ons = attacks[key] ?? []
            let offs = releases[key] ?? []
            guard ons.count == group.closes.count, offs.count == group.closes.count else { return nil }
            for (offset, attackIndex) in group.closes.enumerated() {
                guard ons.indices.contains(attackIndex) else { return nil }
                let attack = ons[attackIndex]
                let release = offs[offset]
                let duration = release.tick - attack.tick
                guard duration >= 0 else { return nil }
                notes.append(Note(
                    track: track,
                    channel: key.channel,
                    pitch: key.pitch,
                    velocity: attack.velocity & 0x7F,
                    offVelocity: release.velocity & 0x7F,
                    start: attack.tick,
                    duration: duration,
                    sequence: attack.sequence
                ))
            }
        }
        return (notes, plain.events)
    }

    private static func noteKey(_ channel: UInt8, _ pitch: UInt8) -> UInt16 {
        (UInt16(channel & 0x0F) << 8) | UInt16(pitch & 0x7F)
    }

    private static func channelLength(_ status: UInt8) -> Int? {
        switch status >> 4 {
        case 0x8, 0x9, 0xA, 0xB, 0xE: return 2
        case 0xC, 0xD: return 1
        default: return nil
        }
    }

    private static func decodeText(_ bytes: [UInt8]) -> String {
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        return String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    // MARK: - Write

    private struct OutEvent {
        var tick: Int
        var rank: Int
        var sequence: Int
        var bytes: [UInt8]
    }

    private static func trackChunk(_ events: [OutEvent]) throws -> Data {
        let ordered = events.sorted { lhs, rhs in
            if lhs.tick != rhs.tick { return lhs.tick < rhs.tick }
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.sequence < rhs.sequence
        }
        var body = Data()
        var previous = 0
        for event in ordered {
            if event.tick < previous {
                throw ScoreError(message: "A note landed before the one ahead of it.")
            }
            body.append(contentsOf: vlq(event.tick - previous))
            body.append(contentsOf: event.bytes)
            previous = event.tick
        }
        body.append(contentsOf: vlq(0))
        body.append(contentsOf: [0xFF, 0x2F, 0x00])
        var chunk = Data()
        chunk.append(contentsOf: Array("MTrk".utf8))
        chunk.append(contentsOf: be32(body.count))
        chunk.append(body)
        return chunk
    }

    private static func encode(_ message: MIDIMessage) -> [UInt8] {
        switch message {
        case .channel(let status, let data):
            return [status] + data
        case .meta(let type, let data):
            return [0xFF, type] + vlq(data.count) + data
        case .sysex(let status, let data):
            return [status] + vlq(data.count) + data
        }
    }

    static func vlq(_ value: Int) -> [UInt8] {
        var rest = max(0, value)
        var bytes: [UInt8] = [UInt8(rest & 0x7F)]
        rest >>= 7
        while rest > 0 {
            bytes.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        return bytes.reversed()
    }

    private static func be16(_ value: Int) -> [UInt8] {
        let value = UInt16(clamping: value)
        return [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    private static func be32(_ value: Int) -> [UInt8] {
        let value = UInt32(clamping: value)
        return [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
    }
}

private struct Reader {
    var data: Data
    var offset = 0

    var remaining: Int { data.count - offset }

    mutating func u8() throws -> UInt8 {
        guard offset < data.count else { throw ScoreError(message: "The MIDI file is incomplete.") }
        let byte = data[offset]
        offset += 1
        return byte
    }

    mutating func peek() throws -> UInt8 {
        guard offset < data.count else { throw ScoreError(message: "The MIDI file is incomplete.") }
        return data[offset]
    }

    mutating func u16() throws -> UInt16 {
        let high = UInt16(try u8())
        let low = UInt16(try u8())
        return (high << 8) | low
    }

    mutating func u32() throws -> UInt32 {
        let high = UInt32(try u16())
        let low = UInt32(try u16())
        return (high << 16) | low
    }

    mutating func ascii(_ count: Int) throws -> String {
        let bytes = try self.bytes(count)
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    mutating func bytes(_ count: Int) throws -> [UInt8] {
        guard count >= 0, remaining >= count else {
            throw ScoreError(message: "The MIDI file is incomplete.")
        }
        let end = offset + count
        let slice = data[offset..<end]
        offset = end
        return Array(slice)
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, remaining >= count else {
            throw ScoreError(message: "The MIDI file is incomplete.")
        }
        offset += count
    }

    mutating func vlq() throws -> Int {
        var value = 0
        for _ in 0..<4 {
            let byte = try u8()
            value = (value << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 { return value }
        }
        throw ScoreError(message: "The MIDI file is incomplete.")
    }
}

enum Timeline {
    static func seconds(tick: Int, ticksPerQuarter: Int, tempos: [TempoMark]) -> Double {
        let division = max(1, ticksPerQuarter)
        var map = tempos.filter { $0.microsecondsPerQuarter > 0 }.sorted { $0.tick < $1.tick }
        if map.isEmpty || map[0].tick > 0 {
            map.insert(TempoMark(tick: 0, microsecondsPerQuarter: 500_000), at: 0)
        }
        let target = max(0, tick)
        var elapsed = 0.0
        var cursor = 0
        var microseconds = map[0].microsecondsPerQuarter
        var index = 0
        while index < map.count, map[index].tick <= target {
            let next = map[index].tick
            if next > cursor {
                elapsed += Double(next - cursor) / Double(division) * Double(microseconds) / 1_000_000
                cursor = next
            }
            microseconds = map[index].microsecondsPerQuarter
            index += 1
        }
        if target > cursor {
            elapsed += Double(target - cursor) / Double(division) * Double(microseconds) / 1_000_000
        }
        return elapsed
    }
}
