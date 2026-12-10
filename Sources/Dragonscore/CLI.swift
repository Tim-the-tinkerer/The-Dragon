import Foundation

struct UsageError: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum CLI {
    static let usage = """
    Dragonscore — fold a MIDI file on the Heighway dragon

    Usage:
      Dragonscore
      Dragonscore --self-test
      Dragonscore --version
      Dragonscore --demo --out tune.dragon.mid
      Dragonscore --input tune.mid --out tune.dragon.mid
      Dragonscore --input tune.mid --key paper --passes 4 --unit span --span quarter --out tune.dragon.mid
      Dragonscore --restore --input tune.dragon.mid --key paper --out tune.mid

    Options:
      --demo              Fold the built-in tune instead of a file.
      --input PATH        MIDI to read. .mid, .midi, and .kar.
      --out PATH          MIDI to write. Replaces a file already there.
      --key PHRASE        Case sensitive. Empty is the plain curve.
      --passes N          1 through 7. Omit it and the phrase decides.
      --unit note|tick|span|all|split
                          Default span. Note gives each channel its own dragon.
                          All runs note, then tick, then span.
                          Split sends pitches down the phrase and durations down the mirror.
                          Note, split, and all leave channel 10, the drum kit, on its attacks.
      --fold-kit          Include channel 10 in a note, split, or all fold.
      --walk-pedal        In span and all, sustain, expression, and pitch bend move with the span.
      --span eighth|quarter|half|bar|whole|N
                          Span length. Default quarter. A number is ticks.
      --reverse-turns     In span and all, a right turn plays that span from its far end.
      --restore           Put a folded file back. The note supplies the settings.
      --plain             Write the folded MIDI without the fold note.

    The original file is never the output. A folded MIDI file plays in any player.
    The phrase is not stored. Restore needs the same phrase.
    """

    static func isJob(_ args: [String]) -> Bool {
        args.contains("--out") || args.contains("--input") || args.contains("--demo")
            || args.contains("--restore") || args.contains("--plain") || args.contains("--key")
            || args.contains("--passes") || args.contains("--unit") || args.contains("--span")
            || args.contains("--reverse-turns") || args.contains("--fold-kit")
            || args.contains("--walk-pedal")
            || args.contains { $0.hasPrefix("--key=") || $0.hasPrefix("--out=") || $0.hasPrefix("--input=") }
    }

