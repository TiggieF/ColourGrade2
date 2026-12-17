import Foundation
import simd

/// How a video stores its colours: which curve, and which range of colours (N28).
///
/// This describes the file, not the look. It belongs to the clip, so it is never part of a grade, a style or a theme.
/// The raw values are saved in libraries. Don't change them.
public enum VideoColorFormat: String, CaseIterable, Codable, Sendable {
    case rec709
    case sRGB = "srgb"
    case displayP3 = "display-p3"
    case videoP3 = "p3-video"
    case rec2020
    case ntsc = "rec601-525"
    case pal = "rec601-625"

    case hlg
    case pq
    case pqP3 = "pq-p3"

    case appleLog = "apple-log"
    case appleLog2 = "apple-log-2"
    case sLog3Cine = "s-log3-s-gamut3-cine"
    case sLog3 = "s-log3-s-gamut3"
    case sLog2 = "s-log2-s-gamut"
    case canonLog3 = "c-log3-cinema-gamut"
    case canonLog2 = "c-log2-cinema-gamut"
    case canonLog = "c-log-cinema-gamut"
    case vLog = "v-log-v-gamut"
    case fLog = "f-log-rec2020"
    case fLog2 = "f-log2-rec2020"
    case nLog = "n-log-rec2020"
    case dLog = "d-log-d-gamut"
    case logC3 = "logc3-ei800-awg3"
    case logC4 = "logc4-awg4"
    case blackmagicFilm = "bmd-film-gen5"
    case log3G10 = "log3g10-redwidegamut"
    case davinciIntermediate = "davinci-intermediate"
    case lLog = "l-log-rec2020"
    case protune = "gopro-protune"

    public enum Kind: Sendable { case standard, hdr, log }

    /// Where a format comes from, as the menu groups it.
    public enum Maker: String, CaseIterable, Sendable {
        case standard = "Normal video", hdr = "HDR video", apple = "Apple", sony = "Sony", canon = "Canon"
        case panasonic = "Panasonic", fujifilm = "Fujifilm", nikon = "Nikon", dji = "DJI", arri = "ARRI"
        case blackmagic = "Blackmagic", red = "RED", leica = "Leica", goPro = "GoPro"
    }

    public var maker: Maker {
        switch self {
        case .rec709, .sRGB, .displayP3, .videoP3, .rec2020, .ntsc, .pal: .standard
        case .hlg, .pq, .pqP3: .hdr
        case .appleLog, .appleLog2: .apple
        case .sLog3Cine, .sLog3, .sLog2: .sony
        case .canonLog3, .canonLog2, .canonLog: .canon
        case .vLog: .panasonic
        case .fLog, .fLog2: .fujifilm
        case .nLog: .nikon
        case .dLog: .dji
        case .logC3, .logC4: .arri
        case .blackmagicFilm, .davinciIntermediate: .blackmagic
        case .log3G10: .red
        case .lLog: .leica
        case .protune: .goPro
        }
    }

    public var kind: Kind {
        switch maker {
        case .standard: .standard
        case .hdr: .hdr
        default: .log
        }
    }

    public var name: String {
        switch self {
        case .rec709: "Rec.709"
        case .sRGB: "Computer screen (sRGB)"
        case .displayP3: "Computer screen (Display P3)"
        case .videoP3: "Wide colour (P3)"
        case .rec2020: "Wide colour (BT.2020)"
        case .ntsc: "Older TV (NTSC)"
        case .pal: "Older TV (PAL)"
        case .hlg: "HLG"
        case .pq: "HDR10 (PQ)"
        case .pqP3: "PQ with P3"
        case .appleLog: "Apple Log"
        case .appleLog2: "Apple Log 2"
        case .sLog3Cine: "S-Log3 · S-Gamut3.Cine"
        case .sLog3: "S-Log3 · S-Gamut3"
        case .sLog2: "S-Log2 · S-Gamut"
        case .canonLog3: "Canon Log 3"
        case .canonLog2: "Canon Log 2"
        case .canonLog: "Canon Log"
        case .vLog: "V-Log"
        case .fLog: "F-Log"
        case .fLog2: "F-Log2"
        case .nLog: "N-Log"
        case .dLog: "D-Log"
        case .logC3: "LogC3"
        case .logC4: "LogC4"
        case .blackmagicFilm: "Blackmagic Film Gen 5"
        case .log3G10: "Log3G10"
        case .davinciIntermediate: "DaVinci Intermediate"
        case .lLog: "L-Log"
        case .protune: "Protune Flat"
        }
    }

