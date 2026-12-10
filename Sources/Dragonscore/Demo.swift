import Foundation

enum Demo {
    /// Two bars at 120, so Play and Fold work before a file is opened.
    /// Channel 0 is the phrase. Channel 1 is the mirror.
    static func make() -> LoadedScore {
        let division = 480
        let eighth = 240
        let melody: [UInt8] = [60, 64, 67, 72, 76, 72, 67, 64, 62, 65, 69, 74, 77, 74, 69, 65]
        var notes: [Note] = []
        for (index, pitch) in melody.enumerated() {
            notes.append(Note(
                track: 0,
                channel: 0,
                pitch: pitch,
                velocity: 88,
                offVelocity: 48,
                start: index * eighth,
                duration: 220,
                sequence: 1_000 + index
            ))
        }
        notes.append(Note(
            track: 1,
            channel: 1,
            pitch: 36,
            velocity: 72,
            offVelocity: 40,
            start: 0,
            duration: 1_800,
            sequence: 2_000
        ))
        notes.append(Note(
            track: 1,
            channel: 1,
            pitch: 43,
            velocity: 70,
            offVelocity: 40,
            start: 1_920,
            duration: 1_800,
            sequence: 2_001
        ))

        let tempo = FixedEvent(
            tick: 0,
            sequence: 0,
            message: .meta(type: 0x51, data: [0x07, 0xA1, 0x20])
        )
        let meter = FixedEvent(
            tick: 0,
            sequence: 1,
            message: .meta(type: 0x58, data: [4, 2, 24, 8])
        )
        let title = FixedEvent(
            tick: 0,
            sequence: 2,
            message: .meta(type: 0x03, data: Array("Tune".utf8))
        )
        let piano = FixedEvent(
            tick: 0,
            sequence: 3,
            message: .channel(status: 0xC0, data: [0])
        )
        let bassName = FixedEvent(
            tick: 0,
            sequence: 0,
            message: .meta(type: 0x03, data: Array("Bass".utf8))
        )
        let bass = FixedEvent(
            tick: 0,
            sequence: 1,
            message: .channel(status: 0xC1, data: [32])
        )
        let score = Score(
            format: 1,
            ticksPerQuarter: division,
            tracks: [[tempo, meter, title, piano], [bassName, bass]],
            name: "Tune",
            numerator: 4,
            denominator: 4,
            tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
        )
        return LoadedScore(score: score, notes: notes, mark: nil, markMatches: false)
    }
}
