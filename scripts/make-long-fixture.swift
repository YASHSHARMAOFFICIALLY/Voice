#!/usr/bin/env swift
// Writes a long synthetic meeting for the M9.4 performance test: mic.caf and system.caf, made by
// looping the meeting_a and meeting_b fixtures with silence between them.
//
// usage: swift scripts/make-long-fixture.swift <output-dir> [hours, default 2]
//
// Every 20 s the mic track says meeting_a; the system track says meeting_b 10 s later. The test
// (LongMeetingIntegrationTests) relies on this schedule.
import AVFoundation

let periodSeconds = 20.0
let systemDelaySeconds = 10.0

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: make-long-fixture.swift <output-dir> [hours]\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
let hours = arguments.count > 2 ? Double(arguments[2]) ?? 2 : 2
let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Packages/VoiceCore/Tests/VoiceCoreTests/Fixtures")

func readClip(_ name: String) throws -> AVAudioPCMBuffer {
    let file = try AVAudioFile(forReading: fixtures.appendingPathComponent(name))
    guard let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat,
        frameCapacity: AVAudioFrameCount(file.length)
    ) else {
        throw NSError(domain: "make-long-fixture", code: 1)
    }
    try file.read(into: buffer)
    return buffer
}

func silence(_ seconds: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
    let frames = AVAudioFrameCount(seconds * format.sampleRate)
    guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
        return nil
    }
    buffer.frameLength = frames
    return buffer
}

func writeTrack(_ name: String, clipName: String, leadIn: Double) throws {
    let clip = try readClip(clipName)
    let format = clip.format
    let clipSeconds = Double(clip.frameLength) / format.sampleRate
    precondition(clipSeconds < periodSeconds, "\(clipName) is longer than the loop period")
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: format.sampleRate,
        AVNumberOfChannelsKey: format.channelCount,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false
    ]
    let file = try AVAudioFile(
        forWriting: output.appendingPathComponent(name),
        settings: settings,
        commonFormat: format.commonFormat,
        interleaved: format.isInterleaved
    )
    if let lead = silence(leadIn, format: format) {
        try file.write(from: lead)
    }
    let loops = Int((hours * 3600 - leadIn) / periodSeconds)
    let gap = silence(periodSeconds - clipSeconds, format: format)
    for _ in 0..<loops {
        try file.write(from: clip)
        if let gap {
            try file.write(from: gap)
        }
    }
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
try writeTrack("mic.caf", clipName: "meeting_a.wav", leadIn: 0)
try writeTrack("system.caf", clipName: "meeting_b.wav", leadIn: systemDelaySeconds)
print("Wrote \(hours) h mic.caf and system.caf to \(output.path)")
