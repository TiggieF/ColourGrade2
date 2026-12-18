import CoreVideo
import Dispatch
import Foundation

func forEachVideoRowBatch(height: Int, _ work: @Sendable (Range<Int>) -> Void) throws {
    let rowsPerWorker = 32
    let workers = min(8, ProcessInfo.processInfo.activeProcessorCount, (height + rowsPerWorker - 1) / rowsPerWorker)
    let rowsPerBatch = rowsPerWorker * workers
    for first in stride(from: 0, to: height, by: rowsPerBatch) {
        try Task.checkCancellation()
        let remaining = min(rowsPerBatch, height - first)
        let chunks = (remaining + rowsPerWorker - 1) / rowsPerWorker
        if chunks == 1 {
            work(first..<first + remaining)
        } else {
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let start = first + chunk * rowsPerWorker
                work(start..<min(start + rowsPerWorker, first + remaining))
            }
        }
    }
    try Task.checkCancellation()
}

public struct VideoOutputGeometry: Sendable {
    public let width: Int
    public let height: Int
    public let contentWidth: Int
    public let contentHeight: Int

    public init(sourceWidth: Int, sourceHeight: Int, review: Bool) throws {
        guard sourceWidth > 0, sourceHeight > 0 else {
            throw VideoMediaError.unsupported("Video export dimensions are invalid.")
        }
        if review {
            let portrait = sourceHeight > sourceWidth
            let maxWidth = portrait ? 1080 : 1920, maxHeight = portrait ? 1920 : 1080
            let scale = min(1, Double(maxWidth) / Double(sourceWidth), Double(maxHeight) / Double(sourceHeight))
            contentWidth = max(1, Int((Double(sourceWidth) * scale).rounded(.toNearestOrAwayFromZero)))
            contentHeight = max(1, Int((Double(sourceHeight) * scale).rounded(.toNearestOrAwayFromZero)))
            width = contentWidth + contentWidth % 2
            height = contentHeight + contentHeight % 2
        } else {
            guard sourceWidth.isMultiple(of: 2) else {
                throw VideoMediaError.unsupported("The 4:2:2 master requires an even source width.")
            }
            width = sourceWidth
            height = sourceHeight
            contentWidth = sourceWidth
            contentHeight = sourceHeight
        }
    }
}

