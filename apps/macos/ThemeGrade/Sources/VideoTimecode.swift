import ThemeGradeMedia

/// Time from the start of a clip as HH:MM:SS:FF (N13).
///
/// Frames count at the clip's whole-number rate: 24, 25, 30 for 29.97, 60 for 59.94. The label comes from each
/// frame's own presentation time, so a 29.97 clip stays in step with the clock and skips a frame number about
/// every 33 seconds, as drop-frame timecode does, and a variable-rate clip still labels every frame.
enum VideoTimecode {
    /// The frame rate the label counts in: the nearest whole number to the clip's typical frame rate.
    static func nominalRate(_ index: VideoFrameIndex) -> Int {
        let durations = index.samples.compactMap { sample -> Double? in
            let seconds = Double(sample.duration.ticks) / Double(sample.duration.timescale)
            return seconds > 0 ? seconds : nil
        }.sorted()
        guard !durations.isEmpty else { return 30 }
        let typical = durations[durations.count / 2]
        return max(1, Int((1 / typical).rounded()))
    }

    /// The label for one frame, or nil if the index has no such frame.
    static func label(at sample: Int, in index: VideoFrameIndex, rate: Int? = nil) -> String? {
        guard let first = index.samples.first?.pts, index.samples.indices.contains(sample) else { return nil }
        let rate = Int64(rate ?? nominalRate(index))
        let time = index.samples[sample].pts
        // Elapsed time as an exact fraction: (time − first) over a common timescale.
        let scale = Int64(time.timescale) * Int64(first.timescale)
        let elapsed = max(0, time.ticks * Int64(first.timescale) - first.ticks * Int64(time.timescale))
        let seconds = elapsed / scale
        let frame = (elapsed % scale) * rate / scale
        return format(seconds: seconds, frame: Int(frame))
    }

    static func format(seconds: Int64, frame: Int) -> String {
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        return String(format: "%02lld:%02lld:%02lld:%02d", hours, minutes, seconds % 60, frame)
    }
}
