import Foundation

enum SelfTest {
    static func run() -> String? {
        var failures: [String] = []
        func expect(_ name: String, _ condition: @autoclosure () -> Bool, _ detail: String = "") {
            if !condition() {
                failures.append(detail.isEmpty ? name : "\(name): \(detail)")
            }
        }
        func expectThrow(_ name: String, _ body: () throws -> Void) {
            do {
                try body()
                failures.append("\(name): expected an error")
            } catch {
                return
            }
        }

        let turns = (1...16).map { Curve.paperTurn(UInt64($0)) }
        expect("paperfold", turns == [1, 1, -1, 1, 1, -1, -1, 1, 1, 1, -1, -1, 1, -1, -1, 1], "\(turns)")
        expect("fnv empty", Curve.fnv1a64(Data()) == 14_695_981_039_346_656_037)

        checkText(&failures)
        checkScore(&failures)
        checkSplit(&failures)
        checkDrums(&failures)
        checkPedal(&failures)
        checkFile(&failures)
        checkPairing(&failures)
        checkCLI(&failures)

        expectThrow("passes 8") {
            _ = try Curve.plan(key: "paper", passes: 8)
        }
        expectThrow("phrase required") {
            let demo = Demo.make()
            let folded = try ScoreFold.permute(
                notes: demo.notes,
                tracks: demo.score.tracks,
                format: demo.score.format,
                division: demo.score.ticksPerQuarter,
                key: "paper",
                passes: 1,
                unit: .note,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            _ = try ScoreFold.restore(
                notes: folded.notes,
                tracks: demo.score.tracks,
                format: demo.score.format,
                division: demo.score.ticksPerQuarter,
                mark: folded.mark,
                phrase: ""
            )
        }

        return failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    private static func checkText(_ failures: inout [String]) {
        func round(_ name: String, _ text: String, _ key: String, _ passes: Int?, _ classic: Bool, _ want: String) {
            do {
                let folded = try Curve.rearrange(Array(text), key: key, passes: passes, classic: classic, reverse: false)
                let back = try Curve.rearrange(folded, key: key, passes: passes, classic: classic, reverse: true)
                if String(folded) != want {
                    failures.append("\(name): got \(String(folded))")
                }
                if String(back) != text {
                    failures.append("\(name) round trip: got \(String(back))")
                }
            } catch {
                failures.append("\(name): \(error.localizedDescription)")
            }
        }
        round("Hello", "Hello", "", 1, false, "olleH")
        round("world", "Hello, World!", "", nil, false, "oorW,ll lde!H")
        round("paper", "Hello", "paper", nil, false, "loeHl")
        round("classic", "Hello", "paper", nil, true, "lelHo")
        round("four", "Hello", "paper", 4, false, "Holle")
        round("dragon", "Hello", "Dragon_Curves", nil, false, "Holle")
        round("three", "0123456789abcdefghij", "paper", 3, false, "89ja4b3d5i0167hgefc2")
        round("empty three", "Hello!!", "", 3, false, "l!Ho!el")
        do {
            let count = try Curve.plan(key: "Dragon_Curves", passes: nil).count
            if count != 6 { failures.append("Dragon_Curves passes: \(count)") }
            let paper = try Curve.plan(key: "paper", passes: nil).count
            if paper != 7 { failures.append("paper passes: \(paper)") }
            let wrong = try Curve.rearrange(Array("loeHl"), key: "papers", passes: nil, reverse: true)
            if String(wrong) == "Hello" { failures.append("wrong phrase restored Hello") }
            let pass = try Curve.plan(key: "paper", passes: nil)[0]
            _ = try Curve.vertices(length: 400, pass: pass)
            _ = try Curve.vertices(length: 400, pass: try Curve.plan(key: "", passes: 1)[0])
        } catch {
            failures.append("plan: \(error.localizedDescription)")
        }
    }

    private static func checkScore(_ failures: inout [String]) {
        let demo = Demo.make()
        let cases: [(String, String, Int?, ScoreUnit, Bool)] = [
            ("note auto", "paper", nil, .note, false),
            ("note four", "paper", 4, .note, false),
            ("note plain", "", nil, .note, false),
            ("tick auto", "Hello", nil, .tick, false),
            ("tick numbered", "paper", 3, .tick, false),
            ("span quarter", "paper", nil, .span, false),
            ("span turns", "paper", 4, .span, true),
            ("span plain", "", 2, .span, true),
            ("span dragon", "Dragon_Curves", nil, .span, false),
            ("all quarter", "paper", nil, .all, false),
            ("all turns", "paper", 4, .all, true),
            ("split auto", "paper", nil, .split, false),
            ("split plain", "", 1, .split, false),
        ]
        for item in cases {
            do {
                let span = MIDIScore.ticks(for: .quarter, score: demo.score)
                let folded = try ScoreFold.permute(
                    notes: demo.notes,
                    tracks: demo.score.tracks,
                    format: demo.score.format,
                    division: demo.score.ticksPerQuarter,
                    key: item.1,
                    passes: item.2,
                    unit: item.3,
                    spanTicks: span,
                    reverseRight: item.4,
                    reverse: false
                )
                if folded.mark.holdDrums != item.3.holdsKit {
                    failures.append("\(item.0): kit flag \(folded.mark.holdDrums)")
                }
                if item.2 == nil && !item.1.isEmpty && !folded.mark.automatic {
                    failures.append("\(item.0): automatic was not recorded")
                }
                if item.2 != nil && folded.mark.automatic {
                    failures.append("\(item.0): a number was recorded as automatic")
                }
                let back = try ScoreFold.restore(
                    notes: folded.notes,
                    tracks: demo.score.tracks,
                    format: demo.score.format,
                    division: demo.score.ticksPerQuarter,
                    mark: folded.mark,
                    phrase: item.1
                )
                if musical(back) != musical(demo.notes) {
                    failures.append("\(item.0): restore missed")
                }
                if item.0 == "span quarter" && musical(folded.notes) == musical(demo.notes) {
                    failures.append("span quarter did not move")
                }
                if item.3 == .all {
                    if folded.mark.spanTicks != span {
                        failures.append("\(item.0): span length was not kept")
                    }
                    if folded.mark.reverseRight != item.4 {
                        failures.append("\(item.0): right turns were recorded wrong")
                    }
                    if musical(folded.notes) == musical(demo.notes) {
                        failures.append("\(item.0) did not move")
                    }
                    let alone = try ScoreFold.permute(
                        notes: demo.notes,
                        tracks: demo.score.tracks,
                        format: demo.score.format,
                        division: demo.score.ticksPerQuarter,
                        key: item.1,
                        passes: item.2,
                        unit: .span,
                        spanTicks: span,
                        reverseRight: item.4,
                        reverse: false
                    )
                    if musical(alone.notes) == musical(folded.notes) {
                        failures.append("\(item.0) matched span alone")
                    }
                    var stored = demo
                    stored.notes = folded.notes
                    stored.mark = folded.mark
                    let data = try MIDIScore.encode(
                        score: stored.score,
                        notes: stored.notes,
                        mark: stored.mark,
                        includeNote: true
                    )
                    let opened = try MIDIScore.parse(data: data)
                    if !opened.markMatches {
                        failures.append("\(item.0) reopen missed the checksum")
                    } else {
                        let fileBack = try ScoreFold.restore(
                            notes: opened.notes,
                            tracks: opened.score.tracks,
                            format: opened.score.format,
                            division: opened.score.ticksPerQuarter,
                            mark: opened.mark!,
                            phrase: item.1
                        )
                        if musical(fileBack) != musical(demo.notes) {
                            failures.append("\(item.0) file restore missed")
                        }
                    }
                }
            } catch {
                failures.append("\(item.0): \(error.localizedDescription)")
            }
        }

        do {
            let folded = try ScoreFold.permute(
                notes: demo.notes,
                tracks: demo.score.tracks,
                format: demo.score.format,
                division: demo.score.ticksPerQuarter,
                key: "paper",
                passes: nil,
                unit: .tick,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            let together = demo.notes.filter { $0.start == 0 }
            let moved = folded.notes.filter { note in
                together.contains { $0.pitch == note.pitch && $0.channel == note.channel && $0.track == note.track }
            }
            if Set(moved.map(\.start)).count != 1 {
                failures.append("tick split a chord")
            }
            let wrong = try ScoreFold.restore(
                notes: folded.notes,
                tracks: demo.score.tracks,
                format: demo.score.format,
                division: demo.score.ticksPerQuarter,
                mark: folded.mark,
                phrase: "papers"
            )
            if musical(wrong) == musical(demo.notes) {
                failures.append("wrong phrase restored the tune")
            }
        } catch {
            failures.append("tick: \(error.localizedDescription)")
        }

        checkMirror(&failures)
        checkTail(&failures)
        checkRightTurn(&failures)
    }

    private static func checkMirror(_ failures: inout [String]) {
        var notes: [Note] = []
        for channel in [UInt8(0), UInt8(1)] {
            for index in 0..<8 {
                notes.append(Note(
                    track: Int(channel),
                    channel: channel,
                    pitch: UInt8(60 + index),
                    velocity: 80,
                    offVelocity: 40,
                    start: index * 240,
                    duration: 200,
                    sequence: index
                ))
            }
        }
        do {
            let folded = try ScoreFold.permute(
                notes: notes,
                tracks: [[]],
                format: 1,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .note,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            let left = folded.notes.filter { $0.channel == 0 }.sorted { $0.start < $1.start }.map(\.pitch)
            let right = folded.notes.filter { $0.channel == 1 }.sorted { $0.start < $1.start }.map(\.pitch)
            if left == right {
                failures.append("mirror channel matched the phrase channel")
            }
            if folded.notes.contains(where: { note in
                let original = notes.first { $0.sequence == note.sequence && $0.channel == note.channel }
                return original?.channel != note.channel || original?.start != note.start
            }) {
                failures.append("note mode moved a channel or a start")
            }
        } catch {
            failures.append("mirror: \(error.localizedDescription)")
        }
    }

    private static func checkTail(_ failures: inout [String]) {
        var notes: [Note] = []
        for index in 0..<4 {
            notes.append(Note(
                track: 0,
                channel: 0,
                pitch: UInt8(60 + index),
                velocity: 70,
                offVelocity: 0,
                start: index * 30,
                duration: 8,
                sequence: index
            ))
        }
        let marker = FixedEvent(tick: 99, sequence: 0, message: .meta(type: 0x01, data: Array(".".utf8)))
        do {
            let folded = try ScoreFold.permute(
                notes: notes,
                tracks: [[marker]],
                format: 0,
                division: 480,
                key: "paper",
                passes: 3,
                unit: .span,
                spanTicks: 30,
                reverseRight: false,
                reverse: false
            )
            let tail = folded.notes.first { $0.pitch == 63 }
            if tail?.start != 90 {
                failures.append("span tail moved: \(tail?.start ?? -1)")
            }
            let back = try ScoreFold.restore(
                notes: folded.notes,
                tracks: [[marker]],
                format: 0,
                division: 480,
                mark: folded.mark,
                phrase: "paper"
            )
            if musical(back) != musical(notes) {
                failures.append("span tail restore missed")
            }
        } catch {
            failures.append("tail: \(error.localizedDescription)")
        }
    }

    private static func checkRightTurn(_ failures: inout [String]) {
        var notes: [Note] = []
        for index in 0..<3 {
            notes.append(Note(
                track: 0,
                channel: 0,
                pitch: UInt8(index + 1),
                velocity: 80,
                offVelocity: 0,
                start: index * 480,
                duration: 100,
                sequence: index
            ))
        }
        let marker = FixedEvent(tick: 1439, sequence: 0, message: .meta(type: 0x01, data: [0x2E]))
        do {
            let folded = try ScoreFold.permute(
                notes: notes,
                tracks: [[marker]],
                format: 0,
                division: 480,
                key: "",
                passes: 1,
                unit: .span,
                spanTicks: 480,
                reverseRight: true,
                reverse: false
            )
            let turned = folded.notes.first { $0.pitch == 3 }
            if turned.map({ $0.start % 480 }) != 479 {
                failures.append("right turn offset \(turned?.start ?? -1)")
            }
            if !folded.mark.reverseRight {
                failures.append("reverse mark missing")
            }
            let back = try ScoreFold.restore(
                notes: folded.notes,
                tracks: [[marker]],
                format: 0,
                division: 480,
                mark: folded.mark,
                phrase: ""
            )
            if musical(back) != musical(notes) {
                failures.append("right turn restore missed")
            }
            let straight = try ScoreFold.permute(
                notes: notes,
                tracks: [[marker]],
                format: 0,
                division: 480,
                key: "",
                passes: 1,
                unit: .note,
                spanTicks: 1,
                reverseRight: true,
                reverse: false
            )
            if straight.mark.reverseRight {
                failures.append("note mode recorded a turn")
            }
        } catch {
            failures.append("right turn: \(error.localizedDescription)")
        }
    }

    private static func checkSplit(_ failures: inout [String]) {
        var notes: [Note] = []
        for channel: UInt8 in [0, 1] {
            for index in 0..<6 {
                notes.append(Note(
                    track: 0,
                    channel: channel,
                    pitch: UInt8(60 + index),
                    velocity: UInt8(40 + index),
                    offVelocity: UInt8(10 + index),
                    start: Int(channel) * 2000 + index * 200,
                    duration: 80 + index * 30,
                    sequence: Int(channel) * 10 + index
                ))
            }
        }
        let tracks: [[FixedEvent]] = [[]]
        do {
            let folded = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .split,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            if folded.mark.unit != .split || folded.mark.spanTicks != 1 {
                failures.append("split mark")
            }
            for note in folded.notes {
                guard let home = notes.first(where: { $0.sequence == note.sequence && $0.channel == note.channel }) else {
                    failures.append("split lost a slot")
                    return
                }
                if note.start != home.start || note.track != home.track {
                    failures.append("split moved an attack")
                }
            }
            if bags(folded.notes, melody: true) != bags(notes, melody: true) {
                failures.append("split lost a pitch")
            }
            if bags(folded.notes, melody: false) != bags(notes, melody: false) {
                failures.append("split lost a duration")
            }
            let originalPairs = Set(notes.map { "\($0.channel).\($0.pitch).\($0.duration)" })
            let foldedPairs = Set(folded.notes.map { "\($0.channel).\($0.pitch).\($0.duration)" })
            if originalPairs == foldedPairs {
                failures.append("split kept pitch with duration")
            }
            let leftPitch = folded.notes.filter { $0.channel == 0 }.sorted { $0.start < $1.start }.map(\.pitch)
            let rightPitch = folded.notes.filter { $0.channel == 1 }.sorted { $0.start < $1.start }.map(\.pitch)
            if leftPitch != rightPitch {
                failures.append("split gave the channels different melodies")
            }
            let noted = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .note,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            if musical(noted.notes) == musical(folded.notes) {
                failures.append("split matched note mode")
            }
            let back = try ScoreFold.restore(
                notes: folded.notes,
                tracks: tracks,
                format: 0,
                division: 480,
                mark: folded.mark,
                phrase: "paper"
            )
            if musical(back) != musical(notes) {
                failures.append("split restore missed")
            }
            let score = Score(
                format: 0,
                ticksPerQuarter: 480,
                tracks: tracks,
                name: "Split",
                numerator: 4,
                denominator: 4,
                tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
            )
            let data = try MIDIScore.encode(score: score, notes: folded.notes, mark: folded.mark, includeNote: true)
            let opened = try MIDIScore.parse(data: data)
            if !opened.markMatches {
                failures.append("split reopen missed the checksum")
            } else if musical(opened.notes) != musical(folded.notes) {
                failures.append("split reopen changed a length")
            } else {
                let fileBack = try ScoreFold.restore(
                    notes: opened.notes,
                    tracks: opened.score.tracks,
                    format: 0,
                    division: 480,
                    mark: opened.mark!,
                    phrase: "paper"
                )
                if musical(fileBack) != musical(notes) {
                    failures.append("split file restore missed")
                }
            }
        } catch {
            failures.append("split: \(error.localizedDescription)")
        }
    }

    private static func checkDrums(_ failures: inout [String]) {
        var notes: [Note] = []
        for index in 0..<8 {
            notes.append(Note(
                track: 0,
                channel: 0,
                pitch: UInt8(60 + index),
                velocity: UInt8(70 + index),
                offVelocity: 40,
                start: index * 480,
                duration: 400,
                sequence: index
            ))
        }
        for index in 0..<6 {
            notes.append(Note(
                track: 0,
                channel: ScoreFold.drumChannel,
                pitch: UInt8(36 + index),
                velocity: UInt8(100 + index),
                offVelocity: 20,
                start: 100 + index * 480,
                duration: 80 + index * 10,
                sequence: 100 + index
            ))
        }
        notes.append(Note(
            track: 0,
            channel: ScoreFold.drumChannel,
            pitch: 49,
            velocity: 90,
            offVelocity: 20,
            start: 8000,
            duration: 100,
            sequence: 200
        ))
        let tracks: [[FixedEvent]] = [[]]
        let kit = kitLine(notes)
        let melody = melodyLine(notes)
        let shortMelody = notes.filter { $0.channel == 0 && $0.sequence < 2 }
        let pictured = shortMelody + notes.filter { $0.channel == ScoreFold.drumChannel }
        if ScoreFold.pictureSegments(notes: pictured, horizon: 4000, unit: .note, spanTicks: 480, holdDrums: true) != 2 {
            failures.append("picture counted the kit")
        }
        if ScoreFold.pictureSegments(notes: pictured, horizon: 4000, unit: .note, spanTicks: 480, holdDrums: false) != 7 {
            failures.append("picture ignored the kit when the switch was off")
        }
        if ScoreFold.segments(notes: notes, horizon: 4000, unit: .note, spanTicks: 480) != notes.count {
            failures.append("segment count dropped the kit")
        }
        for unit in [ScoreUnit.note, .split, .all] {
            do {
                let folded = try ScoreFold.permute(
                    notes: notes,
                    tracks: tracks,
                    format: 0,
                    division: 480,
                    key: "paper",
                    passes: nil,
                    unit: unit,
                    spanTicks: 480,
                    reverseRight: false,
                    reverse: false
                )
                if !folded.mark.holdDrums {
                    failures.append("\(unit.title) did not record the kit")
                }
                if kitLine(folded.notes) != kit {
                    failures.append("\(unit.title) moved the kit")
                }
                if melodyLine(folded.notes) == melody {
                    failures.append("\(unit.title) left the melody")
                }
                if unit == .all, folded.mark.horizon >= 8000 {
                    failures.append("all measured the kit into the span")
                }
                let back = try ScoreFold.restore(
                    notes: folded.notes,
                    tracks: tracks,
                    format: 0,
                    division: 480,
                    mark: folded.mark,
                    phrase: "paper"
                )
                if musical(back) != musical(notes) {
                    failures.append("\(unit.title) kit restore missed")
                }
                let score = Score(
                    format: 0,
                    ticksPerQuarter: 480,
                    tracks: tracks,
                    name: "Kit",
                    numerator: 4,
                    denominator: 4,
                    tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
                )
                let data = try MIDIScore.encode(score: score, notes: folded.notes, mark: folded.mark, includeNote: true)
                if let payload = foldPayload(data), payload.count >= 8, payload[7] & 8 == 0 {
                    failures.append("\(unit.title) flag left the kit bit clear")
                }
                let opened = try MIDIScore.parse(data: data)
                if opened.mark?.holdDrums != true || !opened.markMatches {
                    failures.append("\(unit.title) reopen lost the kit flag")
                } else {
                    let fileBack = try ScoreFold.restore(
                        notes: opened.notes,
                        tracks: opened.score.tracks,
                        format: 0,
                        division: 480,
                        mark: opened.mark!,
                        phrase: "paper"
                    )
                    if musical(fileBack) != musical(notes) {
                        failures.append("\(unit.title) kit file restore missed")
                    }
                }
                if unit == .note {
                    var bytes = [UInt8](data)
                    if let range = foldPayloadRange(data) {
                        bytes[range.lowerBound + 7] |= 0x20
                        let rejected = try MIDIScore.parse(data: Data(bytes))
                        if rejected.mark != nil {
                            failures.append("a flag above bit 4 was accepted")
                        }
                        if rejected.notes.isEmpty {
                            failures.append("a bad flag stopped the file playing")
                        }
                    } else {
                        failures.append("note fold had no fold note")
                    }
                }
            } catch {
                failures.append("\(unit.title) kit: \(error.localizedDescription)")
            }
        }
        do {
            let legacy = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .note,
                spanTicks: 1,
                reverseRight: false,
                reverse: false,
                holdDrums: false
            )
            if legacy.mark.holdDrums || kitLine(legacy.notes) == kit {
                failures.append("an old note fold left the kit alone")
            }
            let back = try ScoreFold.restore(
                notes: legacy.notes,
                tracks: tracks,
                format: 0,
                division: 480,
                mark: legacy.mark,
                phrase: "paper"
            )
            if musical(back) != musical(notes) {
                failures.append("old note fold did not restore the kit")
            }
            let score = Score(
                format: 0,
                ticksPerQuarter: 480,
                tracks: tracks,
                name: "Old kit",
                numerator: 4,
                denominator: 4,
                tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
            )
            let data = try MIDIScore.encode(score: score, notes: legacy.notes, mark: legacy.mark, includeNote: true)
            if let payload = foldPayload(data), payload.count >= 8, payload[7] & 8 != 0 {
                failures.append("old note fold set the kit bit")
            }
            let opened = try MIDIScore.parse(data: data)
            if opened.mark?.holdDrums != false {
                failures.append("old note fold reopened as if the kit stayed")
            }
        } catch {
            failures.append("old kit: \(error.localizedDescription)")
        }
        do {
            let folded = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .tick,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            if folded.mark.holdDrums {
                failures.append("tick recorded a held kit")
            }
            let drumStarts = notes.filter { $0.channel == ScoreFold.drumChannel }.map(\.start).sorted()
            let movedStarts = folded.notes.filter { $0.channel == ScoreFold.drumChannel }.map(\.start).sorted()
            if drumStarts == movedStarts {
                failures.append("tick left the kit in time")
            }
            let data = try MIDIScore.encode(
                score: Score(
                    format: 0,
                    ticksPerQuarter: 480,
                    tracks: tracks,
                    name: "Tick kit",
                    numerator: 4,
                    denominator: 4,
                    tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
                ),
                notes: folded.notes,
                mark: folded.mark,
                includeNote: true
            )
            if let payload = foldPayload(data), payload.count >= 8 {
                if payload[7] & 8 != 0 {
                    failures.append("tick set the kit bit")
                }
            } else {
                failures.append("tick fold had no fold note")
            }
        } catch {
            failures.append("tick kit: \(error.localizedDescription)")
        }
        let onlyKit = notes.filter { $0.channel == ScoreFold.drumChannel }
        do {
            let folded = try ScoreFold.permute(
                notes: onlyKit,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "",
                passes: 1,
                unit: .note,
                spanTicks: 1,
                reverseRight: false,
                reverse: false
            )
            if musical(folded.notes) != musical(onlyKit) || !folded.mark.holdDrums {
                failures.append("a kit alone was scrambled")
            }
            let back = try ScoreFold.restore(
                notes: folded.notes,
                tracks: tracks,
                format: 0,
                division: 480,
                mark: folded.mark,
                phrase: ""
            )
            if musical(back) != musical(onlyKit) {
                failures.append("a kit alone did not round-trip")
            }
        } catch {
            failures.append("kit alone: \(error.localizedDescription)")
        }
    }

    private static func kitLine(_ notes: [Note]) -> [String] {
        notes.filter { $0.channel == ScoreFold.drumChannel }
            .sorted { $0.sequence < $1.sequence }
            .map { "\($0.pitch).\($0.velocity).\($0.offVelocity).\($0.start).\($0.duration)" }
    }

    private static func melodyLine(_ notes: [Note]) -> [String] {
        notes.filter { $0.channel == 0 }
            .sorted { $0.sequence < $1.sequence }
            .map { "\($0.pitch).\($0.velocity).\($0.start).\($0.duration)" }
    }

    private static func bags(_ notes: [Note], melody: Bool) -> [String] {
        notes.map { note in
            melody
                ? "\(note.channel).\(note.pitch).\(note.velocity)"
                : "\(note.channel).\(note.duration).\(note.offVelocity)"
        }.sorted()
    }

    private static func checkPedal(_ failures: inout [String]) {
        var notes: [Note] = []
        for index in 0..<4 {
            notes.append(Note(
                track: 0,
                channel: 0,
                pitch: UInt8(60 + index),
                velocity: 80,
                offVelocity: 40,
                start: index * 480,
                duration: 200,
                sequence: index
            ))
        }
        func control(_ number: UInt8, _ value: UInt8, tick: Int, sequence: Int) -> FixedEvent {
            FixedEvent(tick: tick, sequence: sequence, message: .channel(status: 0xB0, data: [number, value]))
        }
        let tracks: [[FixedEvent]] = [[
            control(64, 127, tick: 0, sequence: 1),
            control(11, 90, tick: 10, sequence: 2),
            control(7, 100, tick: 0, sequence: 3),
            control(64, 80, tick: 480, sequence: 4),
            FixedEvent(tick: 500, sequence: 5, message: .channel(status: 0xE0, data: [0, 64])),
            control(64, 50, tick: 960, sequence: 6),
            control(64, 30, tick: 1440, sequence: 7),
            control(64, 40, tick: 2000, sequence: 8),
        ]]
        let sustainAt: [Int: UInt8] = [0: 127, 480: 80, 960: 50, 1440: 30]
        func events(_ tracks: [[FixedEvent]], controller: UInt8) -> [Int: UInt8] {
            var found: [Int: UInt8] = [:]
            for event in tracks.flatMap({ $0 }) {
                guard case .channel(let status, let data) = event.message,
                      status & 0xF0 == 0xB0, data.count >= 2, data[0] == controller else { continue }
                found[event.tick] = data[1]
            }
            return found
        }
        func bendTick(_ tracks: [[FixedEvent]]) -> Int? {
            tracks.flatMap { $0 }.first { event in
                if case .channel(let status, _) = event.message, status & 0xF0 == 0xE0 { return true }
                return false
            }?.tick
        }
        do {
            let stayed = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .span,
                spanTicks: 480,
                reverseRight: true,
                reverse: false,
                walkPedal: false
            )
            if stayed.mark.walkPedal || stayed.tracks != tracks {
                failures.append("span moved a controller while the pedal was off")
            }
            let folded = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .span,
                spanTicks: 480,
                reverseRight: true,
                reverse: false,
                walkPedal: true
            )
            if !folded.mark.walkPedal {
                failures.append("span did not record the pedal")
            }
            if events(folded.tracks, controller: 7) != [0: 100] {
                failures.append("volume walked with the span")
            }
            if events(folded.tracks, controller: 64)[2000] != 40 {
                failures.append("a sustain in the tail walked")
            }
            var moved = false
            for note in folded.notes {
                guard let home = notes.first(where: { $0.sequence == note.sequence }),
                      let value = sustainAt[home.start] else {
                    failures.append("pedal lost a note")
                    return
                }
                if note.start != home.start { moved = true }
                if events(folded.tracks, controller: 64)[note.start] != value {
                    failures.append("sustain left its note")
                }
            }
            if !moved {
                failures.append("span did not move")
            }
            let origin = notes.first { $0.sequence == 0 }!
            let landed = folded.notes.first { $0.sequence == origin.sequence }!
            let base = (landed.start / 480) * 480
            let expression = landed.start % 480 == 0 ? base + 10 : base + (480 - 1 - 10)
            if events(folded.tracks, controller: 11)[expression] != 90 {
                failures.append("expression did not follow the span")
            }
            let bendHome = notes.first { $0.start == 480 }!
            let bendLanded = folded.notes.first { $0.sequence == bendHome.sequence }!
            let bendBase = (bendLanded.start / 480) * 480
            let bendAt = bendLanded.start % 480 == 0 ? bendBase + 20 : bendBase + (480 - 1 - 20)
            if bendTick(folded.tracks) != bendAt {
                failures.append("pitch bend did not follow the span")
            }
            let back = try ScoreFold.restoring(
                notes: folded.notes,
                tracks: folded.tracks,
                format: 0,
                division: 480,
                mark: folded.mark,
                phrase: "paper"
            )
            if musical(back.notes) != musical(notes) || back.tracks != tracks {
                failures.append("pedal restore missed")
            }
            let score = Score(
                format: 0,
                ticksPerQuarter: 480,
                tracks: folded.tracks,
                name: "Pedal",
                numerator: 4,
                denominator: 4,
                tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
            )
            let data = try MIDIScore.encode(score: score, notes: folded.notes, mark: folded.mark, includeNote: true)
            if let payload = foldPayload(data), payload.count >= 8, payload[7] & 16 == 0 {
                failures.append("span fold left the pedal bit clear")
            }
            let opened = try MIDIScore.parse(data: data)
            if opened.mark?.walkPedal != true || !opened.markMatches {
                failures.append("pedal reopen lost the flag")
            } else {
                let fileBack = try ScoreFold.restoring(
                    notes: opened.notes,
                    tracks: opened.score.tracks,
                    format: 0,
                    division: 480,
                    mark: opened.mark!,
                    phrase: "paper"
                )
                if musical(fileBack.notes) != musical(notes) || controllerLine(fileBack.tracks) != controllerLine(tracks) {
                    failures.append("pedal file restore missed")
                }
            }
            let whole = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "paper",
                passes: nil,
                unit: .all,
                spanTicks: 480,
                reverseRight: false,
                reverse: false,
                walkPedal: true
            )
            if !whole.mark.walkPedal {
                failures.append("all did not record the pedal")
            }
            if events(whole.tracks, controller: 7) != [0: 100] {
                failures.append("all walked the volume")
            }
            let wholeSustain = events(whole.tracks, controller: 64)
            if wholeSustain == events(tracks, controller: 64) {
                failures.append("all left the sustain")
            }
            let wholeBack = try ScoreFold.restoring(
                notes: whole.notes,
                tracks: whole.tracks,
                format: 0,
                division: 480,
                mark: whole.mark,
                phrase: "paper"
            )
            if musical(wholeBack.notes) != musical(notes) || wholeBack.tracks != tracks {
                failures.append("all pedal restore missed")
            }
            let noted = try ScoreFold.permute(
                notes: notes,
                tracks: tracks,
                format: 0,
                division: 480,
                key: "",
                passes: 1,
                unit: .note,
                spanTicks: 480,
                reverseRight: false,
                reverse: false,
                walkPedal: true
            )
            if noted.mark.walkPedal || noted.tracks != tracks {
                failures.append("note mode walked the pedal")
            }
        } catch {
            failures.append("pedal: \(error.localizedDescription)")
        }
    }

