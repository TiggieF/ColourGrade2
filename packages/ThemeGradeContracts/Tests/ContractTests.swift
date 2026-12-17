import Foundation
import XCTest
@testable import ThemeGradeContracts

final class ContractTests: XCTestCase {
    func testCanonicalJSONRejectsDuplicateKeysAndOrdersUTF16() throws {
        let bad = Data(#"{"a":1,"\u0061":2}"#.utf8)
        XCTAssertThrowsError(try CanonicalJSON.canonicalize(bad))
        let data = Data(#"{"דּ":1,"😀":2,"x":[-0,1.0,0.000001,0.0000001,1e21]}"#.utf8)
        XCTAssertEqual(String(decoding: try CanonicalJSON.canonicalize(data), as: UTF8.self),
            #"{"x":[0,1,0.000001,1e-7,1e+21],"😀":2,"דּ":1}"#)
    }

    func testCanonicalJSONMatchesSharedWorkerBytesAndDigest() throws {
        struct Vector: Decodable {
            let wire: String
            let canonical: String
            let sha256: String
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let bytes = try Data(contentsOf: root.appending(path: "fixtures/canonical-json-vector.json"))
        let vector = try JSONDecoder().decode(Vector.self, from: bytes)
        let actual = try CanonicalJSON.canonicalize(Data(vector.wire.utf8))
        XCTAssertEqual(actual, Data(vector.canonical.utf8))
        XCTAssertEqual(ContentDigest.sha256(actual), vector.sha256)
        XCTAssertThrowsError(try CanonicalJSON.canonicalize(Data(#"{"value":1e400}"#.utf8)))
    }

    func testRecipeStrictWireReplay() throws {
        let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        let encoded = try CanonicalJSON.encode(recipe)
        let value = try CanonicalJSON.decode(JSONValue.self, from: encoded)
        XCTAssertEqual(value["global_lut"], .null)
        XCTAssertEqual(value["global_ops"]?.arrayValue?.count, 6)
        XCTAssertEqual(try CanonicalJSON.decode(RecipeV1.self, from: encoded), recipe)
        var adjusted = recipe
        adjusted.globalOps.exposureEV = 1
        XCTAssertNotEqual(ContentDigest.sha256(try CanonicalJSON.encode(adjusted)), ContentDigest.sha256(encoded))
        var invalid = recipe
        invalid.globalOps.curve = [0, 0.8, 0.5, 0.75, 1]
        XCTAssertThrowsError(try CanonicalJSON.encode(invalid))
    }

    func testClearerPhotoSettingsAreOptionalAndStrict() throws {
        var recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        // A grade without them is the same document as before N21, so its digest stays.
        let plain = try CanonicalJSON.encode(recipe)
        XCTAssertNil(try CanonicalJSON.decode(JSONValue.self, from: plain)["detail"])
        recipe.detail = DetailV1(sharpness: 1, texture: 0.5, blur: 1.25, edge: 4000, grain: 0.004, noise: Array(repeating: 0.004, count: 8))
        let encoded = try CanonicalJSON.encode(recipe)
        XCTAssertEqual(try CanonicalJSON.decode(RecipeV1.self, from: encoded), recipe)
        XCTAssertNotEqual(ContentDigest.sha256(encoded), ContentDigest.sha256(plain))
        for (found, replacement) in [(#""texture":0.5"#, #""texture":1.5"#), (#""blur":1.25"#, #""blur":9"#),
                                     (#""edge":4000"#, #""edge":4000,"extra":1"#), (#""sharpness":1"#, #""sharpness":null"#)] {
            let text = String(decoding: encoded, as: UTF8.self)
            XCTAssertTrue(text.contains(found))
            let changed = try CanonicalJSON.canonicalize(Data(text.replacingOccurrences(of: found, with: replacement).utf8))
            XCTAssertThrowsError(try CanonicalJSON.decode(RecipeV1.self, from: changed), replacement)
        }
        recipe.detail = DetailV1(sharpness: 1, texture: 0.5, blur: 1, edge: 4000, grain: 0.004, noise: [0.004])
        XCTAssertThrowsError(try CanonicalJSON.encode(recipe))
    }

    func testTimeUsesCheckedExactOrdering() throws {
        let time = try RationalTime(ticks: 2002, timescale: 60_000)
        XCTAssertEqual(time.ticks, 1001)
        XCTAssertEqual(time.timescale, 30_000)
        XCTAssertTrue(try RationalTime(ticks: Int64.min, timescale: 2) < RationalTime(ticks: -1, timescale: 1))
        XCTAssertThrowsError(try CanonicalJSON.decode(
            RationalTime.self, from: Data(#"{"ticks":"-0","timescale":1}"#.utf8)
        ))
    }
}
