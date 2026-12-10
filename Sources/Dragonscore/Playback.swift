import AudioToolbox
import AVFoundation
import Foundation

/// Plays the score on the system DLS synth. Volume is the mixer, not the file.
final class Playback {
    var volume: Double = 0.85 {
        didSet { applyVolume() }
    }

    private(set) var isPlaying = false
    private(set) var progress: Double = 0

    private let engine = AVAudioEngine()
    private let gain = AVAudioMixerNode()
    private var synth: AVAudioUnit?
    private var cues: [Cue] = []
    private var cursor = 0
    private var started: Date?
    private var duration = 0.0
    private var timer: Timer?
    private var ready = false

    func startEngine() {
        guard synth == nil else { return }
        let desc = AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice,
            componentSubType: kAudioUnitSubType_DLSSynth,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        AVAudioUnit.instantiate(with: desc, options: []) { [weak self] unit, _ in
            DispatchQueue.main.async {
                guard let self, let unit else { return }
                self.attach(unit)
            }
        }
    }

    func play(score: Score, notes: [Note]) {
        startEngine()
        stop(resetProgress: false)
        let horizon = ScoreFold.horizon(notes: notes, tracks: score.tracks)
        duration = Timeline.seconds(tick: horizon, ticksPerQuarter: score.ticksPerQuarter, tempos: score.tempos)
        cues = Self.cues(score: score, notes: notes)
        cursor = 0
        progress = 0
        guard duration > 0, !cues.isEmpty else { return }
        isPlaying = true
        started = Date()
        pump()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.pump()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        stop(resetProgress: true)
    }

    func pump() {
        guard isPlaying, let started else { return }
        let elapsed = Date().timeIntervalSince(started)
        while cursor < cues.count, cues[cursor].time <= elapsed + 0.004 {
            fire(cues[cursor])
            cursor += 1
        }
        progress = duration > 0 ? min(1, max(0, elapsed / duration)) : 0
        if elapsed >= duration {
            isPlaying = false
            progress = 1
            silence()
            timer?.invalidate()
            timer = nil
            self.started = nil
        }
    }

    private func stop(resetProgress: Bool) {
        timer?.invalidate()
        timer = nil
        started = nil
        isPlaying = false
        if resetProgress { progress = 0 }
        silence()
    }

    private func attach(_ unit: AVAudioUnit) {
        synth = unit
        engine.attach(unit)
        engine.attach(gain)
        engine.connect(unit, to: gain, format: nil)
        engine.connect(gain, to: engine.mainMixerNode, format: nil)
        applyVolume()
        do {
            engine.prepare()
            try engine.start()
            ready = true
        } catch {
            ready = false
        }
    }

    private func applyVolume() {
        let amp = Float(max(0, min(1, volume)))
        let shaped = amp * amp
        gain.outputVolume = shaped
        if engine.isRunning {
            engine.mainMixerNode.outputVolume = shaped
        }
    }

    private func silence() {
        guard let au = synth?.audioUnit else { return }
        for channel in 0..<16 {
            let status = UInt32(0xB0 | channel)
            MusicDeviceMIDIEvent(au, status, 120, 0, 0)
            MusicDeviceMIDIEvent(au, status, 123, 0, 0)
        }
    }

    private func fire(_ cue: Cue) {
        guard ready, let au = synth?.audioUnit else { return }
        if let sysex = cue.sysex {
            sysex.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                MusicDeviceSysEx(au, base, UInt32(buffer.count))
            }
            return
        }
        MusicDeviceMIDIEvent(au, UInt32(cue.status), UInt32(cue.data1), UInt32(cue.data2), 0)
    }

    private struct Cue {
        var time: Double
        var rank: Int
        var status: UInt8
        var data1: UInt8
        var data2: UInt8
        var sysex: [UInt8]?
    }

    private static func cues(score: Score, notes: [Note]) -> [Cue] {
        var cues: [Cue] = []
        func time(_ tick: Int) -> Double {
            Timeline.seconds(tick: tick, ticksPerQuarter: score.ticksPerQuarter, tempos: score.tempos)
        }
        for track in score.tracks {
            for event in track {
                switch event.message {
                case .channel(let status, let data):
                    guard let first = data.first else { continue }
                    cues.append(Cue(
                        time: time(event.tick),
                        rank: 1,
                        status: status,
                        data1: first,
                        data2: data.count > 1 ? data[1] : 0,
                        sysex: nil
                    ))
                case .sysex(let status, let data):
                    var bytes = [status] + data
                    if status == 0xF0, bytes.last != 0xF7 {
                        bytes.append(0xF7)
                    }
                    cues.append(Cue(time: time(event.tick), rank: 1, status: 0, data1: 0, data2: 0, sysex: bytes))
                case .meta:
                    break
                }
            }
        }
        for note in notes {
            let channel = note.channel & 0x0F
            let velocity = note.velocity == 0 ? 1 : note.velocity
            cues.append(Cue(
                time: time(note.start),
                rank: 2,
                status: 0x90 | channel,
                data1: note.pitch & 0x7F,
                data2: velocity & 0x7F,
                sysex: nil
            ))
            cues.append(Cue(
                time: time(note.start + max(0, note.duration)),
                rank: note.duration == 0 ? 3 : 0,
                status: 0x80 | channel,
                data1: note.pitch & 0x7F,
                data2: note.offVelocity & 0x7F,
                sysex: nil
            ))
        }
        cues.sort { lhs, rhs in
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            return lhs.rank < rhs.rank
        }
        return cues
    }
}
