import AVFoundation
import Foundation
import VoiceCore

/// Plays a meeting's mic and system tracks together, lined up on the meeting's timeline.
/// Meeting time = track time + that track's offset.
@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var isPlaying = false
    /// Position on the meeting timeline, in milliseconds.
    @Published private(set) var positionMs = 0
    @Published private(set) var hasAudio = false

    private struct Track {
        let player: AVAudioPlayer
        let offsetMs: Int
    }

    private var tracks: [Track] = []
    private var timer: Timer?
    private var startedAt: Date?
    private var startedFromMs = 0

    var durationMs: Int {
        tracks.map { Int($0.player.duration * 1000) + $0.offsetMs }.max() ?? 0
    }

    func load(_ meeting: Meeting, paths: AppPaths = AppServices.shared.paths) {
        stop()
        positionMs = 0
        let sources = [(meeting.micPath, meeting.micOffsetMs), (meeting.systemPath, meeting.systemOffsetMs)]
        tracks = sources.compactMap { path, offset in
            guard let path, let player = try? AVAudioPlayer(contentsOf: paths.absolute(path)) else {
                return nil
            }
            player.prepareToPlay()
            return Track(player: player, offsetMs: offset)
        }
        hasAudio = !tracks.isEmpty
    }

    /// Starts both tracks from `ms` on the meeting timeline.
    func play(fromMs ms: Int) {
        guard hasAudio else {
            return
        }
        pauseTracks()
        let target = min(max(0, ms), durationMs)
        // One shared start time keeps the two players in step.
        let lead = 0.05
        for track in tracks {
            let trackSeconds = Double(target - track.offsetMs) / 1000
            let now = track.player.deviceCurrentTime
            if trackSeconds >= track.player.duration {
                continue
            } else if trackSeconds >= 0 {
                track.player.currentTime = trackSeconds
                track.player.play(atTime: now + lead)
            } else {
                // This track starts later on the timeline.
                track.player.currentTime = 0
                track.player.play(atTime: now + lead - trackSeconds)
            }
        }
        startedAt = Date().addingTimeInterval(lead)
        startedFromMs = target
        positionMs = target
        isPlaying = true
        startTimer()
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play(fromMs: positionMs >= durationMs ? 0 : positionMs)
        }
    }

    func pause() {
        updatePosition()
        pauseTracks()
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    func stop() {
        pause()
        tracks = []
        hasAudio = false
    }

    private func pauseTracks() {
        for track in tracks {
            track.player.stop()
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func tick() {
        updatePosition()
        if positionMs >= durationMs {
            pause()
        }
    }

    private func updatePosition() {
        guard isPlaying, let startedAt else {
            return
        }
        let elapsed = max(0, Date().timeIntervalSince(startedAt))
        positionMs = min(durationMs, startedFromMs + Int(elapsed * 1000))
    }
}