    /// The name with its maker, for a place where the maker isn't already shown.
    public var fullName: String {
        switch maker {
        case .standard, .hdr, .apple, .canon, .blackmagic: name
        default: "\(maker.rawValue) \(name)"
        }
    }

    // MARK: The camera's curve

    /// Whether the formula takes the 10-bit number in the file divided by 1023, as most camera makers define it.
    /// The others take the signal after its video range has been removed, which is how ProRes recorders store it.
    var usesFileCodes: Bool {
        switch self {
        case .sLog3Cine, .sLog3, .sLog2, .canonLog3, .canonLog2, .canonLog, .vLog, .fLog, .fLog2, .nLog, .dLog, .lLog: true
        default: false
        }
    }

    /// Turns a stored value into linear light. For camera formats 0.18 is a grey card.
    /// For HDR 1.0 is the white of normal video, and for normal video 1.0 is white on screen.
    func linear(_ t: Double) -> Double {
        switch self {
        case .rec709, .videoP3, .rec2020, .ntsc, .pal:
            return pow(max(0, t), 2.4)
        case .sRGB, .displayP3:
            return t <= 0.04045 ? t / 12.92 : pow((t + 0.055) / 1.055, 2.4)
        case .hlg:
            // BT.2100 scene light, scaled so that 75% signal, which is HLG's reference white, becomes 1.
            let e = t <= 0.5 ? max(0, t) * max(0, t) / 3 : (exp((t - 0.55991073) / 0.17883277) + 0.28466892) / 12
            return e / 0.26496256
        case .pq, .pqP3:
            // SMPTE ST 2084, scaled so that 203 nits, which is HDR's reference white, becomes 1.
            let n = pow(max(0, t), 1 / 78.84375)
            return 10_000 / 203 * pow(max(n - 0.8359375, 0) / (18.8515625 - 18.6875 * n), 1 / 0.1593017578125)
        case .appleLog, .appleLog2:
            let low = 47.28711236 * pow(0.01 + 0.05641088, 2)
            if t >= low { return pow(2, (t - 0.69336945) / 0.08550479) - 0.00964052 }
            return t < 0 ? -0.05641088 : (t / 47.28711236).squareRoot() - 0.05641088
        case .sLog3Cine, .sLog3:
            return t >= 171.2102946929 / 1023 ? pow(10, (t * 1023 - 420) / 261.5) * 0.19 - 0.01
                : (t * 1023 - 95) * 0.01125 / (171.2102946929 - 95)
        case .sLog2:
            let y = (t * 1023 - 64) / 876
            let x = y >= 0.030001222851889303 ? pow(10, (y - 0.616596 - 0.03) / 0.432699) - 0.037584
                : (y - 0.030001222851889303) / 5
            return x * 219 / 155 * 0.9
        case .canonLog3:
            let x = t < 0.097465473 ? -(pow(10, (0.12783901 - t) / 0.36726845) - 1) / 14.98325
                : t <= 0.15277891 ? (t - 0.12512219) / 1.9754798
                : (pow(10, (t - 0.12240537) / 0.36726845) - 1) / 14.98325
            return x * 0.9
        case .canonLog2: return Self.canon(t, slope: 0.24136077, offset: 0.092864125, gain: 87.09937546)
        case .canonLog: return Self.canon(t, slope: 0.45310179, offset: 0.12512248, gain: 10.1596)
        case .vLog: return t < 0.181 ? (t - 0.125) / 5.6 : pow(10, (t - 0.598206) / 0.241514) - 0.00873
        case .fLog:
            return t < 0.100537775223865 ? (t - 0.092864) / 8.735631
                : (pow(10, (t - 0.790453) / 0.344676) - 0.009468) / 0.555556
        case .fLog2:
            return t < 0.100686685370811 ? (t - 0.092864) / 8.799461
                : (pow(10, (t - 0.384316) / 0.245281) - 0.064829) / 5.555556
        case .nLog: return t < 452.0 / 1023 ? pow(t * 1023 / 650, 3) - 0.0075 : exp((t * 1023 - 619) / 150)
        case .dLog: return t <= 0.14 ? (t - 0.0929) / 6.025 : (pow(10, 3.89616 * t - 2.27752) - 0.0108) / 0.9892
        case .logC3:
            return t > 0.149658 ? (pow(10, (t - 0.385537) / 0.247190) - 0.052272) / 5.555556 : (t - 0.092809) / 5.367655
        case .logC4:
            let a = (262_144.0 - 16) / 117.45, b = (1023.0 - 95) / 1023, c = 95.0 / 1023
            let slope = 7 * log(2.0) * pow(2, 7 - 14 * c / b) / (a * b)
            return t >= 0 ? (pow(2, 14 * (t - c) / b + 6) - 64) / a
                : t * slope + (pow(2, 14 * (-c / b) + 6) - 64) / a
        case .blackmagicFilm:
            let low = 8.283605932402494 * 0.005 + 0.09246575342465753
            return t < low ? (t - 0.09246575342465753) / 8.283605932402494
                : exp((t - 0.5300133392291939) / 0.08692876065491224) - 0.005494072432257808
        case .log3G10:
            return t < 0 ? t / 15.1927 - 0.01 : (pow(10, t / 0.224282) - 1) / 155.975327 - 0.01
        case .davinciIntermediate: return t <= 0.02740668 ? t / 10.44426855 : pow(2, t / 0.07329248 - 7) - 0.0075
        case .lLog: return t <= 0.1380 ? (t - 0.09) / 8 : (pow(10, (t - 0.6) / 0.27) - 0.0115) / 1.3
        case .protune: return (pow(113, t) - 1) / 112
        }
    }

