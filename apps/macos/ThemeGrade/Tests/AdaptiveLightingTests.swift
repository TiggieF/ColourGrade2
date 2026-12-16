import AVFoundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
@testable import ThemeGrade

struct AdaptiveLightingTests {
    /// A solved curve lands close to a clean reading rather than exactly on it. This is far below a visible step.
    private let near = 0.003

    private func sample(_ index: Int, at tick: Int? = nil, length: Int = 1, ev: Double = 0,
                        shift: Double = 0, cut: Bool = false,
                        skip: LightingMeasurement.Skip? = nil) -> LightingMeasurement {
        LightingMeasurement(index: index, time: CMTime(value: Int64(tick ?? index), timescale: 24),
            duration: CMTime(value: Int64(length), timescale: 24),
            meter: LightingMeter(luminance: 0.18 * exp2(ev), redGreen: shift, blueGreen: -shift),
            cut: cut, skip: skip)
    }

    @Test func flashWarningRespectsRealTimeAndShotBoundaries() throws {
        let settings = LightingSettings(exposure: true, anchors: [0, 2])
        let pulse = [sample(0), sample(1, ev: 0.4), sample(2)]
        let changes = try AdaptiveLighting.solve(pulse, settings: settings)
        #expect(changes[1].possibleFlicker && changes[1].needsReview)
        for alternate in [sample(2, ev: 0.5), sample(2, at: 12), sample(2, cut: true)] {
            let output = try AdaptiveLighting.solve([pulse[0], pulse[1], alternate], settings: settings)
            #expect(!output[1].possibleFlicker)
        }
        let surface = PreviewColour(110, 70, 45)
        #expect(!PreviewColour(220, 140, 90).hasLargeCastShift(from: surface))
        #expect(PreviewColour(95, 70, 90).hasLargeCastShift(from: surface))
    }

    @Test func fixedByDefaultAndIndependentControlsPreserveAnchorCast() throws {
        var config = LightingSettings(anchors: [0])
        let samples = (0...48).map { sample($0, ev: $0 == 0 ? 0 : -1, shift: $0 == 0 ? 0.2 : 0.08) }
        #expect(try AdaptiveLighting.solve(samples, settings: config).allSatisfy { $0.changes == .zero })
        config.exposure = true
        let exposure = try AdaptiveLighting.solve(samples, settings: config)[48]
        #expect(abs(exposure.changes.x - 1) < near && exposure.changes.y == 0 && exposure.changes.z == 0)
        config.exposure = false
        config.balance = true
        let balance = try AdaptiveLighting.solve(samples, settings: config)[48]
        #expect(abs(balance.changes.y - 0.48) < near)
        #expect(balance.changes.x == 0 && balance.changes.z == 0)
        config.strength = 0
        #expect(try AdaptiveLighting.solve(samples, settings: config).allSatisfy { $0.changes == .zero })
    }

    @Test func singleFlashDoesNotPumpTheSurroundingFramesOrOverrideKeep() throws {
        let values = (0...20).map { sample($0, ev: $0 == 10 ? 1.5 : 0, shift: $0 == 10 ? 0.2 : 0) }
        var settings = LightingSettings(exposure: true, balance: true, anchors: [0])
        let corrected = try AdaptiveLighting.solve(values, settings: settings)
        #expect(corrected.indices.filter { corrected[$0].possibleFlicker } == [10])
        #expect(corrected.allSatisfy { $0.changes == .zero })

        settings.keep = [10]
        let kept = try AdaptiveLighting.solve(values, settings: settings)
        #expect(kept[10].skipped == .kept && kept[11].skipped == .missing)
        #expect(kept.allSatisfy { !$0.possibleFlicker && $0.changes == .zero })
    }

    @Test func deliberateWarmFadeKeepsAllSavedFramesUntilTheNextAnchor() throws {
        let samples = (0...96).map { index in
            let fraction = Double(min(72, index)) / 72
            return sample(index, ev: -2 * fraction, shift: 0.15 * fraction)
        }
        let config = LightingSettings(exposure: true, balance: true, anchors: [0, 84], keep: Set(24..<72))
        let changes = try AdaptiveLighting.solve(samples, settings: config)
        #expect(changes[12].changes.x > 0.25)
        #expect(changes[24..<72].allSatisfy { $0.skipped == .kept })
        #expect(changes[72..<84].allSatisfy { $0.skipped == .missing })
        #expect(changes[24...].allSatisfy { $0.changes == .zero })
        #expect(changes.allSatisfy { !$0.possibleFlicker })
    }

