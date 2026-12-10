import SwiftUI

struct ContentView: View {
    @ObservedObject private var model = AppModel.shared

    private static let passChoices = [0, 1, 2, 3, 4, 5, 6, 7]

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(alignment: .top, spacing: 0) {
                curveColumn
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                controls
                    .frame(width: 420)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(minWidth: 980, minHeight: 700)
        .background(Theme.ink)
        .preferredColorScheme(.dark)
        .onFileDrop(isTargeted: $model.targeted) { urls in
            if let url = urls.first { model.load(url) }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 0)
                .stroke(Theme.brass, lineWidth: model.targeted ? 3 : 0)
                .allowsHitTesting(false)
        )
        .onChange(of: model.phrase) { _ in model.refreshPicture() }
        .onChange(of: model.unit) { _ in model.refreshPicture() }
        .onChange(of: model.spanChoice) { _ in model.refreshPicture() }
        .onChange(of: model.reverseRight) { _ in model.refreshPicture() }
        .onChange(of: model.holdDrums) { _ in model.refreshPicture() }
        .onChange(of: model.walkPedal) { _ in model.refreshPicture() }
        .onReceive(Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()) { _ in
            model.tick()
        }
        .alert("Dragonscore", isPresented: alertShown) {
            Button("OK", role: .cancel) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .sheet(isPresented: $model.showHelp) {
            HelpSheet()
        }
    }

    private var alertShown: Binding<Bool> {
        Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Dragonscore")
                    .font(.system(size: 22, weight: .semibold, design: .serif))
                    .foregroundStyle(Theme.cream)
                Text("Heighway dragon · the notes change places, then the MIDI plays")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Text(model.isPlaying ? "PLAYING" : (model.busy ? "WORKING" : "READY"))
                .font(Theme.monoTiny)
                .foregroundStyle(model.isPlaying ? Theme.brass : Theme.dim)
            Button("How it works") { model.showHelp = true }
                .buttonStyle(.bordered)
                .tint(Theme.brass)
            playButton
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var playButton: some View {
        Button(action: { model.togglePlay() }) {
            ZStack {
                Circle()
                    .fill(model.isPlaying ? Theme.brass : Theme.brass.opacity(0.16))
                    .frame(width: 46, height: 46)
                Circle()
                    .stroke(Theme.brass, lineWidth: 1.4)
                    .frame(width: 46, height: 46)
                Image(systemName: model.isPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(model.isPlaying ? Theme.ink : Theme.brass)
                    .offset(x: model.isPlaying ? 0 : 1)
            }
        }
        .buttonStyle(.plain)
        .help(model.isPlaying ? "Stop" : "Play")
        .accessibilityLabel(model.isPlaying ? "Stop" : "Play")
    }

    private var curveColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                CurveCanvas(vertices: model.drawing.vertices)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("North")
                    .font(Theme.monoTiny)
                    .foregroundStyle(Theme.dim)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.brass.opacity(0.35), lineWidth: 1)
            )