    private static func canon(_ t: Double, slope: Double, offset: Double, gain: Double) -> Double {
        let distance = (pow(10, abs(t - offset) / slope) - 1) / gain * 0.9
        return t < offset ? -distance : distance
    }

    // MARK: The camera's colour range

    struct Primaries: Sendable {
        let red: (Double, Double)
        let green: (Double, Double)
        let blue: (Double, Double)

        static let rec709 = Self(red: (0.64, 0.33), green: (0.30, 0.60), blue: (0.15, 0.06))
        static let p3 = Self(red: (0.680, 0.320), green: (0.265, 0.690), blue: (0.150, 0.060))
        static let rec2020 = Self(red: (0.708, 0.292), green: (0.170, 0.797), blue: (0.131, 0.046))
        static let sGamut3 = Self(red: (0.7300, 0.2800), green: (0.1400, 0.8550), blue: (0.1000, -0.0500))

        /// Columns of linear RGB to XYZ, with a D65 white.
        func toXYZ() -> [[Double]] {
            let columns = [red, green, blue].map { [$0.0 / $0.1, 1, (1 - $0.0 - $0.1) / $0.1] }
            let base = (0..<3).map { row in columns.map { $0[row] } }
            let white = [0.3127 / 0.3290, 1, (1 - 0.3127 - 0.3290) / 0.3290]
            let scale = VideoColorFormat.multiply(VideoColorFormat.inverse(base), white)
            return base.map { row in zip(row, scale).map(*) }
        }
    }

    var primaries: Primaries {
        switch self {
        case .rec709, .sRGB: .rec709
        case .displayP3, .videoP3, .pqP3: .p3
        case .rec2020, .hlg, .pq, .appleLog, .fLog, .fLog2, .nLog, .lLog: .rec2020
        case .ntsc: Primaries(red: (0.630, 0.340), green: (0.310, 0.595), blue: (0.155, 0.070))
        case .pal: Primaries(red: (0.64, 0.33), green: (0.29, 0.60), blue: (0.15, 0.06))
        case .appleLog2: Primaries(red: (0.725, 0.301), green: (0.221, 0.814), blue: (0.068, -0.076))
        case .sLog3, .sLog2: .sGamut3
        case .sLog3Cine: Primaries(red: (0.76600, 0.27500), green: (0.22500, 0.80000), blue: (0.08900, -0.08700))
        case .canonLog, .canonLog2, .canonLog3:
            Primaries(red: (0.7400, 0.2700), green: (0.1700, 1.1400), blue: (0.0800, -0.1000))
        case .vLog: Primaries(red: (0.7300, 0.2800), green: (0.1650, 0.8400), blue: (0.1000, -0.0300))
        case .dLog: Primaries(red: (0.71, 0.31), green: (0.21, 0.88), blue: (0.09, -0.08))
        case .logC3: Primaries(red: (0.6840, 0.3130), green: (0.2210, 0.8480), blue: (0.0861, -0.1020))
        case .logC4: Primaries(red: (0.7347, 0.2653), green: (0.1424, 0.8576), blue: (0.0991, -0.0308))
        case .blackmagicFilm:
            Primaries(red: (0.7177215, 0.3171181), green: (0.2280410, 0.8615690), blue: (0.1005841, -0.0820452))
        case .log3G10: Primaries(red: (0.780308, 0.304253), green: (0.121595, 1.493994), blue: (0.095612, -0.084589))
        case .davinciIntermediate: Primaries(red: (0.8000, 0.3130), green: (0.1682, 0.9877), blue: (0.0790, -0.1155))
        case .protune:
            Primaries(red: (0.698480461, 0.193026445), green: (0.329555378, 1.024596625), blue: (0.108442631, -0.034678570))
        }
    }

