import AVFoundation
import VoltlineCore

/// Plays the player's own audio files from the VOLTLINE music folder in place of the built-in
/// soundtrack: shuffled, looping through the whole folder. Nothing is bundled or downloaded.
final class CustomMusicPlayer: NSObject, AVAudioPlayerDelegate {
    static let extensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac"]
    static var folder: URL { SaveStore.directory.appendingPathComponent("Music", isDirectory: true) }

    static func ensureFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Playable files in the music folder (rescanned on every call, so new files are picked up).
    static func tracks() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        return items.filter { extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private var player: AVAudioPlayer?
    private var queue: [URL] = []
    private var failures = 0

    /// Master x music volume.
    var volume: Float = 0.56 { didSet { applyVolume(fade: 0.05) } }
    /// Ducking from the game (pause, replays), 0...1.
    var duck: Float = 1 { didSet { if abs(duck - oldValue) > 0.001 { applyVolume(fade: 0.4) } } }

    func playIfIdle() {
        if let p = player {
            if !p.isPlaying { p.play() }
            return
        }
        next()
    }

    func stop() {
        player?.stop()
        player = nil
    }

    private func next() {
        if queue.isEmpty { queue = Self.tracks().shuffled() }
        guard !queue.isEmpty else { stop(); return }
        let url = queue.removeFirst()
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.volume = volume * duck
            p.prepareToPlay()
            p.play()
            player = p
            failures = 0
        } catch {
            NSLog("VOLTLINE: cannot play %@: %@", url.lastPathComponent, error.localizedDescription)
            player = nil
            failures += 1
            if failures < 8 { next() }
        }
    }

    private func advance(from p: AVAudioPlayer) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.player === p else { return }
            self.player = nil
            self.next()
        }
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) { advance(from: p) }
    func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) { advance(from: p) }

    private func applyVolume(fade: TimeInterval) {
        player?.setVolume(volume * duck, fadeDuration: fade)
    }
}