public enum VideoOutputPixels {
    public static func pack(
        _ linear: [Float], sourceWidth: Int, sourceHeight: Int, geometry: VideoOutputGeometry, format: OSType
    ) throws -> CVPixelBuffer {
        guard linear.count == sourceWidth * sourceHeight * 4,
              [kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
               kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange].contains(format) else {
            throw VideoMediaError.unsupported("Invalid packed video output format.")
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, geometry.width, geometry.height, format,
                                         [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw VideoMediaError.read("Could not allocate a video output buffer.")
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0), let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else {
            throw VideoMediaError.read("Video output planes are unavailable.")
        }
        let w = geometry.width, h = geometry.height
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        // 10-bit codes for ProRes and HEVC; chroma on every row for 4:2:2, every other row for 4:2:0.
        let high = format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let vertical = format == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange ? 1 : 2
        let factor = high ? 4.0 : 1.0
        let xScale = Double(sourceWidth) / Double(geometry.contentWidth)
        let yScale = Double(sourceHeight) / Double(geometry.contentHeight)

        func channels(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let x = min(x, geometry.contentWidth - 1)
            let y = min(y, geometry.contentHeight - 1)
            var r = 0.0, g = 0.0, b = 0.0
            if xScale == 1 && yScale == 1 {
                let index = (y * sourceWidth + x) * 4
                (r, g, b) = (Double(linear[index]), Double(linear[index + 1]), Double(linear[index + 2]))
            } else {
                let left = Double(x) * xScale, right = Double(x + 1) * xScale
                let top = Double(y) * yScale, bottom = Double(y + 1) * yScale
                for sy in Int(top)..<min(sourceHeight, Int(ceil(bottom))) {
                    for sx in Int(left)..<min(sourceWidth, Int(ceil(right))) {
                        let coverage = (min(right, Double(sx + 1)) - max(left, Double(sx)))
                            * (min(bottom, Double(sy + 1)) - max(top, Double(sy))) / (xScale * yScale)
                        let index = (sy * sourceWidth + sx) * 4
                        r += coverage * Double(linear[index])
                        g += coverage * Double(linear[index + 1])
                        b += coverage * Double(linear[index + 2])
                    }
                }
            }
            return encodedChannels(r, g, b)
        }

        func write(_ plane: UnsafeMutableRawPointer, _ stride: Int, _ x: Int, _ y: Int, _ code: Double) {
            if high {
                plane.storeBytes(of: UInt16(clamping: Int(code.rounded())) << 6,
                                 toByteOffset: y * stride + x * 2, as: UInt16.self)
            } else {
                plane.storeBytes(of: UInt8(clamping: Int(code.rounded())), toByteOffset: y * stride + x, as: UInt8.self)
            }
        }
        if vertical == 1, w == sourceWidth, h == sourceHeight, xScale == 1, yScale == 1, w.isMultiple(of: 2) {
            try linear.withUnsafeBufferPointer { pixels in
                guard let source = pixels.baseAddress else { throw VideoMediaError.read("The rendered video frame is empty.") }
                let output = ProResRows(source: source, luma: luma, chroma: chroma, width: w,
                                        lumaStride: lumaStride, chromaStride: chromaStride)
                try forEachVideoRowBatch(height: h) { output.pack($0) }
            }
        } else {
            for row in stride(from: 0, to: h, by: vertical) {
                try Task.checkCancellation()
                for col in stride(from: 0, to: w, by: 2) {
                    var cb = 0.0, cr = 0.0
                    for yy in row..<min(row + vertical, h) {
                        for xx in col..<min(col + 2, w) {
                            let encoded = channels(xx, yy)
                            write(luma, lumaStride, xx, yy, (16 + 219 * encoded.0) * factor)
                            cb += encoded.1
                            cr += encoded.2
                        }
                    }
                    let samples = Double(min(h - row, vertical) * min(w - col, 2))
                    write(chroma, chromaStride, col, row / vertical, (128 + 224 * cb / samples) * factor)
                    write(chroma, chromaStride, col + 1, row / vertical, (128 + 224 * cr / samples) * factor)
                }
            }
        }
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        return buffer
    }

    @inline(__always)
    private static func encodedChannels(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        yCbCr(red: transfer(r), green: transfer(g), blue: transfer(b))
    }

    @inline(__always)
    private static func transfer(_ linear: Double) -> Double {
        pow(max(0, min(1, linear)), 1 / 2.4)
    }

    @inline(__always)
    private static func yCbCr(red: Double, green: Double, blue: Double) -> (Double, Double, Double) {
        let luma = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return (luma, (blue - luma) / 1.8556, (red - luma) / 1.5748)
    }

    // Repeated rendered channel values share the exact scalar transfer. The
    // full Float bit pattern is checked on every hit, so collisions only cost a miss.
    private struct TransferEntry {
        let key: UInt64
        let value: Double
        static let bucketBits = 8
        static let count = 1 << bucketBits
        static let empty = TransferEntry(key: .max, value: 0)

        @inline(__always)
        static func encode(_ channel: Float, in cache: UnsafeMutablePointer<Self>) -> Double {
            let bits = channel.bitPattern
            let index = Int((bits &* 0x9e3779b9) >> (UInt32.bitWidth - bucketBits))
            let key = UInt64(bits)
            let entry = cache[index]
            if entry.key == key { return entry.value }
            let value = transfer(Double(channel))
            cache[index] = Self(key: key, value: value)
            return value
        }
    }

    // The source is read-only. Each worker writes disjoint complete rows into
    // the two locked planes. Synchronous dispatch joins before either pointer expires.
    private struct ProResRows: @unchecked Sendable {
        let source: UnsafePointer<Float>
        let luma: UnsafeMutableRawPointer
        let chroma: UnsafeMutableRawPointer
        let width: Int
        let lumaStride: Int
        let chromaStride: Int

        func pack(_ rows: Range<Int>) {
            withUnsafeTemporaryAllocation(of: TransferEntry.self, capacity: TransferEntry.count) { storage in
                guard let cache = storage.baseAddress else { return }
                cache.initialize(repeating: .empty, count: storage.count)
                defer { cache.deinitialize(count: storage.count) }
                for row in rows {
                    let input = source.advanced(by: row * width * 4)
                    let yPlane = luma.advanced(by: row * lumaStride).assumingMemoryBound(to: UInt16.self)
                    let uvPlane = chroma.advanced(by: row * chromaStride).assumingMemoryBound(to: UInt16.self)
                    for column in stride(from: 0, to: width, by: 2) {
                        let i = column * 4
                        let left = Self.channels(input + i, cache: cache)
                        let right = Self.channels(input + i + 4, cache: cache)
                        yPlane[column] = Self.code((16 + 219 * left.0) * 4)
                        yPlane[column + 1] = Self.code((16 + 219 * right.0) * 4)
                        uvPlane[column] = Self.code((128 + 224 * (left.1 + right.1) / 2) * 4)
                        uvPlane[column + 1] = Self.code((128 + 224 * (left.2 + right.2) / 2) * 4)
                    }
                }
            }
        }

        @inline(__always)
        private static func channels(_ pixel: UnsafePointer<Float>, cache: UnsafeMutablePointer<TransferEntry>)
            -> (Double, Double, Double) {
            yCbCr(red: TransferEntry.encode(pixel[0], in: cache), green: TransferEntry.encode(pixel[1], in: cache),
                  blue: TransferEntry.encode(pixel[2], in: cache))
        }

        @inline(__always)
        private static func code(_ value: Double) -> UInt16 {
            UInt16(clamping: Int(value.rounded())) << 6
        }
    }
}