    /// Linear light in this format's colours to linear light in Rec.709.
    var toRec709: [[Double]] {
        if primaries.red == Primaries.rec709.red, primaries.green == Primaries.rec709.green, primaries.blue == Primaries.rec709.blue {
            return [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        }
        let out = Self.inverse(Primaries.rec709.toXYZ())
        let source = primaries.toXYZ()
        return out.map { row in (0..<3).map { c in (0..<3).reduce(0) { $0 + row[$1] * source[$1][c] } } }
    }

    static func multiply(_ m: [[Double]], _ v: [Double]) -> [Double] {
        m.map { row in zip(row, v).reduce(0) { $0 + $1.0 * $1.1 } }
    }

    static func inverse(_ m: [[Double]]) -> [[Double]] {
        func minor(_ r: Int, _ c: Int) -> Double {
            let rows = (0..<3).filter { $0 != r }, columns = (0..<3).filter { $0 != c }
            let value = m[rows[0]][columns[0]] * m[rows[1]][columns[1]] - m[rows[0]][columns[1]] * m[rows[1]][columns[0]]
            return (r + c).isMultiple(of: 2) ? value : -value
        }
        let determinant = (0..<3).reduce(0) { $0 + m[0][$1] * minor(0, $1) }
        return (0..<3).map { r in (0..<3).map { c in minor(c, r) / determinant } }
    }
}

/// How brightness and colour are split in the file. It comes from the file and is not a choice.
public enum VideoMatrix: String, Codable, Sendable {
    case rec709, rec601, rec2020, smpte240

    /// Red and blue weights.
    var weights: (red: Double, blue: Double) {
        switch self {
        case .rec709: (0.2126, 0.0722)
        case .rec601: (0.299, 0.114)
        case .rec2020: (0.2627, 0.0593)
        case .smpte240: (0.212, 0.087)
        }
    }
}

/// Restores a clip's colours to normal Rec.709 video, one pixel at a time.
///
/// Camera curve → linear light → Rec.709 colours, with a soft edge → normal video contrast, with a soft shoulder.
/// The first and last steps are lookup tables; their error is far below one step of a 10-bit file.
public struct VideoColorConversion: Sendable {
    public let format: VideoColorFormat
    /// Puts back the video range for formulas that take the number in the file.
    private let codeScale: Float
    private let codeOffset: Float
    /// Each entry holds a value and the step to the next one.
    private let curve: [SIMD2<Float>]
    private let tone: [SIMD2<Float>]
    /// What one unit of red, green and blue each add.
    private let matrix: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
    private let convertsColours: Bool
    private let edge: Float
    private let edgeScale: Float

    private static let curveLow = -0.25, curveHigh = 1.25, curveSteps = 6144
    private static let octaves = 36, perOctave = 64, lowExponent = -30
    private static let toneBase = Int32(bitPattern: Float(sign: .plus, exponent: lowExponent, significand: 1).bitPattern)
    private static let toneShift = Int32(23 - 6)
    private static let toneLast = Int32(octaves * perOctave) << toneShift - 1

    /// Where colours start to be eased into Rec.709, as a share of the distance from grey to the edge.
    static let softEdge = 0.9