    @Test func reviewedSubjectAllowsSmallExposureAndBalanceDriftWithoutMovingTheTarget() throws {
        var config = LightingSettings(exposure: true, balance: true, subjectOnly: true, subjectTolerance: 0.1,
                                      anchors: [0])
        let values = (0...48).map { index in
            let drift = index == 0 ? 0.0 : (index < 24 ? 0.08 : 0.18)
            return sample(index, ev: -drift, shift: drift)
        }
        let subject = try AdaptiveLighting.solve(values, settings: config)
        #expect(abs(subject[12].changes.x) < near && abs(subject[12].changes.y) < near)
        #expect(abs(subject[48].changes.x - 0.08) < near)
        #expect(abs(subject[48].changes.y + 0.32) < near)
        let within = try AdaptiveLighting.solve(Array(values[0..<24]), settings: config)
        #expect(within.allSatisfy { $0.changes == .zero })
        config.subjectOnly = false
        let global = try AdaptiveLighting.solve(values, settings: config)
        #expect(abs(global[48].changes.x - 0.18) < near)
        #expect(abs(global[48].changes.y + 0.72) < near)
        config.subjectTolerance = .nan
        #expect(throws: ContractError.self) { try AdaptiveLighting.solve(values, settings: config) }
    }

    @Test func variableTimingAndNewAnchorsCapTheRateOnBothSides() throws {
        let samples = [sample(0), sample(1, length: 3, ev: -1), sample(2, at: 4, ev: -1),
                       sample(3, at: 5, length: 24, ev: -1), sample(4, at: 29, ev: -1)]
        var config = LightingSettings(exposure: true, maxEV: 0.2, anchors: [0])
        let result = try AdaptiveLighting.solve(samples, settings: config)
        // The curve eases away from the anchor, so it stays just inside the speed limit.
        #expect(result[1].changes.x <= 1 / 24 + 1e-9 && result[1].changes.x > 0.9 / 24)
        #expect(result[2].changes.x <= 4 / 24 + 1e-9 && result[2].changes.x > 0.9 * 4 / 24)
        #expect(result[3].changes.x <= 0.2 && result[3].changes.x > 0.2 - near && result[4].limited)
        config.maxEV = 1.25
        config.anchors = [0, 24]
        let ramp = (0...30).map { sample($0, ev: $0 == 0 ? 0 : -1) }
        let eased = try AdaptiveLighting.solve(ramp, settings: config)
        #expect(eased[12].changes.x > 0.4 && eased[24].changes.x == 0)
        #expect(zip(eased, eased.dropFirst()).allSatisfy { abs($0.changes.x - $1.changes.x) <= 1 / 24 + 1e-9 })
        #expect(throws: ContractError.self) { try AdaptiveLighting.solve([sample(0), sample(1, at: 0)], settings: config) }
    }

    @Test func cutsGapsOcclusionsAnimationAndKeepRangesNeedFreshAnchors() throws {
        let config = LightingSettings(exposure: true, anchors: [0, 3, 5, 8, 11], keep: [6])
        let samples = [sample(0), sample(1, ev: 1), sample(2, cut: true), sample(3), sample(4, skip: .hidden),
                       sample(5), sample(6), sample(7), sample(8), sample(9, at: 12),
                       sample(10, at: 13, skip: .animated), sample(11, at: 14)]
        let result = try AdaptiveLighting.solve(samples, settings: config)
        #expect(result.map(\.skipped) == [nil, nil, .missing, nil, .hidden, nil, .kept, .missing, nil, .missing, .animated, nil])
        // One odd frame before a cut is too short to act on. Five are not, and the cut still ends the correction.
        #expect(result.allSatisfy { $0.changes == .zero })
        let longer = (0..<8).map { sample($0, ev: (1..<6).contains($0) ? 1 : 0, cut: $0 == 6) }
        let cut = try AdaptiveLighting.solve(longer, settings: LightingSettings(exposure: true, anchors: [0]))
        #expect(cut[5].changes.x < -0.1 && cut[5].limited)
        #expect(cut[6...].allSatisfy { $0.skipped == .missing && $0.changes == .zero })
    }

