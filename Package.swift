// swift-tools-version: 6.0
import Foundation
import PackageDescription

// A target becomes buildable when its implementation sources have been checked out.
func hasSources(_ path: String) -> Bool {
    FileManager.default.fileExists(atPath: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent(path).path)
}

var targets: [Target] = [
    .target(name: "ThemeGradeContracts", path: "packages/ThemeGradeContracts/Sources"),
    .testTarget(name: "ThemeGradeContractsTests", dependencies: ["ThemeGradeContracts"],
                path: "packages/ThemeGradeContracts/Tests"),
    .target(name: "ThemeGradeMedia", dependencies: ["ThemeGradeContracts"], path: "packages/ThemeGradeMedia/Sources"),
    .target(name: "ThemeGradePlanning", dependencies: ["ThemeGradeContracts"], path: "packages/ThemeGradePlanning/Sources")
]
if hasSources("native/core/src") {
    targets += [
        .target(name: "TGNativeCore", path: "native/core", sources: ["src"], publicHeadersPath: "include",
                cxxSettings: [.unsafeFlags(["-fobjc-arc", "-ffp-contract=off"])],
                linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("Metal")]),
        .target(name: "ThemeGradeCore", dependencies: ["TGNativeCore", "ThemeGradeContracts"], path: "packages/ThemeGradeCore", sources: ["Sources"])
    ]
}
if hasSources("packages/ThemeGradePersistence/Sources") {
    targets += [
        .target(name: "CSQLite", path: "vendor/CSQLite", publicHeadersPath: "include",
                cSettings: [.define("SQLITE_THREADSAFE", to: "1"), .define("SQLITE_OMIT_LOAD_EXTENSION")]),
        .target(name: "ThemeGradePersistence", dependencies: ["CSQLite", "ThemeGradeContracts"],
                path: "packages/ThemeGradePersistence/Sources"),
        .testTarget(name: "ThemeGradePersistenceTests", dependencies: ["ThemeGradePersistence", "ThemeGradeContracts"],
                    path: "packages/ThemeGradePersistence/Tests")
    ]
}
if hasSources("apps/macos/ThemeGrade/Sources/ThemeGradeApp.swift")
    && hasSources("native/core/src") && hasSources("packages/ThemeGradePersistence/Sources") {
    targets.append(.executableTarget(name: "ThemeGrade",
        dependencies: ["ThemeGradeContracts", "ThemeGradeCore", "ThemeGradeMedia", "ThemeGradePlanning", "ThemeGradePersistence"],
        path: "apps/macos/ThemeGrade/Sources"))
}
if hasSources("packages/ThemeGradeMedia/Tests") {
    targets.append(.testTarget(name: "ThemeGradeMediaTests", dependencies: ["ThemeGradeMedia"],
                               path: "packages/ThemeGradeMedia/Tests"))
}
let package = Package(name: "ThemeGrade", platforms: [.macOS(.v14)], targets: targets, cxxLanguageStandard: .cxx20)