    static func perform(_ args: [String]) throws -> String {
        var demo = false
        var restore = false
        var plainNote = false
        var input: String?
        var out: String?
        var key = ""
        var passes: Int?
        var unit = ScoreUnit.span
        var spanText = "quarter"
        var reverseRight = false
        var foldKit = false
        var walkPedal = false

        var index = 1
        while index < args.count {
            let arg = args[index]
            func take(_ name: String) throws -> String {
                if let range = arg.range(of: "="), arg.hasPrefix(name + "=") {
                    return String(arg[range.upperBound...])
                }
                guard index + 1 < args.count else {
                    throw UsageError(message: "\(name) needs a value")
                }
                index += 1
                return args[index]
            }
            switch arg {
            case "--demo":
                demo = true
            case "--restore":
                restore = true
            case "--plain":
                plainNote = true
            case "--reverse-turns":
                reverseRight = true
            case "--fold-kit":
                foldKit = true
            case "--walk-pedal":
                walkPedal = true
            case "--help", "-h", "--version", "--self-test":
                break
            case _ where arg == "--key" || arg.hasPrefix("--key="):
                key = try take("--key")
            case _ where arg == "--out" || arg.hasPrefix("--out="):
                out = try take("--out")
            case _ where arg == "--input" || arg.hasPrefix("--input="):
                input = try take("--input")
            case _ where arg == "--passes" || arg.hasPrefix("--passes="):
                let raw = try take("--passes")
                guard let number = Int(raw), (1...7).contains(number) else {
                    throw UsageError(message: "Passes must be 1 through 7.")
                }
                passes = number
            case _ where arg == "--unit" || arg.hasPrefix("--unit="):
                switch try take("--unit").lowercased() {
                case "note": unit = .note
                case "tick": unit = .tick
                case "span": unit = .span
                case "all": unit = .all
                case "split": unit = .split
                default:
                    throw UsageError(message: "Unit must be note, tick, span, all, or split.")
                }
            case _ where arg == "--span" || arg.hasPrefix("--span="):
                spanText = try take("--span")
            default:
                throw UsageError(message: "Unknown option \(arg).")
            }
            index += 1
        }

        guard let out else { throw UsageError(message: "--out is required.") }
        var destination = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
        let ext = destination.pathExtension.lowercased()
        if ext != "mid" && ext != "midi" {
            destination.appendPathExtension("mid")
        }

        let loaded: LoadedScore
        let opened: URL?
        if demo {
            loaded = Demo.make()
            opened = nil
        } else if let input {
            let url = URL(fileURLWithPath: (input as NSString).expandingTildeInPath)
            loaded = try MIDIScore.load(url: url)
            opened = url
        } else {
            throw UsageError(message: "Give --input or --demo.")
        }

        let writing: LoadedScore
        let includeNote: Bool
        if restore {
            guard let mark = loaded.mark, loaded.markMatches else {
                if loaded.mark != nil {
                    throw FoldError(message: "The fold note does not match the notes. The file still plays.")
                }
                throw FoldError(message: "This file has no fold note.")
            }
            let undone = try ScoreFold.restoring(
                notes: loaded.notes,
                tracks: loaded.score.tracks,
                format: loaded.score.format,
                division: loaded.score.ticksPerQuarter,
                mark: mark,
                phrase: key
            )
            var restoredScore = loaded.score
            restoredScore.tracks = undone.tracks
            writing = LoadedScore(score: restoredScore, notes: undone.notes, mark: nil, markMatches: false)
            includeNote = false
        } else {
            let span = try spanTicks(spanText, score: loaded.score)
            let folded = try ScoreFold.permute(
                notes: loaded.notes,
                tracks: loaded.score.tracks,
                format: loaded.score.format,
                division: loaded.score.ticksPerQuarter,
                key: key,
                passes: passes,
                unit: unit,
                spanTicks: unit.usesSpan ? span : 1,
                reverseRight: unit.usesSpan && reverseRight,
                reverse: false,
                holdDrums: unit.holdsKit && !foldKit,
                walkPedal: unit.usesSpan && walkPedal
            )
            var next = loaded
            next.notes = folded.notes
            next.score.tracks = folded.tracks
            next.mark = folded.mark
            next.markMatches = true
            writing = next
            includeNote = !plainNote
        }

        let data = try MIDIScore.encode(
            score: writing.score,
            notes: writing.notes,
            mark: writing.mark,
            includeNote: includeNote && writing.mark != nil
        )
        try MIDIScore.write(data, to: destination, replacing: opened)
        let kind = restore ? "Restored" : "Folded"
        return "\(kind) \(writing.notes.count) notes → \(destination.path)"
    }

    private static func spanTicks(_ text: String, score: Score) throws -> Int {
        switch text.lowercased() {
        case "eighth": return MIDIScore.ticks(for: .eighth, score: score)
        case "quarter": return MIDIScore.ticks(for: .quarter, score: score)
        case "half": return MIDIScore.ticks(for: .half, score: score)
        case "bar": return MIDIScore.ticks(for: .bar, score: score)
        case "whole": return max(1, score.ticksPerQuarter * 4)
        default:
            guard let number = Int(text), number >= 1 else {
                throw UsageError(message: "Span must be eighth, quarter, half, bar, whole, or a number of ticks.")
            }
            return number
        }
    }
}

extension CLI {
    /// Runs a command-line job. `nil` means these arguments asked for the window.
    static func command(_ args: [String]) -> Int32? {
        if args.contains("--self-test") {
            if let err = SelfTest.run() {
                fputs("SELF-TEST FAILED:\n\(err)\n", stderr)
                return 1
            }
            print("SELF-TEST OK")
            return 0
        }
        if args.contains("--help") || args.contains("-h") {
            print(usage)
            return 0
        }
        if args.contains("--version") {
            print("\(AppInfo.name) \(AppInfo.version) (\(AppInfo.build))")
            return 0
        }
        if isJob(args) {
            do {
                print(try perform(args))
                return 0
            } catch let error as UsageError {
                fputs("Dragonscore: \(error.message)\n\(usage)\n", stderr)
                return 2
            } catch {
                fputs("Dragonscore: \(error.localizedDescription)\n", stderr)
                return 1
            }
        }
        return nil
    }
}
