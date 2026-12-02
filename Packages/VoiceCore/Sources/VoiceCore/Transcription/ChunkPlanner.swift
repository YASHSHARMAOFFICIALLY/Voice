import Foundation

/// Decides where a growing recording is cut into chunks for live transcription.
///
/// Each chunk ends in the quietest 200 ms window found between 25 and 35 s after its start, so a
/// cut rarely lands inside a word. Frames are at 16 kHz.
public enum ChunkPlanner {
    public static let sampleRate = 16000
    /// Frames in one energy window (200 ms).
    public static let windowFrames = sampleRate / 5
    public static let minChunkFrames = 25 * sampleRate
    public static let maxChunkFrames = 35 * sampleRate

    /// Chunks that can be transcribed now, as absolute frame ranges starting at `progressMark`.
    ///
    /// - Parameters:
    ///   - frameCount: frames in the track so far.
    ///   - energy: one value per 200 ms window; `energy[0]` starts at `progressMark`.
    ///   - progressMark: the first frame that has not been transcribed.
    ///   - isFinal: true once recording has stopped. The tail shorter than 35 s then becomes the
    ///     last chunk; while recording it is left for the next call.
    public static func plan(
        frameCount: Int,
        energy: [Float],
        progressMark: Int,
        isFinal: Bool = false
    ) -> [Range<Int>] {
        var chunks: [Range<Int>] = []
        var start = max(0, progressMark)
        while frameCount - start >= maxChunkFrames {
            let cut = cutPoint(chunkStart: start, energy: energy, progressMark: progressMark)
            chunks.append(start..<cut)
            start = cut
        }
        if isFinal, frameCount > start {
            chunks.append(start..<frameCount)
        }
        return chunks
    }

    /// RMS of each full 200 ms window of `samples`.
    public static func energy(of samples: [Float]) -> [Float] {
        let count = samples.count / windowFrames
        return (0..<count).map { index in
            let window = samples[(index * windowFrames)..<((index + 1) * windowFrames)]
            let sum = window.reduce(Float(0)) { $0 + $1 * $1 }
            return (sum / Float(windowFrames)).squareRoot()
        }
    }

    /// The middle of the quietest window that lies wholly inside the 25–35 s span of the chunk.
    private static func cutPoint(chunkStart: Int, energy: [Float], progressMark: Int) -> Int {
        let earliest = chunkStart + minChunkFrames - progressMark
        let latest = chunkStart + maxChunkFrames - progressMark
        let first = (earliest + windowFrames - 1) / windowFrames
        let last = min(latest / windowFrames, energy.count)
        guard first < last, let quietest = (first..<last).min(by: { energy[$0] < energy[$1] }) else {
            return chunkStart + (minChunkFrames + maxChunkFrames) / 2
        }
        return progressMark + quietest * windowFrames + windowFrames / 2
    }
}