            HStack {
                Text(model.drawing.headline)
                    .font(Theme.monoSmall)
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                Spacer()
                Button(action: { model.stepPass(-1) }) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .tint(Theme.brass)
                .disabled(model.passCount < 2)
                Button(action: { model.stepPass(1) }) {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .tint(Theme.brass)
                .disabled(model.passCount < 2)
            }
            Text(model.drawing.detail)
                .font(Theme.monoTiny)
                .foregroundStyle(Theme.muted)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

            VStack(alignment: .leading, spacing: 6) {
                Text(model.rollFolded ? "FOLDED" : "PLAIN")
                    .font(Theme.monoTiny)
                    .foregroundStyle(Theme.dim)
                RollCanvas(notes: model.roll, playhead: model.isPlaying ? model.playhead : 0, folded: model.rollFolded)
                    .frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.brass.opacity(0.28), lineWidth: 1)
                    )
            }
        }
        .padding(16)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Group {
                    if model.showPhrase {
                        TextField("Phrase", text: $model.phrase, prompt: Text("Phrase. Empty is the plain curve."))
                    } else {
                        SecureField("Phrase", text: $model.phrase, prompt: Text("Phrase. Empty is the plain curve."))
                    }
                }
                .textFieldStyle(.roundedBorder)
                Button(model.showPhrase ? "Hide" : "Show") { model.showPhrase.toggle() }
                    .buttonStyle(.bordered)
                    .tint(Theme.brass)
            }

            HStack {
                Text("Passes")
                    .foregroundStyle(Theme.muted)
                Spacer()
                Picker("Passes", selection: $model.passes) {
                    ForEach(Self.passChoices, id: \.self) { value in
                        Text(value == 0 ? "Automatic" : "\(value)").tag(value)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 160)
                .onChange(of: model.passes) { _ in
                    model.shownPass = 0
                    model.refreshPicture()
                }
            }
            .font(.callout)

            Picker("Unit", selection: $model.unit) {
                ForEach(ScoreUnit.allCases) { unit in
                    Text(unit.title).tag(unit)
                }
            }
            .pickerStyle(.segmented)
            Text(model.unit.detail)
                .font(.caption)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)

            if model.unit.holdsKit {
                Toggle("Leave the kit", isOn: $model.holdDrums)
                    .toggleStyle(.checkbox)
                    .foregroundStyle(Theme.cream)
                Text("Channel 10 stays on its attacks, so a snare stays a snare. Turn this off and the kit walks with the other channels.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.unit.usesSpan {
                Picker("Span", selection: $model.spanChoice) {
                    ForEach(SpanChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                Text(spanCaption)
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Reverse right turns", isOn: $model.reverseRight)
                    .toggleStyle(.checkbox)
                    .foregroundStyle(Theme.cream)
                Text("A span plays from its far end when that step of the curve turns right. Each note keeps its length.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Walk the pedal", isOn: $model.walkPedal)
                    .toggleStyle(.checkbox)
                    .foregroundStyle(Theme.cream)
                Text("Sustain, expression, and pitch bend that sit inside a span move with that span. Other messages stay on their ticks.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(layoutLine)
                .font(Theme.monoTiny)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Hear", selection: hearBinding) {
                Text("Plain").tag(false)
                Text("Folded").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(!model.canSavePlain || !model.canExportFolded)

            HStack {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(Theme.dim)
                Slider(value: volumeBinding, in: 0...1)
                    .tint(Theme.brass)
            }
            Text("Volume is playback only. The exported file is full level.")
                .font(.caption)
                .foregroundStyle(Theme.dim)

            Toggle("Write the fold note", isOn: $model.includeNote)
                .toggleStyle(.checkbox)
                .foregroundStyle(Theme.cream)
            Text("The note is a sequencer message at the start. Players ignore it. The phrase is not in the file.")
                .font(.caption)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Treat as folded", isOn: $model.treatAsFolded)
                .toggleStyle(.checkbox)
                .foregroundStyle(Theme.cream)
            Text("For a MIDI file that was folded with the note turned off. Restore then uses the settings above.")
                .font(.caption)
                .foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Fold") { model.fold() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brassDeep)
                    .disabled(!model.canFold)
                Button("Restore") { model.restore() }
                    .buttonStyle(.bordered)
                    .tint(Theme.brass)
                    .disabled(!model.canRestore)
                Button("Export MIDI") { model.exportFolded() }
                    .buttonStyle(.bordered)
                    .tint(Theme.brass)
                    .disabled(!model.canExportFolded)
            }
            HStack(spacing: 8) {
                Button("Open…") { model.openPanel() }
                    .buttonStyle(.bordered)
                    .tint(Theme.brass)
                    .disabled(model.busy)
                Button("Save Plain…") { model.savePlain() }
                    .buttonStyle(.bordered)
                    .tint(Theme.brass)
                    .disabled(!model.canSavePlain)
                Button("Tune") { model.useTune() }
                    .buttonStyle(.bordered)
                    .tint(Theme.brass)
                    .disabled(model.busy)
            }

            Text(model.fileLine)
                .font(Theme.monoTiny)
                .foregroundStyle(Theme.cream)
                .textSelection(.enabled)
            Text(model.status)
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Text("Drop MIDI anywhere. The original file is left alone.")
                .font(.caption)
                .foregroundStyle(Theme.dim)
        }
        .padding(16)
        .background(Theme.ink)
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { model.volume },
            set: { model.setVolume($0) }
        )
    }

    private var hearBinding: Binding<Bool> {
        Binding(
            get: { model.hearFolded },
            set: { model.hear($0) }
        )
    }

    private var spanCaption: String {
        let ticks = model.spanTicks
        switch model.spanChoice {
        case .eighth: return "\(ticks) ticks. An eighth note of this file."
        case .quarter: return "\(ticks) ticks. A quarter note of this file."
        case .half: return "\(ticks) ticks. A half note of this file."
        case .bar: return "\(ticks) ticks. One bar at the opening meter."
        }
    }

    private var layoutLine: String {
        if let limit = model.limitText { return limit }
        let place = model.unit == .note || model.unit == .split ? "on the longest channel" : "on the curve"
        var line = model.allWalkLine
            ?? "\(model.segmentCount) segment\(model.segmentCount == 1 ? "" : "s") \(place)."
        if model.passCount > 0 {
            line += " \(model.passCount) pass\(model.passCount == 1 ? "" : "es")."
        }
        if model.tailTicks > 0 {
            line += " Last \(model.tailTicks) ticks stay put."
        }
        return line
    }
}

