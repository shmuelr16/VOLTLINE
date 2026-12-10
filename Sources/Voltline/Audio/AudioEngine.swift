import AVFoundation

/// Wraps AVAudioEngine with a single source node driven by the code synth.
final class AudioEngine {
    static let shared = AudioEngine()
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private(set) var synth: Synth = Synth(sampleRate: 48000)
    private var started = false
    private var currentMusic: MusicTrack = .none
    private let custom = CustomMusicPlayer()
    private var useCustom = true

    func start() {
        guard !started else { return }
        CustomMusicPlayer.ensureFolder()
        let out = engine.outputNode.inputFormat(forBus: 0)
        let sr = out.sampleRate > 0 ? out.sampleRate : 48000
        synth = Synth(sampleRate: Float(sr))
        let synth = self.synth
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }
        let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, ablPtr -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
            guard abl.count >= 2,
                  let l = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            synth.render(frames: Int(frameCount), left: l, right: r)
            return noErr
        }
        source = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        engine.mainMixerNode.outputVolume = 1
        do {
            try engine.start()
            started = true
        } catch {
            NSLog("VOLTLINE audio failed to start: \(error)")
        }
    }

    func setVolumes(master: Float, music: Float, sfx: Float) {
        synth.master = master
        synth.musicVol = music
        synth.sfxVol = sfx
        custom.volume = master * music
    }

    /// Built-in synth soundtrack or the player's own files from the music folder.
    func setMusicSource(custom on: Bool) {
        useCustom = on
        routeMusic()
    }

    /// True when the player's own files are playing instead of the built-in songs.
    var playingCustomMusic: Bool { useCustom && !CustomMusicPlayer.tracks().isEmpty }

    private func routeMusic() {
        if playingCustomMusic {
            synth.setMusic(.none)
            if currentMusic == .none { custom.stop() } else { custom.playIfIdle() }
        } else {
            custom.stop()
            synth.setMusic(currentMusic)
        }
    }

    func play(_ s: SFX, volume: Float = 1, pan: Float = 0, pitch: Float = 1) {
        guard started else { return }
        synth.trigger(s, volume: volume, pan: pan, pitch: pitch)
    }

    func music(_ m: MusicTrack) {
        guard m != currentMusic else { return }
        currentMusic = m
        routeMusic()
    }

    func setEngine(_ i: Int, speed: Float, boost: Bool, volume: Float, pan: Float) {
        guard i >= 0 && i < synth.engineCount else { return }
        synth.engines[i] = Synth.EngineParam(speed: speed, boost: boost ? 1 : 0, vol: volume, pan: pan)
    }

    func silenceEngines() {
        for i in 0..<synth.engineCount { synth.engines[i].vol = 0 }
        synth.trailHum = 0
        synth.crackle = 0
    }

    func setTrail(hum: Float, crackle: Float) {
        synth.trailHum = hum
        synth.crackle = crackle
    }

    func duckMusic(_ amount: Float) {
        synth.musicDuck = amount
        custom.duck = amount
    }
}
