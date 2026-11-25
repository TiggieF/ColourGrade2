import CoreMedia
import Foundation
import ThemeGradeContracts

/// Resolves a requested handle to the source's whole presentation samples.
/// Source-boundary clipping and frame alignment are recorded separately.
public struct VideoHandlePlan: Codable, Equatable, Sendable {
    public let requested: RationalTime
    public let editedRange: RationalRange
    public let exportRange: RationalRange
    public let suppliedBefore: RationalTime
    public let suppliedAfter: RationalTime
    public let beforeSourceLimited: Bool
    public let afterSourceLimited: Bool
    public let beforeFrameAligned: Bool
    public let afterFrameAligned: Bool

    public var timeRange: CMTimeRange {
        CMTimeRange(start: exportRange.start.mediaTime, end: exportRange.end.mediaTime)
    }

    public init(index: VideoFrameIndex, editedRange: RationalRange, requested: RationalTime) throws {
        guard requested.ticks >= 0, !index.samples.isEmpty else {
            throw VideoMediaError.unsupported("Video handles require a nonnegative time and a source frame index.")
        }
        let coverage = index.coverage
        let start = editedRange.start.mediaTime, end = editedRange.end.mediaTime
        let boundaries = index.samples.map(\.time) + [coverage.end]
        guard start >= coverage.start, end <= coverage.end, boundaries.contains(start), boundaries.contains(end) else {
            throw VideoMediaError.unsupported("The edited range must use exact source frame boundaries.")
        }
        let requestedStart = CMTimeSubtract(start, requested.mediaTime)
        let requestedEnd = CMTimeAdd(end, requested.mediaTime)
        _ = try RationalTime(requestedStart)
        _ = try RationalTime(requestedEnd)
        let boundedStart = max(coverage.start, requestedStart)
        let boundedEnd = min(coverage.end, requestedEnd)
        guard let suppliedStart = boundaries.first(where: { $0 >= boundedStart }),
              let suppliedEnd = boundaries.last(where: { $0 <= boundedEnd }) else {
            throw VideoMediaError.unsupported("The handle could not be aligned to source frame boundaries.")
        }

        self.requested = requested
        self.editedRange = editedRange
        exportRange = try RationalRange(start: RationalTime(suppliedStart), end: RationalTime(suppliedEnd))
        suppliedBefore = try RationalTime(CMTimeSubtract(start, suppliedStart))
        suppliedAfter = try RationalTime(CMTimeSubtract(suppliedEnd, end))
        beforeSourceLimited = requestedStart < coverage.start
        afterSourceLimited = requestedEnd > coverage.end
        beforeFrameAligned = suppliedStart != boundedStart
        afterFrameAligned = suppliedEnd != boundedEnd
    }

    enum CodingKeys: String, CodingKey {
        case requested
        case editedRange = "edited_range"
        case exportRange = "export_range"
        case suppliedBefore = "supplied_before"
        case suppliedAfter = "supplied_after"
        case beforeSourceLimited = "before_source_limited"
        case afterSourceLimited = "after_source_limited"
        case beforeFrameAligned = "before_frame_aligned"
        case afterFrameAligned = "after_frame_aligned"
    }
}

private extension RationalTime {
    var mediaTime: CMTime { CMTime(value: ticks, timescale: timescale) }
}
