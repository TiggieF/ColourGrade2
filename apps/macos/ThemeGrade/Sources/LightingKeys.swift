import simd
import ThemeGradeContracts

/// Saves a light correction as a few keys: one where the slope changes, with a ramp or a hold up to the next.
enum LightingKeys {
    struct Frame {
        let time: RationalTime
        let saved: OpsV1
        let wanted: OpsV1
        /// The light runs on from the frame before, with no cut, gap or skipped frame between.
        var joins = false
        /// An anchor, or a frame beside a key the grade already has. It gets an exact key when the light changes there.
        var exact = false
    }

    /// Playback stays this close to the correction, in stops for exposure. A subject layer over a background
    /// correction can be off by both at once. A ramp shallower than `level` is saved as a hold.
    private static let tolerance = 0.001, level = 0.0001

    static func write(_ frames: [Frame], over existing: [GradeKeyframe]) throws -> [GradeKeyframe] {
        var keys = Dictionary(uniqueKeysWithValues: existing.map { ($0.sourceTime, $0) })
        var written = Set<RationalTime>()
        var playing: OpsV1? // nil while the saved grade plays
        var ramping = false
        func put(_ frame: Frame, _ interpolation: GradeKeyframe.Interpolation) {
            let restores = interpolation == .hold && frame.wanted == frame.saved
            let plays = interpolation == .hold && !ramping && frame.wanted == playing ?? frame.saved
            if keys[frame.time] == nil ? !plays : !restores {
                keys[frame.time] = GradeKeyframe(sourceTime: frame.time, ops: frame.wanted, interpolation: interpolation)
                written.insert(frame.time)
            }
            playing = frame.wanted == frame.saved ? nil : frame.wanted
            ramping = interpolation == .linear
        }
        var start = 0
        while start < frames.count {
            try Task.checkCancellation()
            var stop = start + 1
            while stop < frames.count, frames[stop].joins { stop += 1 }
            let values = frames[start..<stop].map { SIMD3($0.wanted.exposureEV, $0.wanted.warmth, $0.wanted.tint) }
            let seconds = frames[start..<stop].map { Double($0.time.ticks) / Double($0.time.timescale) }
            let corners = corners(seconds: seconds, values: values, exact: frames[start..<stop].map(\.exact))
            for (corner, next) in zip(corners, corners.dropFirst()) {
                let flat = simd_reduce_max(simd_abs(values[next] - values[corner])) < level
                put(frames[start + corner], flat ? .hold : .linear)
            }
            put(frames[stop - 1], .hold)
            start = stop
        }
        // A trailing linear key holds until a later key exists. Adding one would
        // otherwise create a ramp through the anchor and even before the selection.
        if let tail = existing.last, tail.interpolation == .linear, !written.contains(tail.sourceTime),
           keys.keys.contains(where: { $0 > tail.sourceTime }) {
            keys[tail.sourceTime] = GradeKeyframe(sourceTime: tail.sourceTime, ops: tail.ops, interpolation: .hold)
        }
        return keys.values.sorted { $0.sourceTime < $1.sourceTime }
    }

    /// The longest straight pieces, from the start on, that pass every frame within tolerance.
    private static func corners(seconds: [Double], values: [SIMD3<Double>], exact: [Bool]) -> [Int] {
        var corners = [0]
        while let from = corners.last, from < values.count - 1 {
            var low = SIMD3(repeating: -Double.infinity), high = SIMD3(repeating: Double.infinity)
            var best = from + 1
            for i in (from + 1)..<values.count {
                let gap = seconds[i] - seconds[from], rise = values[i] - values[from], slope = rise / gap
                if all(slope .>= low), all(slope .<= high) { best = i }
                low = simd_max(low, (rise - tolerance) / gap)
                high = simd_min(high, (rise + tolerance) / gap)
                if exact[i] || any(low .> high) { break }
            }
            corners.append(best)
        }
        return corners
    }
}