    @Test func meteringFollowsOnlyTheReviewedHighConfidenceSubject() throws {
        let size = try MaskRasterSize(width: 16, height: 8)
        let confident = try MaskPlane(size: size, samples: .init(repeating: UInt16.max, count: 128))
        let weak = try MaskPlane(size: size, samples: .init(repeating: 0, count: 128))
        let sparse = try MaskPlane(size: size, samples: (0..<128).map { $0 < 64 ? UInt16.max : 0 })
        func meter(_ right: Bool, confidence: MaskPlane) throws -> LightingMeter? {
            var pixels = [Float]()
            var mask = [UInt16]()
            for i in 0..<128 {
                let inside = (i % 16 >= 8) == right
                pixels += inside ? [0.4, 0.4, 0.4, 1] : [1, 1, 1, 1]
                mask.append(inside ? UInt16.max : 0)
            }
            let coverage = try MaskPlane(size: size, samples: mask)
            return try LightingMeter.measure(pixels, width: 16, height: 8, patch: nil,
                                             track: (coverage, confidence), balance: true)
        }
        let left = try #require(try meter(false, confidence: confident))
        #expect(try meter(true, confidence: confident)?.luminance == left.luminance)
        #expect(try meter(true, confidence: weak) == nil)
        #expect(try meter(true, confidence: sparse) == nil)
        let all = StillReferenceRectangle(0, 0, 1_000_000, 1_000_000)
        var mixed = (0..<16).flatMap { i -> [Float] in i < 8 ? [0.5, 0.5, 0.5, 1] : [0.2, 0.2, 0.2, 1] }
        #expect(try LightingMeter.measure(mixed, width: 4, height: 4, patch: all, balance: false) == nil)
        mixed[0] = .nan
        #expect(try LightingMeter.measure(mixed, width: 4, height: 4, patch: all, balance: true) == nil)
    }

    @Test func secondaryLightAndWindowOutsideAStablePatchAreDistinguished() throws {
        let full = StillReferenceRectangle(0, 0, 1_000_000, 1_000_000)
        let left = StillReferenceRectangle(0, 0, 750_000, 1_000_000)
        func read(_ edge: [Float], patch: StillReferenceRectangle, balance: Bool) throws -> LightingMeter? {
            let pixels = (0..<128).flatMap { i -> [Float] in i % 16 < 13 ? [0.5, 0.5, 0.5, 1] : edge }
            return try LightingMeter.measure(pixels, width: 16, height: 8, patch: patch, balance: balance)
        }
        // 3/16 of the patch has a strong second cast but a similar luminance.
        let cast: [Float] = [0.62, 0.47, 0.39, 1]
        #expect(try read(cast, patch: full, balance: false) != nil)
        #expect(try read(cast, patch: full, balance: true) == nil)
        #expect(try read([0.8, 0.8, 0.8, 1], patch: full, balance: false) == nil)
        let anchor = try #require(try read(cast, patch: left, balance: true))
        let window = try #require(try read([1, 1, 1, 1], patch: left, balance: true))
        #expect(anchor.luminance == window.luminance)
        #expect(anchor.redGreen == window.redGreen && anchor.blueGreen == window.blueGreen)
    }

    @Test func independentMetersComposeExactlyBeforeTheCreativeGrade() throws {
        let outside = LightingCorrection(changes: SIMD3(-0.38, 0.32, -0.17))
        let subject = LightingCorrection(changes: SIMD3(0.47, -0.21, 0.46))
        let relative = try subject.relative(to: outside)
        let base = OpsV1(exposureEV: 0.13, warmth: 0.09, tint: -0.1, contrast: 1.18, saturation: 1.1)
        let global = try outside.applying(to: base)
        let expected = try subject.applying(to: base)
        let composed = try relative.applying(to: global)
        #expect(abs(composed.exposureEV - expected.exposureEV) < 1e-10)
        #expect(abs(composed.warmth - expected.warmth) < 1e-10)
        #expect(abs(composed.tint - expected.tint) < 1e-10)
        #expect(composed.contrast == base.contrast && composed.saturation == base.saturation)
        #expect(try subject.relative(to: subject).changes == .zero)
        let extreme = LightingCorrection(changes: SIMD3(0, -1, 0))
        #expect(throws: ContractError.self) { try extreme.relative(to: outside) }
    }

