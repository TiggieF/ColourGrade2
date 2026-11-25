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

    func testRecipeStrictWireReplay() throws {
        let recipe = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        let encoded = try CanonicalJSON.encode(recipe)
        let value = try CanonicalJSON.decode(JSONValue.self, from: encoded)
        XCTAssertEqual(value["global_lut"], .null)
        XCTAssertEqual(value["global_ops"]?.arrayValue?.count, 6)
        XCTAssertEqual(try CanonicalJSON.decode(RecipeV1.self, from: encoded), recipe)
        var invalid = recipe
        invalid.globalOps.curve = [0, 0.8, 0.5, 0.75, 1]
        XCTAssertThrowsError(try CanonicalJSON.encode(invalid))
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
