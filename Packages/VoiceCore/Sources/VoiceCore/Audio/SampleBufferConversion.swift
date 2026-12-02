import AVFoundation
import CoreMedia

public enum SampleBufferConversion {
    /// Copies the PCM audio in a `CMSampleBuffer` into an `AVAudioPCMBuffer` of the same format.
    public static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return nil
        }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            return nil
        }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frames),
            into: buffer.mutableAudioBufferList
        )
        return status == noErr ? buffer : nil
    }

    /// Host-clock presentation time of the buffer's first sample, in nanoseconds.
    public static func hostTimeNanoseconds(of sampleBuffer: CMSampleBuffer) -> UInt64? {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard time.isValid, time.isNumeric else {
            return nil
        }
        return HostTime.nanoseconds(fromSeconds: time.seconds)
    }
}