    @Test func backgroundPatchRejectsAContinuationUnderTheSubject() throws {
        let size = try MaskRasterSize(width: 16, height: 8)
        let subject = try MaskPlane(size: size, samples: (0..<128).map { $0 % 16 >= 8 ? UInt16.max : 0 })
        let pixels = (0..<128).flatMap { _ -> [Float] in [0.44, 0.44, 0.44, 1] }
        let safe = StillReferenceRectangle(0, 0, 350_000, 1_000_000)
        let crossed = StillReferenceRectangle(0, 0, 750_000, 1_000_000)
        #expect(try LightingMeter.measure(pixels, width: 16, height: 8, patch: safe,
                                          balance: true, excluding: subject) != nil)
        #expect(try LightingMeter.measure(pixels, width: 16, height: 8, patch: crossed,
                                          balance: true, excluding: subject) == nil)
        let steps = [sample(0), sample(1, ev: -0.1), sample(2, skip: .background), sample(3), sample(4)]
        let settings = LightingSettings(exposure: true, anchors: [0, 4])
        let result = try AdaptiveLighting.solve(steps, settings: settings)
        #expect(result.map(\.skipped) == [nil, nil, .background, .missing, nil])
        #expect(result[2...].allSatisfy { $0.changes == .zero })
    }

    @Test func steadinessRejectsColourFlashesAndHonoursCuts() throws {
        var config = LightingSettings(exposure: true, balance: true, anchors: [0, 18])
        let pulse = (0..<32).map { sample($0, shift: $0 == 9 ? 0.2 : 0) }
        let corrected = try AdaptiveLighting.solve(pulse, settings: config)
        #expect(corrected[9].possibleFlicker)
        #expect(corrected.allSatisfy { $0.changes == .zero })
        config.balance = false
        #expect(try !AdaptiveLighting.solve(pulse, settings: config)[9].possibleFlicker)
        // A dip of 0.2 EV that lasts a third of a second, then a cut to a brighter shot.
        let noisy = (0..<48).map { sample($0, ev: (12..<20).contains($0) ? -0.2 : $0 > 34 ? 0.8 : 0, cut: $0 == 34) }
        config.anchors = [0, 34]
        config.steadiness = 0
        let fast = try AdaptiveLighting.solve(noisy, settings: config)
        config.steadiness = 1
        let steady = try AdaptiveLighting.solve(noisy, settings: config)
        #expect(fast[16].changes.x > 0.18)
        #expect(abs(steady[16].changes.x) < 0.02)
        #expect(fast[0..<34].allSatisfy { $0.changes.x > -near })
        #expect(fast[34].changes == .zero && fast[35].changes.x < 0)
        config.steadiness = .nan
        #expect(throws: ContractError.self) { try AdaptiveLighting.solve(noisy, settings: config) }
    }

    @Test func compiledGainsPrecedeANonlinearCreativeLookAndLUT() throws {
        var text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 17\n"
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 { text += "\(Double(r * r) / 256) \(Double(g) / 16) \(Double(b) / 16)\n" }
            }
        }
        let lut = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
        let renderer = try ColorRenderer(backend: .cpu)
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .rec709,
            globalOps: OpsV1(exposureEV: 0.2, warmth: -0.65, tint: 0.15, contrast: 1.17,
                             curve: [0, 0.18, 0.53, 0.85, 1], saturation: 1.2), globalLUT: try lut.reference())
        let source: [Float] = [0.37, 0.42, 0.51, 1]
        let gains = LightingCorrection(changes: SIMD3(0.6, 0.55, 0.48))
        var technical = recipe
        technical.globalLUT = nil
        technical.globalOps = try gains.applying(to: .identity)
        let corrected = try renderer.render(source, width: 1, height: 1, recipe: technical)
        let expected = try renderer.render(corrected.rgba, width: 1, height: 1, recipe: recipe, lut: lut)
        recipe.globalOps = try gains.applying(to: recipe.globalOps)
        let actual = try renderer.render(source, width: 1, height: 1, recipe: recipe, lut: lut)
        #expect(zip(expected.rgba, actual.rgba).allSatisfy { abs($0 - $1) < 0.00001 })
        #expect(throws: ContractError.self) { try gains.applying(to: OpsV1(warmth: 0.7)) }
    }
}
