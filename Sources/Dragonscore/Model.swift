import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var phrase = ""
    @Published var showPhrase = false
    @Published var passes = 0
    @Published var unit: ScoreUnit = .span
    @Published var spanChoice: SpanChoice = .quarter
    @Published var reverseRight = false
    /// Note, Split, and All leave channel 10 on its attacks unless this is off.
    @Published var holdDrums = true
    /// Span and All carry sustain, expression, and pitch bend with the span when this is on.
    @Published var walkPedal = false
    @Published var includeNote = true
    @Published var treatAsFolded = false
    @Published var hearFolded = false
    @Published var status = "A short tune is loaded. Drop a MIDI file anywhere."
    @Published var fileLine = ""
    @Published var busy = false
    @Published var alertMessage: String?
    @Published var showHelp = false
    @Published var targeted = false
    @Published var drawing = Curve.Drawing(vertices: [], headline: "", detail: "")
    @Published var shownPass = 0
    @Published var roll: [RollNote] = []
    @Published var rollFolded = false
    @Published var playhead = 0.0
    @Published var isPlaying = false
    @Published var volume = 0.85

    private var plain: LoadedScore?
    private var folded: LoadedScore?
    private var openedURL: URL?
    private var job = 0
    private let playback = Playback()

    private init() {
        playback.startEngine()
        useTune()
    }

    var passCount: Int { drawingPasses.count }

    var canFold: Bool { plain != nil && !busy && limitText == nil }

    var canRestore: Bool {
        guard !busy else { return false }
        if let folded, folded.markMatches { return true }
        return treatAsFolded && (folded ?? plain) != nil
    }

    var canExportFolded: Bool { folded != nil && !busy }

    var canSavePlain: Bool { plain != nil && !busy }

    var canFoldAgain: Bool { folded != nil && !busy }

    var segmentCount: Int {
        guard let source = pictureSource else { return 0 }
        return ScoreFold.pictureSegments(
            notes: source.notes,
            horizon: curveHorizon(of: source),
            unit: unit,
            spanTicks: currentSpan(for: source.score),
            holdDrums: keepingKit
        )
    }

    /// Counts for All, taken from the score on screen. The span stage measures again after note and tick move.
    var allWalkLine: String? {
        guard unit == .all, let source = pictureSource else { return nil }
        let notes = ScoreFold.pitched(source.notes, holding: holdDrums)
        let horizon = ScoreFold.horizon(notes: notes, tracks: source.score.tracks)
        let span = currentSpan(for: source.score)
        let channel = ScoreFold.pictureSegments(notes: notes, horizon: horizon, unit: .note, spanTicks: span, holdDrums: holdDrums)
        let moments = ScoreFold.segments(notes: notes, horizon: horizon, unit: .tick, spanTicks: span)
        let spans = ScoreFold.segments(notes: notes, horizon: horizon, unit: .span, spanTicks: span)
        return "\(channel) on the longest channel, \(moments) moments, \(spans) spans. The curve draws the longest."
    }

    var spanTicks: Int {
        let score = pictureSource?.score ?? Demo.make().score
        return currentSpan(for: score)
    }

    var tailTicks: Int {
        guard unit == .span, let source = pictureSource else { return 0 }
        return ScoreFold.spanLayout(horizon: horizon(of: source), span: currentSpan(for: source.score)).tailTicks
    }

    var limitText: String? {
        guard let source = pictureSource else { return nil }
        return ScoreFold.limitMessage(
            notes: source.notes,
            horizon: curveHorizon(of: source),
            unit: unit,
            spanTicks: currentSpan(for: source.score),
            holdDrums: keepingKit
        )
    }

    func tick() {
        playback.pump()
        playback.volume = volume
        isPlaying = playback.isPlaying
        playhead = playback.progress
    }

    func setVolume(_ value: Double) {
        volume = min(1, max(0, value))
        playback.volume = volume
    }

    func togglePlay() {
        if isPlaying {
            stop()
            return
        }
        guard let source = audible() else { return }
        playback.volume = volume
        playback.play(score: source.score, notes: source.notes)
        isPlaying = playback.isPlaying
        playhead = 0
    }

    func stop() {
        playback.stop()
        isPlaying = false
        playhead = 0
    }

    func hear(_ foldedSide: Bool) {
        let wasPlaying = isPlaying
        if wasPlaying { stop() }
        hearFolded = foldedSide && folded != nil
        publishRoll()
        if wasPlaying { togglePlay() }
    }

    func stepPass(_ delta: Int) {
        let count = passCount
        guard count > 1 else { return }
        shownPass = (shownPass + delta % count + count) % count
        refreshPicture()
    }

    func setPasses(_ value: Int) {
        passes = value
        shownPass = 0
        refreshPicture()
    }

    func useTune() {
        guard !busy else { return }
        stop()
        openedURL = nil
        treatAsFolded = false
        let tune = Demo.make()
        plain = tune
        folded = nil
        hearFolded = false
        publishRoll()
        refreshPicture()
        fileLine = describe(tune)
        status = "Tune. Two bars, piano and bass. Drop a MIDI file to fold that instead."
        retitle(nil)
    }

    func openPanel() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Open MIDI"
        panel.message = "Choose a MIDI file to fold."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.midi]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url)
    }

    func load(_ url: URL) {
        guard !busy else {
            status = "Wait for the fold to finish."
            return
        }
        stop()
        busy = true
        status = "Reading \(url.lastPathComponent)…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try MIDIScore.load(url: url) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let loaded):
                    self.take(loaded, from: url)
                case .failure(let error):
                    self.alertMessage = error.localizedDescription
                    self.status = error.localizedDescription
                }
            }
        }
    }

    func fold() {
        guard let source = plain else {
            alertMessage = folded == nil
                ? "Open a MIDI file first."
                : "Restore this file before folding it again. Fold Again is in the File menu."
            return
        }
        if let limit = ScoreFold.limitMessage(
            notes: source.notes,
            horizon: curveHorizon(of: source),
            unit: unit,
            spanTicks: currentSpan(for: source.score),
            holdDrums: unit.holdsKit && holdDrums
        ) {
            alertMessage = limit
            return
        }
        let phrase = self.phrase
        let passes = self.passes == 0 ? nil : self.passes
        let unit = self.unit
        let span = currentSpan(for: source.score)
        let reverseRight = unit.usesSpan && self.reverseRight
        let keepKit = unit.holdsKit && self.holdDrums
        let walkPedal = unit.usesSpan && self.walkPedal
        startJob(status: "Folding…") {
            try ScoreFold.permute(
                notes: source.notes,
                tracks: source.score.tracks,
                format: source.score.format,
                division: source.score.ticksPerQuarter,
                key: phrase,
                passes: passes,
                unit: unit,
                spanTicks: span,
                reverseRight: reverseRight,
                reverse: false,
                holdDrums: keepKit,
                walkPedal: walkPedal
            )
        } finish: { notes, tracks, mark in
            var next = source
            next.notes = notes
            next.score.tracks = tracks
            next.mark = mark
            next.markMatches = true
            self.folded = next
            self.hearFolded = true
            self.treatAsFolded = false
            self.publishRoll()
            self.refreshPicture()
            var line = "Folded in \(mark.passes) pass\(mark.passes == 1 ? "" : "es"), \(mark.unitLine)."
            let tail = unit.usesSpan
                ? ScoreFold.spanLayout(horizon: mark.horizon, span: mark.spanTicks).tailTicks
                : 0
            if tail > 0 {
                line += " The last \(tail) ticks stay put."
            }
            if mark.reverseRight {
                line += " Right turns play from the far end of the span."
            }
            if mark.walkPedal {
                line += " Sustain, expression, and pitch bend walk with the span."
            }
            if notes == source.notes {
                line += " One segment, so the notes did not move."
            }
            self.status = line
            self.restartIfPlaying()
        }
    }

    func foldAgain() {
        guard let current = folded else {
            alertMessage = "Fold a score first."
            return
        }
        var asPlain = current
        asPlain.mark = nil
        asPlain.markMatches = false
        plain = asPlain
        folded = nil
        hearFolded = false
        publishRoll()
        status = "The folded score is now the plain score. Fold runs another rearrangement."
        fold()
    }

    func restore() {
        let phrase = self.phrase
        let input: LoadedScore
        let mark: FoldMark
        let freeze: Bool
        if let folded, folded.markMatches, let existing = folded.mark {
            input = folded
            mark = existing
            freeze = true
        } else if treatAsFolded, let candidate = folded ?? plain {
            input = candidate
            do {
                let chosen: Int? = passes == 0 ? nil : passes
                let plan = try Curve.plan(key: phrase, passes: chosen)
                let span = unit.usesSpan ? currentSpan(for: candidate.score) : 1
                let horizon = horizon(of: candidate)
                if let limit = ScoreFold.limitMessage(
                    notes: candidate.notes,
                    horizon: horizon,
                    unit: unit,
                    spanTicks: span
                ) {
                    throw FoldError(message: limit)
                }
                mark = FoldMark(
                    unit: unit,
                    spanTicks: unit.usesSpan ? span : 1,
                    passes: plan.count,
                    keyed: !phrase.isEmpty,
                    reverseRight: unit.usesSpan && reverseRight,
                    automatic: chosen == nil && !phrase.isEmpty,
                    holdDrums: unit.holdsKit && holdDrums,
                    walkPedal: unit.usesSpan && walkPedal,
                    division: candidate.score.ticksPerQuarter,
                    format: candidate.score.format,
                    segments: ScoreFold.segments(
                        notes: candidate.notes,
                        horizon: horizon,
                        unit: unit,
                        spanTicks: span
                    ),
                    horizon: horizon,
                    crc: NoteCRC.hash(candidate.notes)
                )
            } catch {
                alertMessage = error.localizedDescription
                return
            }
            freeze = false
        } else {
            alertMessage = "Nothing here is folded. Open a Dragonscore MIDI file, or turn on Treat as folded."
            return
        }
        startJob(status: "Restoring…") {
            let undone = try ScoreFold.restoring(
                notes: input.notes,
                tracks: input.score.tracks,
                format: input.score.format,
                division: input.score.ticksPerQuarter,
                mark: mark,
                phrase: phrase
            )
            return (undone.notes, undone.tracks, mark)
        } finish: { notes, tracks, mark in
            var restored = input
            restored.notes = notes
            restored.score.tracks = tracks
            restored.mark = nil
            restored.markMatches = false
            self.plain = restored
            if self.folded == nil || !freeze {
                var kept = input
                kept.mark = freeze ? mark : nil
                kept.markMatches = freeze
                self.folded = kept
            }
            self.hearFolded = false
            self.treatAsFolded = !freeze
            self.publishRoll()
            self.refreshPicture()
            self.status = mark.keyed
                ? "Restored with this phrase. A wrong phrase is a different arrangement, not the score."
                : "Restored. This fold used no phrase."
            self.restartIfPlaying()
        }
    }

    func exportFolded() {
        guard let folded else {
            alertMessage = "Fold the score before exporting it."
            return
        }
        let suggested = suggestedURL(folded: true)
        savePanel(title: "Export Folded MIDI", name: suggested.name, directory: suggested.directory) { url in
            self.write(folded, to: url, includeNote: self.includeNote && folded.mark != nil, label: "Exported")
        }
    }

    func savePlain() {
        guard let plain else {
            alertMessage = "There is no plain score to save."
            return
        }
        let suggested = suggestedURL(folded: false)
        savePanel(title: "Save Plain MIDI", name: suggested.name, directory: suggested.directory) { url in
            var clean = plain
            clean.mark = nil
            self.write(clean, to: url, includeNote: false, label: "Saved")
        }
    }

    func refreshPicture() {
        let source = pictureSource
        let segments = source.map {
            ScoreFold.pictureSegments(
                notes: $0.notes,
                horizon: horizon(of: $0),
                unit: unit,
                spanTicks: currentSpan(for: $0.score)
            )
        } ?? 0
        let unitLine: String
        switch unit {
        case .note: unitLine = "note"
        case .tick: unitLine = "tick"
        case .span: unitLine = "span \(source.map { currentSpan(for: $0.score) } ?? 0)"
        case .all: unitLine = "all"
        case .split: unitLine = "split"
        }
        do {
            let passes = try Curve.plan(key: phrase, passes: passes == 0 ? nil : passes)
            if shownPass >= passes.count { shownPass = 0 }
            drawing = try Curve.drawing(segments: max(segments, 1), passes: passes, shown: shownPass, unitLine: unitLine)
        } catch {
            drawing = Curve.Drawing(vertices: [], headline: "No pass.", detail: error.localizedDescription)
        }
    }

    // MARK: - Private

    private var drawingPasses: [Curve.Pass] {
        (try? Curve.plan(key: phrase, passes: passes == 0 ? nil : passes)) ?? []
    }

    private var pictureSource: LoadedScore? {
        if hearFolded, let folded { return folded }
        return plain ?? folded
    }

    private func audible() -> LoadedScore? {
        if hearFolded, let folded { return folded }
        if let plain { return plain }
        return folded
    }

    private func horizon(of loaded: LoadedScore) -> Int {
        ScoreFold.horizon(notes: loaded.notes, tracks: loaded.score.tracks)
    }

    /// Leave the kit is on, and this unit is one that moves pitches.
    private var keepingKit: Bool { unit.holdsKit && holdDrums }

    /// The length the picture and the cap use. A held kit is left out of it.
    private func curveHorizon(of loaded: LoadedScore) -> Int {
        ScoreFold.horizon(
            notes: ScoreFold.pitched(loaded.notes, holding: keepingKit),
            tracks: loaded.score.tracks
        )
    }

    private func currentSpan(for score: Score) -> Int {
        MIDIScore.ticks(for: spanChoice, score: score)
    }

    private func take(_ loaded: LoadedScore, from url: URL) {
        openedURL = url
        treatAsFolded = false
        if let mark = loaded.mark, loaded.markMatches {
            plain = nil
            folded = loaded
            hearFolded = true
            unit = mark.unit
            passes = mark.passes
            reverseRight = mark.reverseRight
            if mark.unit.holdsKit {
                holdDrums = mark.holdDrums
            }
            if mark.unit.usesSpan {
                walkPedal = mark.walkPedal
            }
            shownPass = 0
            if mark.unit.usesSpan, let choice = MIDIScore.choice(matching: mark.spanTicks, score: loaded.score) {
                spanChoice = choice
            }
        } else {
            plain = loaded
            folded = nil
            hearFolded = false
        }
        publishRoll()
        refreshPicture()
        fileLine = describe(loaded)
        var line = "\(loaded.score.name). \(loaded.notes.count) notes · \(meter(loaded.score)) · \(tempo(loaded.score))."
        if let mark = loaded.mark, loaded.markMatches {
            line += mark.keyed
                ? " Folded, \(mark.passes) passes, \(mark.unitLine). It needs the phrase."
                : " Folded, \(mark.passes) passes, \(mark.unitLine). No phrase."
            if mark.reverseRight { line += " Right turns play from the far end of the span." }
            if mark.walkPedal { line += " Sustain, expression, and pitch bend walk with the span." }
        } else if loaded.mark != nil {
            line += " A fold note is here, but it does not match the notes. It still plays."
        }
        status = line
        retitle(loaded.score.name)
    }

    private func publishRoll() {
        let source = audible()
        let showingFold = hearFolded && folded != nil
        rollFolded = showingFold
        guard let source else {
            roll = []
            return
        }
        let horizon = horizon(of: source)
        let length = max(0.000_1, Timeline.seconds(
            tick: horizon,
            ticksPerQuarter: source.score.ticksPerQuarter,
            tempos: source.score.tempos
        ))
        roll = source.notes.map { note in
            let start = Timeline.seconds(tick: note.start, ticksPerQuarter: source.score.ticksPerQuarter, tempos: source.score.tempos)
            let end = Timeline.seconds(tick: note.start + max(0, note.duration), ticksPerQuarter: source.score.ticksPerQuarter, tempos: source.score.tempos)
            return RollNote(
                start: start / length,
                end: max(start, end) / length,
                pitch: Int(note.pitch),
                channel: Int(note.channel)
            )
        }
    }

    private func describe(_ loaded: LoadedScore) -> String {
        let tracks = loaded.score.tracks.count
        return "\(loaded.score.name) · \(loaded.notes.count) notes · \(tracks) track\(tracks == 1 ? "" : "s") · \(meter(loaded.score)) · \(tempo(loaded.score))"
    }

    private func meter(_ score: Score) -> String {
        "\(score.numerator)/\(score.denominator)"
    }

    private func tempo(_ score: Score) -> String {
        let bpm = 60_000_000.0 / Double(max(1, score.openingMicroseconds))
        let rounded = Int(bpm.rounded())
        return score.tempoChanges ? "\(rounded) bpm, then it changes" : "\(rounded) bpm"
    }

    private func startJob(
        status: String,
        work: @escaping () throws -> (notes: [Note], tracks: [[FixedEvent]], mark: FoldMark),
        finish: @escaping ([Note], [[FixedEvent]], FoldMark) -> Void
    ) {
        job += 1
        let token = job
        busy = true
        self.status = status
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work() }
            DispatchQueue.main.async {
                guard token == self.job else { return }
                self.busy = false
                switch result {
                case .success(let output):
                    finish(output.notes, output.tracks, output.mark)
                case .failure(let error):
                    self.alertMessage = error.localizedDescription
                    self.status = error.localizedDescription
                }
            }
        }
    }

    private func restartIfPlaying() {
        guard isPlaying else { return }
        stop()
        togglePlay()
    }

    private func suggestedURL(folded: Bool) -> (name: String, directory: URL) {
        let directory = openedURL?.deletingLastPathComponent()
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let stem = stemName(from: openedURL)
        let name = folded ? "\(stem).dragon.mid" : "\(stem).restored.mid"
        return (name, directory)
    }

    private func stemName(from url: URL?) -> String {
        guard let url else { return "Dragonscore" }
        var stem = url.deletingPathExtension().lastPathComponent
        if stem.hasSuffix(".dragon") {
            stem.removeLast(".dragon".count)
        }
        return stem.isEmpty ? "Dragonscore" : stem
    }

    private func savePanel(title: String, name: String, directory: URL, write: @escaping (URL) -> Void) {
        let panel = NSSavePanel()
        panel.title = title
        panel.prompt = "Export"
        panel.nameFieldStringValue = name
        panel.directoryURL = directory
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [.midi]
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, var url = panel.url else { return }
        let ext = url.pathExtension.lowercased()
        if ext != "mid" && ext != "midi" {
            url = url.appendingPathExtension("mid")
        }
        write(url)
    }

    private func write(_ loaded: LoadedScore, to url: URL, includeNote: Bool, label: String) {
        do {
            let data = try MIDIScore.encode(
                score: loaded.score,
                notes: loaded.notes,
                mark: loaded.mark,
                includeNote: includeNote
            )
            try MIDIScore.write(data, to: url, replacing: openedURL)
            status = "\(label) \(url.lastPathComponent). \(loaded.notes.count) notes. The original was left alone."
        } catch {
            alertMessage = error.localizedDescription
            status = error.localizedDescription
        }
    }

    private func retitle(_ name: String?) {
        // The shell owns the window title. The file name stays in fileLine.
        _ = name
    }
}
