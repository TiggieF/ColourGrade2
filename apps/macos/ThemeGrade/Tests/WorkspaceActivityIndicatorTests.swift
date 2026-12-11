import Foundation
import SwiftUI
import Testing
import ThemeGradeContracts
@testable import ThemeGrade

@MainActor
struct WorkspaceActivityIndicatorTests {
    @Test func reducedMotionUsesAStaticActivityMarker() throws {
        let indicator = WorkspaceActivityIndicator()
        let standard = try render(indicator, reduceMotion: false)
        let reduced = try render(indicator, reduceMotion: true)
        let clock = try render(Image(systemName: "clock").imageScale(.small), reduceMotion: true)
        #expect(reduced == clock)
        #expect(standard != clock)
    }

    @Test func reducedMotionPreservesVisibleActivityText() throws {
        let indicator = WorkspaceActivityIndicator("Preparing comparison…")
        let standard = try render(indicator, reduceMotion: false)
        let reduced = try render(indicator, reduceMotion: true)
        let labeledClock = try render(Label("Preparing comparison…", systemImage: "clock"), reduceMotion: true)
        #expect(reduced == labeledClock)
        #expect(standard != labeledClock)
    }

    private func render(_ view: some View, reduceMotion: Bool) throws -> String {
        let renderer = ImageRenderer(content: view
            .font(.system(size: 14))
            .foregroundStyle(.white)
            .frame(width: 240, height: 64)
            .background(.black)
            // The writable counterpart to the read-only system environment value is used only in tests.
            .environment(\._accessibilityReduceMotion, reduceMotion))
        let image = try #require(renderer.cgImage)
        let pixels = try #require(image.dataProvider?.data)
        return ContentDigest.sha256(pixels as Data)
    }
}
