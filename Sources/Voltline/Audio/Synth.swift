import Foundation
import os

enum SFX: Int {
    case explosion, tick, boost, pickup, beep, go, checkpoint, lap, scrape, jump, land
    case uiMove, uiSelect, uiBack, roundWin, roundLose, newRecord
}

enum MusicTrack: Int {
    case none, menu, arena, race, results
}

/// Real-time software synthesizer. Everything (soundtrack included) is generated in code.
/// Runs on the audio render thread; the game thread talks to it through a small locked queue
/// and plain parameter floats (benign races on floats are acceptable for audio params).
final class Synth {
    let sr: Float
    private let lock = OSAllocatedUnfairLock()
    private var pending: [(SFX, Float, Float, Float)] = []
    private var pendingMusic: MusicTrack?

    // Mix parameters (written by game thread)
    var master: Float = 0.8
    var musicVol: Float = 0.7
    var sfxVol: Float = 0.9

    // Continuous sounds (written by game thread)
    struct EngineParam { var speed: Float = 0; var boost: Float = 0; var vol: Float = 0; var pan: Float = 0 }
    let engineCount = 3
    let engines: UnsafeMutablePointer<EngineParam> = {
        let p = UnsafeMutablePointer<EngineParam>.allocate(capacity: 3)
        p.initialize(repeating: EngineParam(), count: 3)
        return p
    }()
    var trailHum: Float = 0
    var crackle: Float = 0
    var musicDuck: Float = 1

    init(sampleRate: Float) {
        sr = sampleRate
        delayL = [Float](repeating: 0, count: Int(sampleRate * 1.2))
        delayR = delayL
        voices.reserveCapacity(32)
    }

    func trigger(_ s: SFX, volume: Float, pan: Float, pitch: Float) {
        lock.withLock { pending.append((s, volume, pan, pitch)); if pending.count > 48 { pending.removeFirst() } }
    }

    func setMusic(_ m: MusicTrack) {
        lock.withLock { pendingMusic = m }
    }

    // MARK: Render