    public init(_ format: VideoColorFormat, fullRange: Bool) {
        self.format = format
        // A formula that takes file codes needs the number in the file, whichever range the file declares.
        let scaled = format.usesFileCodes && !fullRange
        codeScale = scaled ? 876 / 1023 : 1
        codeOffset = scaled ? 64 / 1023 : 0
        curve = Self.steps((0...Self.curveSteps).map { step in
            let t = Self.curveLow + (Self.curveHigh - Self.curveLow) * Double(step) / Double(Self.curveSteps)
            return Float(min(max(format.linear(t), -1e6), 1e6))
        })
        tone = Self.steps((0...(Self.octaves * Self.perOctave)).map { step in
            if step == 0 { return 0 }
            let x = Double(sign: .plus, exponent: Self.lowExponent + step / Self.perOctave,
                           significand: 1 + Double(step % Self.perOctave) / Double(Self.perOctave))
            return Float(Self.display(x, format: format))
        })
        let m = format.toRec709
        let identity = m == [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        func adds(_ channel: Int) -> SIMD3<Float> { SIMD3(Float(m[0][channel]), Float(m[1][channel]), Float(m[2][channel])) }
        matrix = (adds(0), adds(1), adds(2))
        convertsColours = !identity
        // The furthest any colour of this format lands from grey, measured on its six strongest colours.
        var furthest = 1.0
        for corner in 1..<7 where !identity {
            let rgb = VideoColorFormat.multiply(m, [0, 1, 2].map { corner >> $0 & 1 == 1 ? 1 : 0 })
            if let top = rgb.max(), let low = rgb.min(), top > 0 { furthest = max(furthest, (top - low) / top) }
        }
        let limit = min(furthest, 1.6)
        edge = limit > 1 ? Float(Self.softEdge) : .infinity
        edgeScale = limit > 1 ? Float((limit - Self.softEdge) * (1 - Self.softEdge) / (limit - 1)) : 1
    }

    private static func steps(_ values: [Float]) -> [SIMD2<Float>] {
        values.indices.map { SIMD2(values[$0], $0 + 1 < values.count ? values[$0 + 1] - values[$0] : 0) }
    }

    /// Linear light to the normal video signal.
    static func display(_ x: Double, format: VideoColorFormat) -> Double {
        switch format.kind {
        case .standard:
            return pow(min(max(x, 0), 1), 1 / 2.4)
        case .log, .hdr:
            // HDR10 is already a finished picture on screen. HLG and camera formats describe the scene.
            let onScreen = format == .pq || format == .pqP3
            func signal(_ x: Double) -> Double {
                if onScreen { return pow(max(0, x), 1 / 2.4) }
                return x < 0.018 ? 4.5 * max(0, x) : 1.099 * pow(x, 0.45) - 0.099
            }
            let white = onScreen ? 4000.0 / 203 : min(max(format.linear(1), 1), 32)
            return shoulder(signal(x), knee: format.kind == .log ? 0.55 : 0.75, white: signal(white))
        }
    }

    /// Leaves values below the knee alone and bends the rest so that `white` lands on 1, without a visible join.
    static func shoulder(_ u: Double, knee: Double, white: Double) -> Double {
        guard u > knee else { return u }
        guard white > 1 else { return min(u, 1) }
        let t = min((u - knee) / (white - knee), 1)
        let k = (white - knee) / (1 - knee)
        return knee + (1 - knee) * k * t / (1 + (k - 1) * t)
    }

    /// Converts RGBA values in place. Alpha is left alone.
    ///
    /// A 4K frame has 8 million pixels, so four go through together, without a branch.
    public func apply(_ pixels: UnsafeMutablePointer<Float>, count: Int) {
        curve.withUnsafeBufferPointer { curve in
            tone.withUnsafeBufferPointer { tone in
                guard let curve = curve.baseAddress, let tone = tone.baseAddress else { return }
                let bytes = UnsafeMutableRawPointer(pixels)
                let whole = count / 4
                for block in 0..<whole { convert(bytes + block * 64, curve, tone) }
                let left = count - whole * 4
                guard left > 0 else { return }
                withUnsafeTemporaryAllocation(byteCount: 64, alignment: 16) { spare in
                    guard let spare = spare.baseAddress else { return }
                    memset(spare, 0, 64)
                    memcpy(spare, bytes + whole * 64, left * 16)
                    convert(spare, curve, tone)
                    memcpy(bytes + whole * 64, spare, left * 16)
                }
            }
        }
    }

    @inline(__always)
    private func convert(_ bytes: UnsafeMutableRawPointer, _ curve: UnsafePointer<SIMD2<Float>>, _ tone: UnsafePointer<SIMD2<Float>>) {
        typealias Four = simd_float4
        func pixel(_ index: Int) -> Four { bytes.loadUnaligned(fromByteOffset: index * 16, as: Four.self) }
        let planes = simd_transpose(simd_float4x4(pixel(0), pixel(1), pixel(2), pixel(3))).columns

        func linear(_ signal: Four) -> Four {
            let place = simd_muladd(signal, Four(repeating: codeScale * 4096), Four(repeating: (codeOffset + 0.25) * 4096))
            let held = simd_clamp(place, Four(repeating: 0), Four(repeating: Float(Self.curveSteps) - 0.001))
            let step = simd_int(held)
            return Self.look(curve, step, held - simd_float(step))
        }
        var r = linear(planes.0), g = linear(planes.1), b = linear(planes.2)
        if convertsColours {
            func mixed(_ row: Int) -> Four {
                simd_muladd(r, Four(repeating: matrix.0[row]),
                            simd_muladd(g, Four(repeating: matrix.1[row]), b * Four(repeating: matrix.2[row])))
            }
            (r, g, b) = (mixed(0), mixed(1), mixed(2))
            // Brings a colour that Rec.709 can't hold back to its edge, easing the ones near it so that no detail is cut off.
            let top = simd_max(simd_max(simd_max(r, g), b), Four(repeating: 1e-9))
            let share = 1 / top
            func eased(_ light: Four) -> Four {
                let over = simd_max((top - light) * share - edge, Four(repeating: 0))
                let held = top * (1 - edge - edgeScale * over / (edgeScale + over))
                return light.replacing(with: held, where: over .> 0)
            }
            (r, g, b) = (eased(r), eased(g), eased(b))
        }

        func shown(_ light: Four) -> Four {
            // A number's own exponent and first digits are its place in the table, so it must not be below zero.
            let bits = unsafeBitCast(simd_max(light, Four(repeating: 0)), to: simd_int4.self)
            let place = simd_clamp(bits &- Self.toneBase, simd_int4(repeating: 0), simd_int4(repeating: Self.toneLast))
            let part = simd_float(place & simd_int4(repeating: Int32(1) << Self.toneShift - 1))
            return Self.look(tone, place &>> simd_int4(repeating: Self.toneShift), part * (1 / Float(1 << Self.toneShift)))
        }
        let result = simd_transpose(simd_float4x4(shown(r), shown(g), shown(b), planes.3)).columns
        bytes.storeBytes(of: result.0, as: Four.self)
        bytes.storeBytes(of: result.1, toByteOffset: 16, as: Four.self)
        bytes.storeBytes(of: result.2, toByteOffset: 32, as: Four.self)
        bytes.storeBytes(of: result.3, toByteOffset: 48, as: Four.self)
    }

    /// Reads four places in a table and the way on to the next entry of each.
    @inline(__always)
    private static func look(_ table: UnsafePointer<SIMD2<Float>>, _ index: simd_int4, _ part: simd_float4) -> simd_float4 {
        let pairs = unsafeBitCast(index, to: SIMD2<UInt64>.self)
        let first = pairs[0], second = pairs[1]
        let a = simd_float4(lowHalf: table[Int(truncatingIfNeeded: first & 0xffff_ffff)], highHalf: table[Int(truncatingIfNeeded: first >> 32)])
        let b = simd_float4(lowHalf: table[Int(truncatingIfNeeded: second & 0xffff_ffff)], highHalf: table[Int(truncatingIfNeeded: second >> 32)])
        return simd_muladd(simd_float4(lowHalf: a.oddHalf, highHalf: b.oddHalf), part, simd_float4(lowHalf: a.evenHalf, highHalf: b.evenHalf))
    }

    /// The same conversion for an image that already is an array.
    public func callAsFunction(_ rgba: [Float]) -> [Float] {
        var result = rgba
        result.withUnsafeMutableBufferPointer { if let base = $0.baseAddress { apply(base, count: $0.count / 4) } }
        return result
    }
}