    private static func controllerLine(_ tracks: [[FixedEvent]]) -> [String] {
        tracks.flatMap { $0 }.compactMap { event in
            guard case .channel(let status, let data) = event.message else { return nil }
            return "\(event.tick).\(status).\(data.map(String.init).joined(separator: "."))"
        }.sorted()
    }

    private static func checkFile(_ failures: inout [String]) {
        let demo = Demo.make()
        do {
            let plain = try MIDIScore.encode(score: demo.score, notes: demo.notes, mark: nil, includeNote: false)
            let parsed = try MIDIScore.parse(data: plain)
            if musical(parsed.notes) != musical(demo.notes) {
                failures.append("write/parse changed the tune")
            }
            if parsed.score.format != 1 || parsed.score.ticksPerQuarter != 480 {
                failures.append("header changed")
            }
            if parsed.score.numerator != 4 || parsed.score.denominator != 4 {
                failures.append("meter changed")
            }
            if parsed.score.name != "Tune" {
                failures.append("name \(parsed.score.name)")
            }
            if parsed.score.tempos.first?.microsecondsPerQuarter != 500_000 {
                failures.append("tempo changed")
            }
            if parsed.mark != nil {
                failures.append("plain file grew a fold note")
            }
            if !parsed.score.tracks[0].contains(where: { event in
                if case .channel(let status, let data) = event.message {
                    return status == 0xC0 && data == [0]
                }
                return false
            }) {
                failures.append("piano program dropped")
            }

            let phrase = "xylophone-quartz"
            let folded = try ScoreFold.permute(
                notes: demo.notes,
                tracks: demo.score.tracks,
                format: demo.score.format,
                division: demo.score.ticksPerQuarter,
                key: phrase,
                passes: nil,
                unit: .span,
                spanTicks: 480,
                reverseRight: true,
                reverse: false
            )
            var stored = demo
            stored.notes = folded.notes
            stored.mark = folded.mark
            let data = try MIDIScore.encode(score: stored.score, notes: stored.notes, mark: stored.mark, includeNote: true)
            if data.range(of: Data(phrase.utf8)) != nil {
                failures.append("phrase was written into the file")
            }
            if data.range(of: Data("dsc1".utf8)) == nil {
                failures.append("fold note missing")
            }
            if let payload = foldPayload(data) {
                let tied = !NoteTies.capture(folded.notes).groups.isEmpty
                if tied {
                    if payload.count <= 28 || payload[4] != 2 {
                        failures.append("overlap left the pairing out")
                    }
                } else if payload.count != 28 || payload[4] != 1 {
                    failures.append("plain curve grew a pairing table")
                }
            } else {
                failures.append("fold note missing")
            }
            let reread = try MIDIScore.parse(data: data)
            if !reread.markMatches {
                failures.append("fold note did not match the file")
            }
            if reread.mark?.automatic != true || reread.mark?.reverseRight != true {
                failures.append("fold note dropped a flag")
            }
            let back = try ScoreFold.restore(
                notes: reread.notes,
                tracks: reread.score.tracks,
                format: reread.score.format,
                division: reread.score.ticksPerQuarter,
                mark: reread.mark!,
                phrase: phrase
            )
            if musical(back) != musical(demo.notes) {
                failures.append("file round trip missed")
            }

            var tampered = folded.notes
            tampered[0].pitch ^= 1
            let bad = try MIDIScore.encode(score: demo.score, notes: tampered, mark: folded.mark, includeNote: true)
            let badParse = try MIDIScore.parse(data: bad)
            if badParse.markMatches {
                failures.append("tampered notes still matched the note")
            }

            expectThrowFile(&failures, "smpte") {
                var header = Data("MThd".utf8)
                header.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, 0xE2, 0x50])
                _ = try MIDIScore.parse(data: header)
            }
            expectThrowFile(&failures, "truncated") {
                _ = try MIDIScore.parse(data: Data("MThd".utf8))
            }
            expectThrowFile(&failures, "format 2") {
                var header = Data("MThd".utf8)
                header.append(contentsOf: [0, 0, 0, 6, 0, 2, 0, 0, 0x01, 0xE0])
                _ = try MIDIScore.parse(data: header)
            }
            let running = runningStatusFile()
            let ran = try MIDIScore.parse(data: running)
            if ran.notes.count != 1 || ran.notes[0].pitch != 60 || ran.notes[0].duration != 480 || ran.notes[0].velocity != 64 {
                failures.append("running status: \(ran.notes)")
            }
        } catch {
            failures.append("file: \(error.localizedDescription)")
        }
    }

    private static func checkCLI(_ failures: inout [String]) {
        let folder = FileManager.default.temporaryDirectory
        let stamp = UUID().uuidString
        let input = folder.appendingPathComponent("dragonscore-\(stamp).mid")
        let output = folder.appendingPathComponent("dragonscore-\(stamp).dragon.mid")
        let restored = folder.appendingPathComponent("dragonscore-\(stamp).restored.mid")
        defer {
            try? FileManager.default.removeItem(at: input)
            try? FileManager.default.removeItem(at: output)
            try? FileManager.default.removeItem(at: restored)
        }
        do {
            let demo = Demo.make()
            let plain = try MIDIScore.encode(score: demo.score, notes: demo.notes, mark: nil, includeNote: false)
            try plain.write(to: input)
            let before = try Data(contentsOf: input)
            _ = try CLI.perform([
                "Dragonscore", "--input", input.path, "--key", "paper", "--unit", "span",
                "--span", "quarter", "--reverse-turns", "--out", output.path,
            ])
            let after = try Data(contentsOf: input)
            if before != after {
                failures.append("CLI changed the original")
            }
            _ = try CLI.perform([
                "Dragonscore", "--restore", "--input", output.path, "--key", "paper", "--out", restored.path,
            ])
            let back = try MIDIScore.load(url: restored)
            if musical(back.notes) != musical(demo.notes) {
                failures.append("CLI restore missed")
            }
            if back.mark != nil {
                failures.append("CLI restore kept a fold note")
            }
            let heldOut = folder.appendingPathComponent("dragonscore-\(stamp).held.mid")
            let foldedKit = folder.appendingPathComponent("dragonscore-\(stamp).kit.mid")
            defer {
                try? FileManager.default.removeItem(at: heldOut)
                try? FileManager.default.removeItem(at: foldedKit)
            }
            _ = try CLI.perform([
                "Dragonscore", "--input", input.path, "--key", "paper", "--unit", "note",
                "--out", heldOut.path,
            ])
            let held = try MIDIScore.load(url: heldOut)
            if held.mark?.holdDrums != true {
                failures.append("CLI note fold did not leave the kit")
            }
            _ = try CLI.perform([
                "Dragonscore", "--input", input.path, "--key", "paper", "--unit", "note",
                "--fold-kit", "--out", foldedKit.path,
            ])
            let scrambled = try MIDIScore.load(url: foldedKit)
            if scrambled.mark?.holdDrums != false {
                failures.append("CLI --fold-kit left the kit")
            }
            let kitBack = try ScoreFold.restore(
                notes: scrambled.notes,
                tracks: scrambled.score.tracks,
                format: scrambled.score.format,
                division: scrambled.score.ticksPerQuarter,
                mark: scrambled.mark!,
                phrase: "paper"
            )
            if musical(kitBack) != musical(demo.notes) {
                failures.append("CLI --fold-kit restore missed")
            }
            do {
                _ = try CLI.perform([
                    "Dragonscore", "--input", input.path, "--out", input.path,
                ])
                failures.append("CLI replaced the original")
            } catch {
                return
            }
        } catch {
            failures.append("CLI: \(error.localizedDescription)")
        }
    }

    private static func expectThrowFile(_ failures: inout [String], _ name: String, _ body: () throws -> Void) {
        do {
            try body()
            failures.append("\(name): expected an error")
        } catch {
            return
        }
    }

    private static func runningStatusFile() -> Data {
        // Note on, then a note-off that relies on the remembered status.
        var track = Data()
        track.append(contentsOf: MIDIScore.vlq(0))
        track.append(contentsOf: [0x90, 60, 64])
        track.append(contentsOf: MIDIScore.vlq(480))
        track.append(contentsOf: [60, 0])
        track.append(contentsOf: MIDIScore.vlq(0))
        track.append(contentsOf: [0xFF, 0x2F, 0x00])
        var data = Data("MThd".utf8)
        data.append(contentsOf: [0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0])
        data.append(contentsOf: Array("MTrk".utf8))
        data.append(contentsOf: [
            UInt8((track.count >> 24) & 0xFF),
            UInt8((track.count >> 16) & 0xFF),
            UInt8((track.count >> 8) & 0xFF),
            UInt8(track.count & 0xFF),
        ])
        data.append(track)
        return data
    }

    private static func checkPairing(_ failures: inout [String]) {
        let nested = [
            Note(track: 0, channel: 0, pitch: 64, velocity: 80, offVelocity: 40, start: 0, duration: 1000, sequence: 1),
            Note(track: 0, channel: 0, pitch: 64, velocity: 60, offVelocity: 20, start: 100, duration: 100, sequence: 2),
            Note(track: 0, channel: 1, pitch: 64, velocity: 70, offVelocity: 10, start: 0, duration: 200, sequence: 3),
            Note(track: 1, channel: 0, pitch: 64, velocity: 90, offVelocity: 30, start: 0, duration: 800, sequence: 4),
            Note(track: 1, channel: 0, pitch: 64, velocity: 50, offVelocity: 15, start: 200, duration: 50, sequence: 5),
            Note(track: 1, channel: 2, pitch: 72, velocity: 40, offVelocity: 0, start: 0, duration: 400, sequence: 6),
            Note(track: 1, channel: 2, pitch: 72, velocity: 20, offVelocity: 8, start: 100, duration: 0, sequence: 7),
        ]
        let linedUp = [
            Note(track: 0, channel: 0, pitch: 64, velocity: 80, offVelocity: 1, start: 0, duration: 80, sequence: 1),
            Note(track: 0, channel: 0, pitch: 64, velocity: 70, offVelocity: 2, start: 40, duration: 80, sequence: 2),
        ]
        do {
            let opened = try roundTrip(nested, formatTracks: 2)
            if !opened.markMatches {
                failures.append("paired reopen missed the checksum")
            }
            if musical(opened.notes) != musical(nested) {
                failures.append("paired reopen changed a length")
            }
            let payload = foldPayload(try MIDIScore.encode(
                score: bareScore(tracks: 2),
                notes: nested,
                mark: mark(for: nested, tracks: 2),
                includeNote: true
            ))
            if payload?[4] != 2 {
                failures.append("overlapped pitches stayed version 1")
            }
            let plain = try MIDIScore.encode(
                score: bareScore(tracks: 2),
                notes: nested,
                mark: nil,
                includeNote: false
            )
            let forgotten = try MIDIScore.parse(data: plain)
            if musical(forgotten.notes) == musical(nested) {
                failures.append("file order recovered an overlapped pitch")
            }

            let aligned = try roundTrip(linedUp, formatTracks: 1)
            if !aligned.markMatches {
                failures.append("lined-up overlap missed the checksum")
            }
            if musical(aligned.notes) != musical(linedUp) {
                failures.append("lined-up overlap changed a length")
            }
            let alignedPayload = foldPayload(try MIDIScore.encode(
                score: bareScore(tracks: 1),
                notes: linedUp,
                mark: mark(for: linedUp, tracks: 1),
                includeNote: true
            ))
            if alignedPayload?.count != 28 || alignedPayload?[4] != 1 {
                failures.append("file-order pairing grew a table")
            }

            try checkReversedSpan(&failures)
            try checkBrokenTable(&failures)
            try checkTheme(&failures)
        } catch {
            failures.append("pairing: \(error.localizedDescription)")
        }
    }

    /// Two E's share a span. A right turn puts the long one over the short one.
    private static func checkReversedSpan(_ failures: inout [String]) throws {
        let notes = [
            Note(track: 0, channel: 0, pitch: 67, velocity: 60, offVelocity: 0, start: 0, duration: 100, sequence: 0),
            Note(track: 0, channel: 0, pitch: 64, velocity: 80, offVelocity: 4, start: 960, duration: 100, sequence: 1),
            Note(track: 0, channel: 0, pitch: 64, velocity: 70, offVelocity: 9, start: 1060, duration: 400, sequence: 2),
        ]
        if samePitchOverlap(notes) {
            failures.append("span fixture overlapped before the fold")
            return
        }
        let tracks: [[FixedEvent]] = [[]]
        let folded = try ScoreFold.permute(
            notes: notes,
            tracks: tracks,
            format: 0,
            division: 480,
            key: "",
            passes: 1,
            unit: .span,
            spanTicks: 480,
            reverseRight: true,
            reverse: false
        )
        if !samePitchOverlap(folded.notes) {
            failures.append("right turn did not lay one E over the other")
            return
        }
        let score = bareScore(tracks: 1)
        let data = try MIDIScore.encode(score: score, notes: folded.notes, mark: folded.mark, includeNote: true)
        let opened = try MIDIScore.parse(data: data)
        if !opened.markMatches {
            failures.append("right turn reopen missed the checksum")
            return
        }
        if musical(opened.notes) != musical(folded.notes) {
            failures.append("right turn reopen changed a length")
        }
        let back = try ScoreFold.restore(
            notes: opened.notes,
            tracks: opened.score.tracks,
            format: opened.score.format,
            division: opened.score.ticksPerQuarter,
            mark: opened.mark!,
            phrase: ""
        )
        if musical(back) != musical(notes) {
            failures.append("right turn reopen restore missed")
        }
    }

    private static func checkBrokenTable(_ failures: inout [String]) throws {
        let notes = [
            Note(track: 0, channel: 0, pitch: 64, velocity: 80, offVelocity: 40, start: 0, duration: 1000, sequence: 1),
            Note(track: 0, channel: 0, pitch: 64, velocity: 60, offVelocity: 20, start: 100, duration: 100, sequence: 2),
        ]
        let data = try MIDIScore.encode(
            score: bareScore(tracks: 1),
            notes: notes,
            mark: mark(for: notes, tracks: 1),
            includeNote: true
        )
        guard let range = foldPayloadRange(data), data[data.index(data.startIndex, offsetBy: range.lowerBound) + 4] == 2 else {
            failures.append("broken-table fixture has no pairing")
            return
        }
        // The last two attack indexes are a permutation. Make them the same.
        var bytes = [UInt8](data)
        let end = range.upperBound
        guard end - range.lowerBound >= 8 else { return }
        bytes.replaceSubrange((end - 4)..<end, with: bytes[(end - 8)..<(end - 4)])
        let opened = try MIDIScore.parse(data: Data(bytes))
        if opened.notes.count != 2 {
            failures.append("broken pairing dropped the notes")
        }
        if opened.markMatches {
            failures.append("broken pairing still matched")
        }
    }

    private static func checkTheme(_ failures: inout [String]) throws {
        let root = "/Users/timbestler/SynologyDrive/Downloads/MIDI Files"
        let source = URL(fileURLWithPath: root + "/Tetris - B Theme.mid")
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let loaded = try MIDIScore.load(url: source)
        if samePitchOverlap(loaded.notes) {
            failures.append("B Theme already overlaps a pitch")
        }
        let quarter = MIDIScore.ticks(for: .quarter, score: loaded.score)
        let jobs: [(String, ScoreUnit, Int)] = [
            ("note", .note, 1),
            ("tick", .tick, 1),
            ("span", .span, quarter),
            ("all", .all, quarter),
        ]
        for job in jobs {
            let folded = try ScoreFold.permute(
                notes: loaded.notes,
                tracks: loaded.score.tracks,
                format: loaded.score.format,
                division: loaded.score.ticksPerQuarter,
                key: "paper",
                passes: nil,
                unit: job.1,
                spanTicks: job.2,
                reverseRight: false,
                reverse: false
            )
            if job.1 != .all && !samePitchOverlap(folded.notes) {
                failures.append("B Theme \(job.0) did not overlap a pitch")
            }
            var stored = loaded
            stored.notes = folded.notes
            stored.mark = folded.mark
            let data = try MIDIScore.encode(
                score: stored.score,
                notes: stored.notes,
                mark: stored.mark,
                includeNote: true
            )
            let folder = FileManager.default.temporaryDirectory
            let url = folder.appendingPathComponent("dragonscore-b-theme-\(job.0)-\(UUID().uuidString).mid")
            defer { try? FileManager.default.removeItem(at: url) }
            try data.write(to: url)
            let opened = try MIDIScore.load(url: url)
            if !opened.markMatches {
                failures.append("B Theme \(job.0) reopen missed the checksum")
                continue
            }
            if musical(opened.notes) != musical(folded.notes) {
                failures.append("B Theme \(job.0) reopen changed a length")
            }
            let back = try ScoreFold.restore(
                notes: opened.notes,
                tracks: opened.score.tracks,
                format: opened.score.format,
                division: opened.score.ticksPerQuarter,
                mark: opened.mark!,
                phrase: "paper"
            )
            if musical(back) != musical(loaded.notes) {
                failures.append("B Theme \(job.0) restore missed")
            }
        }
        for name in ["dragon-note", "dragon-tick", "dragon-span"] {
            let url = URL(fileURLWithPath: root + "/Tetris - B Theme.\(name).mid")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let old = try MIDIScore.load(url: url)
            if old.notes.isEmpty {
                failures.append("\(name) did not play")
            }
            if old.markMatches {
                failures.append("\(name) matched without a pairing record")
            }
        }
    }

    private static func roundTrip(_ notes: [Note], formatTracks: Int) throws -> LoadedScore {
        let data = try MIDIScore.encode(
            score: bareScore(tracks: formatTracks),
            notes: notes,
            mark: mark(for: notes, tracks: formatTracks),
            includeNote: true
        )
        return try MIDIScore.parse(data: data)
    }

    private static func bareScore(tracks: Int) -> Score {
        Score(
            format: tracks > 1 ? 1 : 0,
            ticksPerQuarter: 480,
            tracks: Array(repeating: [], count: tracks),
            name: "Pair",
            numerator: 4,
            denominator: 4,
            tempos: [TempoMark(tick: 0, microsecondsPerQuarter: 500_000)]
        )
    }

    private static func mark(for notes: [Note], tracks: Int) -> FoldMark {
        let score = bareScore(tracks: tracks)
        return FoldMark(
            unit: .note,
            spanTicks: 1,
            passes: 1,
            keyed: false,
            reverseRight: false,
            automatic: false,
            holdDrums: false,
            walkPedal: false,
            division: score.ticksPerQuarter,
            format: score.format,
            segments: notes.count,
            horizon: ScoreFold.horizon(notes: notes, tracks: score.tracks),
            crc: NoteCRC.hash(notes)
        )
    }

    private static func samePitchOverlap(_ notes: [Note]) -> Bool {
        var groups: [String: [Note]] = [:]
        for note in notes {
            groups["\(note.track).\(note.channel).\(note.pitch)", default: []].append(note)
        }
        for group in groups.values {
            let ordered = group.sorted { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.sequence < rhs.sequence
            }
            for index in ordered.indices {
                let note = ordered[index]
                let end = note.start + max(note.duration, 0)
                var next = index + 1
                while next < ordered.count, ordered[next].start < end {
                    let otherEnd = ordered[next].start + max(ordered[next].duration, 0)
                    if note.start < otherEnd { return true }
                    next += 1
                }
            }
        }
        return false
    }

    private static func foldPayload(_ data: Data) -> [UInt8]? {
        guard let range = foldPayloadRange(data) else { return nil }
        return Array(data[range])
    }

    private static func foldPayloadRange(_ data: Data) -> Range<Int>? {
        let bytes = [UInt8](data)
        var index = 0
        while index + 3 < bytes.count {
            if bytes[index] == 0xFF, bytes[index + 1] == 0x7F {
                var cursor = index + 2
                var length = 0
                var guards = 0
                var complete = false
                while cursor < bytes.count, guards < 4 {
                    let byte = Int(bytes[cursor])
                    cursor += 1
                    guards += 1
                    length = (length << 7) | (byte & 0x7F)
                    if byte & 0x80 == 0 {
                        complete = true
                        break
                    }
                }
                if complete, length >= 4, cursor + length <= bytes.count {
                    let payload = bytes[cursor..<(cursor + length)]
                    if payload.starts(with: [0x64, 0x73, 0x63, 0x31]) {
                        return cursor..<(cursor + length)
                    }
                }
            }
            index += 1
        }
        return nil
    }

    private static func musical(_ notes: [Note]) -> [String] {
        notes.map { note in
            "\(note.track).\(note.channel).\(note.pitch).\(note.velocity).\(note.offVelocity).\(note.start).\(note.duration)"
        }.sorted()
    }
}