    private var rng: UInt32 = 0x1234567
    @inline(__always) private func noise() -> Float {
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
        return Float(rng) / Float(UInt32.max) * 2 - 1
    }

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        lock.withLockIfAvailable {
            for p in pending { startVoice(p.0, vol: p.1, pan: p.2, pitch: p.3) }
            pending.removeAll(keepingCapacity: true)
            if let m = pendingMusic { requestMusic(m); pendingMusic = nil }
        }
        let mv = musicVol * master
        let sv = sfxVol * master
        for i in 0..<frames {
            var l: Float = 0, r: Float = 0
            // Music
            let (ml, mr) = musicSample()
            let duck = musicDuckSmooth
            l += ml * mv * duck
            r += mr * mv * duck
            // SFX
            var sl: Float = 0, sr2: Float = 0
            engineSample(&sl, &sr2)
            trailSample(&sl, &sr2)
            voiceSample(&sl, &sr2)
            l += sl * sv
            r += sr2 * sv
            musicDuckSmooth += (musicDuck - musicDuckSmooth) * 0.0005
            left[i] = softClip(l)
            right[i] = softClip(r)
        }
    }

    @inline(__always) private func softClip(_ x: Float) -> Float {
        let y = x * 0.9
        return y / (1 + abs(y))  * 1.6
    }

    // MARK: Music sequencer

    struct Song {
        var bpm: Float
        var chords: [[Int]]           // midi notes per bar
        var bass: [Int]               // 16 steps: semitone offset from chord root, -99 rest
        var arp: [Int]                // 16 steps: chord tone index (+10 = octave up), -1 rest
        var kick: [Int], snare: [Int], hat: [Int]
        var lead: [Int]               // 64 steps (4 bars) midi, -1 hold/rest, 0 = note off
        var padLevel: Float
        var arpLevel: Float
        var leadLevel: Float
        var bassLevel: Float
        var drumLevel: Float
    }

    static let songs: [MusicTrack: Song] = {
        var s: [MusicTrack: Song] = [:]
        // "Vault Lights" — menu theme, A minor, slow and glassy.
        s[.menu] = Song(bpm: 92,
                        chords: [[57, 60, 64, 71], [53, 57, 60, 64], [50, 53, 57, 60], [52, 56, 59, 62]],
                        bass: [0, -99, -99, -99, 0, -99, -99, 12, -99, -99, 0, -99, -99, -99, 7, -99],
                        arp: [0, 1, 2, 3, 12, 3, 2, 1, 0, 2, 1, 3, 12, 13, 3, 2],
                        kick: [1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0],
                        snare: [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0],
                        hat: [0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 1],
                        lead: [], padLevel: 0.22, arpLevel: 0.09, leadLevel: 0, bassLevel: 0.25, drumLevel: 0.5)
        // "Derezz Protocol" — arena theme, D minor, driving.
        s[.arena] = Song(bpm: 118,
                         chords: [[50, 53, 57], [46, 50, 53], [43, 46, 50], [45, 49, 52]],
                         bass: [0, 0, 12, 0, 0, 0, 12, 0, 0, 0, 12, 0, 0, 7, 12, 0],
                         arp: [0, 1, 2, 11, 12, 11, 2, 1, 0, 2, 11, 2, 12, 2, 11, 1],
                         kick: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0],
                         snare: [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1],
                         hat: [0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0],
                         lead: [74, -1, -1, 72, 74, -1, 77, -1, 76, -1, 74, -1, 72, -1, 69, -1,
                                70, -1, -1, 69, 70, -1, 74, -1, 72, -1, 70, -1, 69, -1, -1, -1,
                                67, -1, 70, -1, 74, -1, 79, -1, 77, -1, 74, -1, 70, -1, 74, -1,
                                73, -1, -1, -1, 76, -1, -1, -1, 81, -1, 79, -1, 76, -1, 73, -1],
                         padLevel: 0.12, arpLevel: 0.07, leadLevel: 0.075, bassLevel: 0.32, drumLevel: 0.7)
        // "Overclock" — race theme, E minor, fast.
        s[.race] = Song(bpm: 128,
                        chords: [[52, 55, 59], [48, 52, 55], [50, 54, 57], [47, 50, 54]],
                        bass: [0, 12, 0, 12, 0, 12, 0, 12, 0, 12, 0, 12, 7, 12, 10, 12],
                        arp: [0, 2, 1, 12, 2, 11, 0, 2, 12, 1, 2, 11, 0, 12, 2, 1],
                        kick: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 0],
                        snare: [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0],
                        hat: [1, 0, 1, 1, 1, 0, 1, 1, 1, 0, 1, 1, 1, 0, 1, 1],
                        lead: [76, -1, 79, -1, 83, -1, 81, 79, 76, -1, -1, -1, 74, -1, 76, -1,
                               72, -1, 76, -1, 79, -1, 77, 76, 72, -1, -1, -1, 71, -1, 72, -1,
                               74, -1, 78, -1, 81, -1, 79, 78, 74, -1, -1, -1, 76, -1, 78, -1,
                               71, -1, 74, -1, 78, -1, 76, 74, 71, -1, 0, -1, 66, -1, 71, -1],
                        padLevel: 0.1, arpLevel: 0.06, leadLevel: 0.06, bassLevel: 0.3, drumLevel: 0.75)
        // "Afterglow" — results, F major-ish calm.
        s[.results] = Song(bpm: 100,
                           chords: [[53, 57, 60, 64], [50, 53, 57, 60], [46, 50, 53, 57], [48, 52, 55, 58]],
                           bass: [0, -99, -99, 0, -99, -99, 7, -99, 0, -99, -99, 0, -99, 12, -99, -99],
                           arp: [0, 2, 1, 3, 2, 12, 3, 2, 0, 2, 1, 3, 12, 3, 13, 12],
                           kick: [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0],
                           snare: [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0],
                           hat: [0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1],
                           lead: [], padLevel: 0.2, arpLevel: 0.08, leadLevel: 0, bassLevel: 0.22, drumLevel: 0.45)
        return s
    }()

    private var song: Song?
    private var nextSong: Song?
    private var songFade: Float = 1
    private var stepPos: Float = 0
    private var step = 0
    private var bar = 0
    private var musicDuckSmooth: Float = 1

    // voices
    private var padPhase = [Float](repeating: 0, count: 8)
    private var padFreq = [Float](repeating: 0, count: 8)
    private var padEnv: Float = 0
    private var padLP: (Float, Float) = (0, 0)
    private var bassPhase: Float = 0, bassSub: Float = 0, bassFreq: Float = 55, bassEnv: Float = 0, bassLP: Float = 0, bassFilt: Float = 0
    private var arpPhase: Float = 0, arpFreq: Float = 440, arpEnv: Float = 0
    private var leadPhase: Float = 0, leadPhase2: Float = 0, leadFreq: Float = 440, leadTarget: Float = 440, leadEnv: Float = 0, leadGate = false, leadLP: Float = 0
    private var kickT: Float = 10, snareT: Float = 10, hatT: Float = 10
    private var kickPhase: Float = 0, hatHP: Float = 0, hatPrev: Float = 0, snareLP: Float = 0
    private var vibPhase: Float = 0
    private var delayL: [Float], delayR: [Float]
    private var delayPos = 0
    private var sendL: Float = 0, sendR: Float = 0

    private func requestMusic(_ m: MusicTrack) {
        nextSong = Synth.songs[m]
        if m == .none { nextSong = nil }
        if song == nil {
            song = nextSong
            nextSong = nil
            songFade = 0
            resetSeq()
        } else {
            songFade = min(songFade, 1)
            pendingSwitch = true
        }
    }
    private var pendingSwitch = false

    private func resetSeq() {
        stepPos = 0; step = 0; bar = 0
    }

    @inline(__always) private func mtof(_ m: Int) -> Float { 440 * powf(2, Float(m - 69) / 12) }

    private func musicSample() -> (Float, Float) {
        if pendingSwitch {
            songFade -= 1 / (sr * 0.8)
            if songFade <= 0 {
                song = nextSong
                nextSong = nil
                pendingSwitch = false
                resetSeq()
                songFade = 0
            }
        } else if songFade < 1 {
            songFade = min(1, songFade + 1 / (sr * 1.5))
        }
        guard let s = song else { return (0, 0) }
        let samplesPerStep = sr * 60 / s.bpm / 4
        stepPos += 1
        if stepPos >= samplesPerStep {
            stepPos -= samplesPerStep
            step += 1
            if step >= 16 { step = 0; bar = (bar + 1) % 4 }
            onStep(s)
        } else if step == 0 && bar == 0 && stepPos == 1 {
            onStep(s)
        }
        let chord = s.chords[bar % s.chords.count]

        // Pad: detuned saws per chord note through a slow lowpass
        var pad: Float = 0
        let nNotes = min(4, chord.count)
        for k in 0..<nNotes {
            for d in 0..<2 {
                let idx = k * 2 + d
                let f = padFreq[idx]
                padPhase[idx] += f / sr
                if padPhase[idx] >= 1 { padPhase[idx] -= 1 }
                pad += padPhase[idx] * 2 - 1
            }
        }
        pad /= Float(nNotes * 2)
        padEnv += (1 - padEnv) * 0.00005
        let cutoff: Float = 0.06 + 0.03 * sinf(Float(bar) + stepPos / samplesPerStep * 0.2)
        padLP.0 += (pad - padLP.0) * cutoff
        padLP.1 += (padLP.0 - padLP.1) * cutoff
        let padOut = padLP.1 * s.padLevel * padEnv

        // Bass: saw + sub with filter envelope
        bassPhase += bassFreq / sr
        if bassPhase >= 1 { bassPhase -= 1 }
        bassSub += bassFreq * 0.5 / sr
        if bassSub >= 1 { bassSub -= 1 }
        let bsaw = bassPhase * 2 - 1
        let bsub: Float = bassSub < 0.5 ? 1 : -1
        bassEnv *= 0.99985
        bassFilt *= 0.9993
        let bc = 0.02 + bassFilt * 0.25
        bassLP += ((bsaw * 0.7 + bsub * 0.5) - bassLP) * bc
        let bassOut = bassLP * bassEnv * s.bassLevel

        // Arp pluck (square-ish) -> delay
        arpPhase += arpFreq / sr
        if arpPhase >= 1 { arpPhase -= 1 }
        arpEnv *= 0.99965
        let arpWave: Float = (arpPhase < 0.3 ? 1 : -1) * 0.6 + sinf(arpPhase * 2 * .pi) * 0.4
        let arpOut = arpWave * arpEnv * s.arpLevel

        // Lead: two detuned saws with vibrato and portamento
        vibPhase += 5.2 / sr
        if vibPhase >= 1 { vibPhase -= 1 }
        leadFreq += (leadTarget - leadFreq) * 0.0025
        let vib = 1 + sinf(vibPhase * 2 * .pi) * 0.006 * min(1, leadEnv * 2)
        leadPhase += leadFreq * vib / sr
        if leadPhase >= 1 { leadPhase -= 1 }
        leadPhase2 += leadFreq * vib * 1.006 / sr
        if leadPhase2 >= 1 { leadPhase2 -= 1 }
        if leadGate { leadEnv += (1 - leadEnv) * 0.004 } else { leadEnv *= 0.9996 }
        let lw = (leadPhase * 2 - 1) + (leadPhase2 * 2 - 1)
        leadLP += (lw - leadLP) * 0.12
        let leadOut = leadLP * 0.5 * leadEnv * s.leadLevel

        // Drums
        var drums: Float = 0
        kickT += 1 / sr
        if kickT < 0.4 {
            let f = 45 + 110 * expf(-kickT * 38)
            kickPhase += f / sr
            drums += sinf(kickPhase * 2 * .pi) * expf(-kickT * 9) * 0.9
        }
        snareT += 1 / sr
        if snareT < 0.3 {
            let n = noise()
            snareLP += (n - snareLP) * 0.45
            drums += (snareLP * 0.6 * expf(-snareT * 18) + sinf(snareT * 185 * 2 * .pi) * 0.3 * expf(-snareT * 30))
        }
        hatT += 1 / sr
        if hatT < 0.08 {
            let n = noise()
            let hp = n - hatPrev
            hatPrev = n
            drums += hp * 0.18 * expf(-hatT * 55)
        }
        drums *= s.drumLevel

        // Stereo delay on arp + lead
        let wet = arpOut + leadOut * 0.8
        let dlen = Int(samplesPerStep * 3)
        let rp = (delayPos - min(dlen, delayL.count - 1) + delayL.count) % delayL.count
        let dl = delayL[rp], dr = delayR[rp]
        delayL[delayPos] = wet + dr * 0.42
        delayR[delayPos] = dl * 0.42
        delayPos = (delayPos + 1) % delayL.count

        let fade = songFade
        let mono = (padOut + bassOut + drums) * fade
        let l = mono + (arpOut * 0.8 + leadOut) * fade + dl * 0.5 * fade + padOut * 0.15
        let r = mono + (arpOut * 0.6 + leadOut) * fade + dr * 0.5 * fade - padOut * 0.15
        return (l, r)
    }

    private func onStep(_ s: Song) {
        let chord = s.chords[bar % s.chords.count]
        if step == 0 {
            for k in 0..<min(4, chord.count) {
                padFreq[k * 2] = mtof(chord[k]) * 0.998
                padFreq[k * 2 + 1] = mtof(chord[k]) * 1.004
            }
        }
        let b = s.bass[step]
        if b != -99 {
            bassFreq = mtof(chord[0] - 24 + b)
            bassEnv = 1
            bassFilt = 1
        }
        let a = s.arp[step]
        if a >= 0 && s.arpLevel > 0 {
            let octave = a >= 10 ? 12 : 0
            let idx = (a % 10) % chord.count
            arpFreq = mtof(chord[idx] + 12 + octave)
            arpEnv = 1
        }
        if s.kick[step] == 1 { kickT = 0; kickPhase = 0 }
        if s.snare[step] == 1 { snareT = 0 }
        if s.hat[step] == 1 { hatT = 0 }
        if !s.lead.isEmpty {
            let n = s.lead[(bar * 16 + step) % s.lead.count]
            if n > 0 { leadTarget = mtof(n); leadGate = true; if leadEnv < 0.05 { leadFreq = leadTarget } }
            else if n == 0 { leadGate = false }
        }
    }

    // MARK: Engines & trails

    private var engPhase = [Float](repeating: 0, count: 3)
    private var engPhase2 = [Float](repeating: 0, count: 3)
    private var engWhine = [Float](repeating: 0, count: 3)
    private var engLP = [Float](repeating: 0, count: 3)
    private var engSmooth = [EngineParam](repeating: EngineParam(), count: 3)

    @inline(__always) private func engineSample(_ l: inout Float, _ r: inout Float) {
        for i in 0..<3 {
            var e = engSmooth[i]
            let t = engines[i]
            e.speed += (t.speed - e.speed) * 0.0008
            e.boost += (t.boost - e.boost) * 0.0015
            e.vol += (t.vol - e.vol) * 0.001
            e.pan += (t.pan - e.pan) * 0.001
            engSmooth[i] = e
            if e.vol < 0.001 { continue }
            let f = 34 + e.speed * 62 + e.boost * 22
            engPhase[i] += f / sr
            if engPhase[i] >= 1 { engPhase[i] -= 1 }
            engPhase2[i] += f * 1.5 / sr
            if engPhase2[i] >= 1 { engPhase2[i] -= 1 }
            engWhine[i] += f * 7.9 / sr
            if engWhine[i] >= 1 { engWhine[i] -= 1 }
            let saw = engPhase[i] * 2 - 1
            let sq: Float = engPhase2[i] < 0.5 ? 0.6 : -0.6
            var x = saw * 0.6 + sq * 0.4
            x += noise() * 0.15 * e.boost
            engLP[i] += (x - engLP[i]) * (0.03 + e.speed * 0.06 + e.boost * 0.05)
            let whine = sinf(engWhine[i] * 2 * .pi) * (0.05 + e.speed * 0.08)
            let s = (engLP[i] + whine) * e.vol * 0.35
            l += s * (1 - max(0, e.pan) * 0.7)
            r += s * (1 + min(0, e.pan) * 0.7)
        }
    }

    private var humPhase: Float = 0, humTrem: Float = 0, humSmooth: Float = 0, crackSmooth: Float = 0
    private var crackEnv: Float = 0, crackHP: Float = 0, crackPrev: Float = 0

    @inline(__always) private func trailSample(_ l: inout Float, _ r: inout Float) {
        humSmooth += (trailHum - humSmooth) * 0.0008
        crackSmooth += (crackle - crackSmooth) * 0.002
        if humSmooth > 0.001 {
            humPhase += 98 / sr
            if humPhase >= 1 { humPhase -= 1 }
            humTrem += 7.3 / sr
            if humTrem >= 1 { humTrem -= 1 }
            let p = humPhase * 2 * .pi
            let hum = (sinf(p) * 0.6 + sinf(p * 2) * 0.3 + sinf(p * 3.01) * 0.15) * (0.75 + 0.25 * sinf(humTrem * 2 * .pi))
            let s = hum * humSmooth * 0.12
            l += s; r += s
        }
        if crackSmooth > 0.001 {
            if Float(rng & 0xFFFF) / 65535 < crackSmooth * 0.004 { crackEnv = 1 }
            let n = noise()
            let hp = n - crackPrev
            crackPrev = n
            crackEnv *= 0.993
            let s = hp * crackEnv * crackSmooth * 0.25
            l += s * 1.1; r += s * 0.9
        }
    }

    // MARK: One-shot voices

    private struct Voice {
        var type: SFX
        var t: Float = 0
        var dur: Float
        var vol: Float
        var pan: Float
        var pitch: Float
        var phase: Float = 0
        var phase2: Float = 0
        var lp: Float = 0
        var lp2: Float = 0
        var hold: Float = 0
        var holdCount: Int = 0
    }
    private var voices: [Voice] = []

    private func startVoice(_ s: SFX, vol: Float, pan: Float, pitch: Float) {
        let dur: Float
        switch s {
        case .explosion: dur = 2.2
        case .tick: dur = 0.05
        case .boost: dur = 0.7
        case .pickup: dur = 0.5
        case .beep: dur = 0.18
        case .go: dur = 0.7
        case .checkpoint: dur = 0.35
        case .lap: dur = 0.9
        case .scrape: dur = 0.18
        case .jump: dur = 0.4
        case .land: dur = 0.3
        case .uiMove: dur = 0.05
        case .uiSelect: dur = 0.18
        case .uiBack: dur = 0.14
        case .roundWin: dur = 1.6
        case .roundLose: dur = 1.4
        case .newRecord: dur = 1.2
        }
        if voices.count >= 28 { voices.removeFirst() }
        voices.append(Voice(type: s, dur: dur, vol: vol, pan: max(-1, min(1, pan)), pitch: pitch))
    }

    @inline(__always) private func tone(_ v: inout Voice, _ f: Float) -> Float {
        v.phase += f / sr
        if v.phase >= 1 { v.phase -= 1 }
        return sinf(v.phase * 2 * .pi)
    }

    private func voiceSample(_ l: inout Float, _ r: inout Float) {
        var i = 0
        while i < voices.count {
            var v = voices[i]
            let t = v.t
            var s: Float = 0
            switch v.type {
            case .explosion:
                // Low boom + descending filtered noise + bit-crushed digital shatter
                let boom = sinf(v.phase2 * 2 * .pi) * expf(-t * 3.2) * 0.9
                v.phase2 += (30 + 70 * expf(-t * 5)) / sr
                if v.phase2 >= 1 { v.phase2 -= 1 }
                let n = noise()
                let c = 0.02 + 0.5 * expf(-t * 4)
                v.lp += (n - v.lp) * c
                let rumble = v.lp * expf(-t * 1.6) * 0.8
                v.holdCount -= 1
                if v.holdCount <= 0 {
                    v.hold = noise() > 0 ? 1 : -1
                    v.holdCount = Int(20 + t * 160)
                }
                let shatter = v.hold * expf(-t * 6) * 0.25 * (t < 0.6 ? 1 : 0)
                let sparkle = tone(&v, 1800 + 2600 * expf(-t * 3)) * expf(-t * 7) * 0.12 * (noise() > 0.3 ? 1 : 0)
                s = boom + rumble + shatter + sparkle
            case .tick:
                s = (tone(&v, 1500 * v.pitch) > 0 ? 0.3 : -0.3) * expf(-t * 90)
            case .boost:
                let n = noise()
                let c = 0.03 + min(1, t * 2) * 0.3
                v.lp += (n - v.lp) * c
                v.phase2 += (220 + t * 900) / sr
                if v.phase2 >= 1 { v.phase2 -= 1 }
                s = (v.lp * 0.7 + (v.phase2 * 2 - 1) * 0.15) * sinf(min(1, t / v.dur) * .pi)
            case .pickup:
                let notes: [Float] = [1046.5, 1318.5, 1568, 2093]
                let k = min(3, Int(t / 0.08))
                s = tone(&v, notes[k] * v.pitch) * expf(-(t - Float(k) * 0.08) * 12) * 0.5
            case .beep:
                s = tone(&v, 660 * v.pitch) * (t < 0.15 ? 0.45 : 0) * (1 - t / v.dur)
            case .go:
                s = (tone(&v, 990) * 0.35 + sinf(t * 1320 * 2 * .pi) * 0.2) * expf(-t * 3)
            case .checkpoint:
                let f: Float = t < 0.1 ? 1175 : 1760
                s = tone(&v, f * v.pitch) * expf(-t * 8) * 0.4
            case .lap:
                let ch = sinf(t * 523 * 2 * .pi) + sinf(t * 659 * 2 * .pi) + sinf(t * 784 * 2 * .pi) + sinf(t * 1046 * 2 * .pi) * 0.6
                s = ch * 0.14 * expf(-t * 3)
            case .scrape:
                let n = noise()
                let hp = n - v.lp
                v.lp = n
                s = hp * 0.35 * expf(-t * 18)
            case .jump:
                s = tone(&v, 200 + t * 900) * expf(-t * 6) * 0.3
            case .land:
                s = tone(&v, 70 * expf(-t * 4) + 30) * expf(-t * 12) * 0.7
            case .uiMove:
                s = tone(&v, 900) * expf(-t * 70) * 0.25
            case .uiSelect:
                s = tone(&v, t < 0.06 ? 880 : 1320) * expf(-t * 14) * 0.3
            case .uiBack:
                s = tone(&v, t < 0.06 ? 660 : 440) * expf(-t * 16) * 0.3
            case .roundWin:
                let notes: [Float] = [523, 659, 784, 1046]
                let k = min(3, Int(t / 0.12))
                s = (sinf(t * notes[k] * 2 * .pi) + sinf(t * notes[k] * 1.005 * 2 * .pi)) * 0.15 * expf(-(t - Float(k) * 0.12) * 2.5)
            case .roundLose:
                let notes: [Float] = [440, 392, 330, 262]
                let k = min(3, Int(t / 0.16))
                s = sinf(t * notes[k] * 2 * .pi) * 0.25 * expf(-(t - Float(k) * 0.16) * 3)
            case .newRecord:
                let notes: [Float] = [784, 988, 1175, 1568]
                let k = min(3, Int(t / 0.09))
                s = (sinf(t * notes[k] * 2 * .pi) * 0.25 + sinf(t * notes[k] * 2 * 2 * .pi) * 0.08) * expf(-(t - Float(k) * 0.09) * 3)
            }
            s *= v.vol
            l += s * (1 - max(0, v.pan) * 0.8)
            r += s * (1 + min(0, v.pan) * 0.8)
            v.t += 1 / sr
            if v.t >= v.dur {
                voices.remove(at: i)
                continue
            }
            voices[i] = v
            i += 1
        }
    }
}
