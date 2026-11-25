import Foundation

enum MaskFeather {
    static func apply(to samples: [UInt16], size: MaskRasterSize, radius: Double) -> [UInt16] {
        guard radius > 0 else { return samples }

        let extent = Int(radius.rounded(.up))
        let sigma = radius / 3
        var kernel: [Double] = []
        for index in -extent...extent {
            if index == 0 {
                // The center is one even when a subnormal radius rounds sigma to zero.
                kernel.append(1)
            } else {
                let z = Double(index) / sigma
                kernel.append(exp(-0.5 * z * z))
            }
        }
        let sum = kernel.reduce(0, +)
        kernel = kernel.map { $0 / sum }

        let maximum = Double(UInt16.max)
        let input = samples.map { Double($0) / maximum }
        let horizontal = convolve(input, size: size, kernel: kernel, alongRows: true)
        let vertical = convolve(horizontal, size: size, kernel: kernel, alongRows: false)
        return vertical.map { sample in
            let coverage = min(max(sample, 0), 1)
            return UInt16((coverage * maximum + 0.5).rounded(.down))
        }
    }

    private static func convolve(_ input: [Double], size: MaskRasterSize, kernel: [Double],
                                 alongRows: Bool) -> [Double] {
        let radius = kernel.count / 2
        let length = alongRows ? size.width : size.height
        let lineCount = alongRows ? size.height : size.width
        let sampleStride = alongRows ? 1 : size.width
        let lineStride = alongRows ? size.width : 1
        var output = Array(repeating: 0.0, count: input.count)

        for line in 0..<lineCount {
            for position in 0..<length {
                let index = line * lineStride + position * sampleStride
                let first = max(-radius, -position)
                let last = min(radius, length - position - 1)
                var sum = 0.0
                // Outside the raster contributes zero, with no edge renormalization.
                for offset in first...last {
                    sum += input[index + offset * sampleStride] * kernel[offset + radius]
                }
                output[index] = sum
            }
        }
        return output
    }
}
