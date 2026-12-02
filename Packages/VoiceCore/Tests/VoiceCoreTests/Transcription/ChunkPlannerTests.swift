import XCTest
@testable import VoiceCore

final class ChunkPlannerTests: XCTestCase {
    private let rate = ChunkPlanner.sampleRate
    private let window = ChunkPlanner.windowFrames

    /// Loud everywhere except the windows starting at the given seconds.
    private func energy(seconds: Int, quietAt: [Double], from mark: Int = 0) -> [Float] {
        var values = [Float](repeating: 0.5, count: (seconds * rate - mark) / window)
        for second in quietAt {
            values[(Int(second * Double(rate)) - mark) / window] = 0.001
        }
        return values
    }

    func testCutsAtTheSilenceMinimum() {
        let chunks = ChunkPlanner.plan(
            frameCount: 40 * rate,
            energy: energy(seconds: 40, quietAt: [10, 31, 37]),
            progressMark: 0
        )
        // Silence at 10 s and 37 s is outside the 25–35 s span and is ignored.
        XCTAssertEqual(chunks, [0..<(31 * rate + window / 2)])
    }

    func testConsecutiveChunksHaveNoGapsOrOverlaps() {
        let frames = 200 * rate
        let quiet: [Double] = [27.4, 55, 90.2, 118, 150, 181.6]
        let chunks = ChunkPlanner.plan(
            frameCount: frames,
            energy: energy(seconds: 200, quietAt: quiet),
            progressMark: 0,
            isFinal: true
        )
        XCTAssertEqual(chunks.first?.lowerBound, 0)
        XCTAssertEqual(chunks.last?.upperBound, frames)
        for (previous, next) in zip(chunks, chunks.dropFirst()) {
            XCTAssertEqual(previous.upperBound, next.lowerBound)
        }
        for chunk in chunks.dropLast() {
            XCTAssertGreaterThanOrEqual(chunk.count, ChunkPlanner.minChunkFrames)
            XCTAssertLessThanOrEqual(chunk.count, ChunkPlanner.maxChunkFrames)
        }
        XCTAssertEqual(chunks.first?.upperBound, Int(27.4 * Double(rate)) + window / 2)
    }

    func testCallsFromSuccessiveProgressMarksJoinUp() {
        let quiet: [Double] = [30, 62, 95]
        let first = ChunkPlanner.plan(
            frameCount: 50 * rate,
            energy: energy(seconds: 50, quietAt: [30]),
            progressMark: 0
        )
        XCTAssertEqual(first.count, 1)
        let mark = first[0].upperBound
        let second = ChunkPlanner.plan(
            frameCount: 110 * rate,
            energy: energy(seconds: 110, quietAt: Array(quiet.dropFirst()), from: mark),
            progressMark: mark
        )
        XCTAssertEqual(second.first?.lowerBound, mark)
        // The mark sits half a window off the 200 ms grid, so the quiet windows are centred on
        // the whole second.
        XCTAssertEqual(second.map(\.upperBound), [62 * rate, 95 * rate])
    }

    func testShortTailWaitsWhileRecordingAndIsTakenOnStop() {
        let flat = [Float](repeating: 0.5, count: 12 * 5)
        XCTAssertEqual(ChunkPlanner.plan(frameCount: 12 * rate, energy: flat, progressMark: 0), [])
        XCTAssertEqual(
            ChunkPlanner.plan(frameCount: 12 * rate, energy: flat, progressMark: 0, isFinal: true),
            [0..<(12 * rate)]
        )
        XCTAssertEqual(
            ChunkPlanner.plan(frameCount: 12 * rate, energy: [], progressMark: 12 * rate, isFinal: true),
            []
        )
    }

    func testMissingEnergyFallsBackToThirtySeconds() {
        XCTAssertEqual(
            ChunkPlanner.plan(frameCount: 36 * rate, energy: [], progressMark: 0),
            [0..<(30 * rate)]
        )
    }

    func testEnergyIsRmsPerWindow() {
        let samples = [Float](repeating: 0.5, count: window) + [Float](repeating: 0, count: window + 10)
        let energy = ChunkPlanner.energy(of: samples)
        XCTAssertEqual(energy.count, 2)
        XCTAssertEqual(energy[0], 0.5, accuracy: 0.0001)
        XCTAssertEqual(energy[1], 0)
    }
}
