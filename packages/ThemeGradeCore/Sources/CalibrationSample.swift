/// An opaque sRGB colour pair at an integer source coordinate.
public struct CalibrationSample: Sendable {
    public let source: SIMD3<Double>
    public let target: SIMD3<Double>
    public let x: Int
    public let y: Int

    public init(source: SIMD3<Double>, target: SIMD3<Double>, x: Int, y: Int) {
        self.source = source
        self.target = target
        self.x = x
        self.y = y
    }
}
