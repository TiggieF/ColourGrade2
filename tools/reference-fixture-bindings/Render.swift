import Foundation
import TGNativeCore
import ThemeGradeContracts

private let srgb = ColorProfile.sRGB.rawValue
private let rec709 = ColorProfile.rec709.rawValue

private func nativeProfile(_ profile: String) throws -> TGProfile {
    switch profile {
    case srgb: return TGProfile(TG_PROFILE_SRGB)
    case rec709: return TGProfile(TG_PROFILE_REC709)
    case "linear": return TGProfile(TG_PROFILE_LINEAR)
    default: throw FixtureError("Unknown fixture profile: \(profile)")
    }
}

private func statusName(_ status: Int32) -> String {
    if status == TG_OK { return "ok" }
    if status == TG_E_SCHEMA { return "E_SCHEMA" }
    return "native_status_\(status)"
}

func render(_ input: JSONValue) throws -> [String: Any] {
    let recipe = try CanonicalJSON.encode(field(input, "recipe"))
    var error = TGError()
    error.struct_size = UInt32(MemoryLayout<TGError>.size)
    guard let engine = tg_engine_create("cpu", &error) else { throw FixtureError("CPU engine unavailable") }
    defer { tg_engine_destroy(engine) }
    var compiled: OpaquePointer?
    let status = recipe.withUnsafeBytes { bytes in
        tg_recipe_compile(engine, bytes.bindMemory(to: UInt8.self).baseAddress, recipe.count, &compiled, &error)
    }
    defer { if let compiled { tg_recipe_destroy(compiled) } }
    guard status == TG_OK, let compiled else {
        return ["status": statusName(status), "compiled_recipe": compiled != nil, "published": false]
    }

    let path = try string(input, "rgb_path")
    let sourceDigest = try string(input, "source_digest")
    let provenanceDigest = try string(input, "provenance_digest")
    let provenanceProfile = try nativeProfile(string(input, "provenance_profile"))
    let outputProfile = try nativeProfile(string(input, "output_profile"))
    let rgb = try Data(contentsOf: URL(fileURLWithPath: path))
    guard rgb.count == 48, ContentDigest.sha256(rgb) == sourceDigest else {
        throw FixtureError("Working-linear fixture bytes differ from the verified manifest")
    }
    let channels = rgb.withUnsafeBytes { bytes in
        stride(from: 0, to: bytes.count, by: 4).map {
            Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: UInt32.self)))
        }
    }
    var pixels: [Float] = []
    for index in stride(from: 0, to: channels.count, by: 3) {
        pixels.append(contentsOf: channels[index..<(index + 3)])
        pixels.append(1)
    }
    var output = [Float](repeating: -1, count: pixels.count)
    let statusRender = sourceDigest.withCString { sourceHash in
        provenanceDigest.withCString { provenanceHash in
            "tg-color-1".withCString { conversion in
                var provenance = TGDecodeProvenance(
                    struct_size: UInt32(MemoryLayout<TGDecodeProvenance>.size),
                    source_profile: provenanceProfile, source_sha256: provenanceHash,
                    conversion_id: conversion, source_ticks: 0, source_timescale: 1
                )
                var request = TGRenderRequest()
                request.struct_size = UInt32(MemoryLayout<TGRenderRequest>.size)
                request.purpose = TGPurpose(TG_EXPORT)
                request.input_stage = TGStage(TG_WORKING_LINEAR)
                request.output_stage = TGStage(outputProfile == TG_PROFILE_LINEAR ? TG_WORKING_LINEAR : TG_PROFILE_ENCODED)
                request.source_timescale = 1
                request.source_sha256 = sourceHash
                return withUnsafePointer(to: &provenance) { provenancePointer in
                    request.decode_provenance = provenancePointer
                    return pixels.withUnsafeMutableBufferPointer { source in
                        output.withUnsafeMutableBufferPointer { destination in
                            var sourceFrame = frame(source, profile: TGProfile(TG_PROFILE_LINEAR))
                            var outputFrame = frame(destination, profile: outputProfile)
                            return tg_render(engine, compiled, &sourceFrame, &outputFrame, &request, &error)
                        }
                    }
                }
            }
        }
    }
    return ["status": statusName(statusRender), "rgba": output,
            "published": statusRender == TG_OK, "output_untouched": output.allSatisfy { $0 == -1 }]
}

private func frame(_ values: UnsafeMutableBufferPointer<Float>, profile: TGProfile) -> TGFrameView {
    TGFrameView(struct_size: UInt32(MemoryLayout<TGFrameView>.size), rgba: values.baseAddress, width: 2, height: 2,
                stride_bytes: 8 * MemoryLayout<Float>.size, capacity_bytes: values.count * MemoryLayout<Float>.size,
                profile: profile, top_left_normalized: 1, straight_alpha: 1)
}