struct HelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How the fold works")
                .font(.system(size: 20, weight: .semibold, design: .serif))
                .foregroundStyle(Theme.cream)
            Text("""
            The Heighway dragon is a strip of paper folded in half, over and over, always the same way, then opened so each fold is a right angle. Dragonscore lays the notes on that path. The file you export is those same notes, read back in page order.

            Nothing is added and nothing is removed. A player plays the scramble. Restore, with the same phrase, puts every note back.

            Span keeps a short stretch of the score together, so you can still hear scraps of the tune. Tick keeps every note that starts on one tick together, so a chord stays a chord. Note gives each channel its own dragon. Channel 1 walks the phrase. Channel 2 walks the mirror, and they alternate, so a note stays on its channel. Split sends the pitches down the phrase and the durations down the mirror. The attacks stay, so each channel keeps its rhythm. All runs note, then tick, then span, on the same passes. Restore undoes the span, then the tick, then the note. The span length is measured after the note and the tick have moved.

            Channel 10 is the drum kit. Leave the kit is on for Note, Split, and All, so a snare stays a snare. Turn it off and those hits walk with the other channels. Tick and Span still move the kit in time. The fold note records the switch. An older file that scrambled the kit still restores.

            Reverse right turns is optional, and it starts off. Turn it on and a span on a right-hand corner plays from its far end. Each note keeps its length. A left-hand corner plays forward. Restore, with the same phrase, puts every note back.

            Walk the pedal is optional, and it starts off. Turn it on and sustain, expression, and pitch bend that sit inside a span move with that span, so a chord does not leave its pedal behind. Volume, the program, and the other messages stay where they are. The fold note records the switch.

            Automatic uses one pass when the phrase is empty, and 4 to 7 passes when there is a phrase. A number uses that many passes. The phrase is case sensitive, and it is never written into the file.

            Tempo, the meter, and the other messages stay where they are. The notes move. Bar follows the meter at the start of the file.

            The fold note at the start of the MIDI file tells Dragonscore the unit, the span, the pass count, whether the phrase chose that count, whether right turns play from the far end, whether channel 10 stayed on its attacks, and whether the pedal walked with the span. When the same pitch overlaps on a channel, it also records which release belongs to which attack, so the lengths are still there after the file is opened again. Other players skip it. Turn the note off and the file is ordinary MIDI. Turn on Treat as folded to restore that file with the settings above.

            This only rearranges the score. It is not a lock.
            """)
            .font(.body)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brassDeep)
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(Theme.ink)
    }
}
