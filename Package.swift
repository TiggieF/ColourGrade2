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
    .target(name: "ThemeGradeMasks", dependencies: ["ThemeGradeContracts"], path: "packages/ThemeGradeMasks/Sources"),
    .testTarget(name: "ThemeGradeMasksTests", dependencies: ["ThemeGradeMasks"],
                path: "packages/ThemeGradeMasks/Tests"),
    .target(name: "ThemeGradeFCPXML", dependencies: ["ThemeGradeContracts", "ThemeGradeMedia"],
            path: "packages/ThemeGradeFCPXML/Sources"),
    .testTarget(name: "ThemeGradeFCPXMLTests", dependencies: ["ThemeGradeFCPXML", "ThemeGradeContracts", "ThemeGradeMedia"],
                path: "packages/ThemeGradeFCPXML/Tests"),
    .target(name: "ThemeGradePlanning", dependencies: ["ThemeGradeContracts"], path: "packages/ThemeGradePlanning/Sources"),
    .executableTarget(name: "AnalysisHost", dependencies: ["ThemeGradePlanning", "ThemeGradeContracts"],
                      path: "apps/macos/AnalysisHost/Sources"),
    .testTarget(name: "ThemeGradePlanningTests", dependencies: ["ThemeGradePlanning", "ThemeGradeContracts"],
                path: "packages/ThemeGradePlanning/Tests")
]
if hasSources("native/core/src") {
    targets += [
        .target(name: "TGNativeCore", path: "native/core", sources: ["src"], publicHeadersPath: "include",
                cxxSettings: [.unsafeFlags(["-fobjc-arc", "-ffp-contract=off"])],
                linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("Metal")]),
        .target(name: "ThemeGradeCore", dependencies: ["TGNativeCore", "ThemeGradeContracts"], path: "packages/ThemeGradeCore", exclude: ["Tests"], sources: ["Sources"])
    ]
}
if hasSources("packages/ThemeGradeCore/Tests") {
    targets.append(.testTarget(name: "ThemeGradeCoreTests", dependencies: ["ThemeGradeCore", "ThemeGradeContracts"],
                               path: "packages/ThemeGradeCore/Tests"))
}
if hasSources("packages/ThemeGradeCloud/Sources") {
    targets.append(.target(name: "ThemeGradeCloud", dependencies: ["ThemeGradeContracts"],
                           path: "packages/ThemeGradeCloud/Sources"))
    if hasSources("packages/ThemeGradeCloud/Tests") {
        targets.append(.testTarget(name: "ThemeGradeCloudTests", dependencies: ["ThemeGradeCloud", "ThemeGradeContracts"],
                                   path: "packages/ThemeGradeCloud/Tests"))
    }
}
if hasSources("packages/ThemeGradePersistence/Sources") {
    targets += [
        .target(name: "CSQLite", path: "vendor/CSQLite", publicHeadersPath: "include",
                cSettings: [.define("SQLITE_THREADSAFE", to: "1"), .define("SQLITE_OMIT_LOAD_EXTENSION"),
                            .unsafeFlags(["-Wno-ambiguous-macro"]),
                            .unsafeFlags(["-O1"], .when(configuration: .release))]),
        .target(name: "ThemeGradePersistence", dependencies: ["CSQLite", "ThemeGradeContracts", "ThemeGradeMasks", "ThemeGradePlanning", "ThemeGradeFCPXML", "ThemeGradeMedia"],
                path: "packages/ThemeGradePersistence/Sources"),
        .target(name: "ThemeGradeWorkflows",
                dependencies: ["ThemeGradeContracts", "ThemeGradeMasks", "ThemeGradePersistence", "ThemeGradePlanning"],
                path: "apps/macos/ThemeGrade/Workflows"),
        .testTarget(name: "ThemeGradePersistenceTests", dependencies: ["ThemeGradePersistence", "ThemeGradeWorkflows", "ThemeGradeContracts", "ThemeGradeMasks", "ThemeGradeFCPXML"],
                    path: "packages/ThemeGradePersistence/Tests")
    ]
}
// Development builds keep the exact-package verification launch modes that tools/themegrade runs.
// Public packages set THEMEGRADE_PUBLIC_BUILD=1 and compile them out.
let verificationModes = ProcessInfo.processInfo.environment["THEMEGRADE_PUBLIC_BUILD"] != "1"
if hasSources("apps/macos/ThemeGrade/Sources/ThemeGradeApp.swift")
    && hasSources("native/core/src") && hasSources("packages/ThemeGradePersistence/Sources") {
    targets.append(.executableTarget(name: "ThemeGrade",
        dependencies: ["ThemeGradeContracts", "ThemeGradeCore", "ThemeGradeFCPXML", "ThemeGradeMedia", "ThemeGradeMasks", "ThemeGradePlanning", "ThemeGradePersistence", "ThemeGradeCloud", "ThemeGradeWorkflows"],
        path: "apps/macos/ThemeGrade/Sources",
        swiftSettings: (hasSources("apps/macos/ThemeGrade/Sources/VideoDirectionControls.swift")
            ? [.define("THEMEGRADE_PROVIDER_UI")] : [])
            + (verificationModes ? [.define("THEMEGRADE_VERIFICATION")] : [])))
    targets.append(.testTarget(name: "ThemeGradeTests", dependencies: ["ThemeGrade"],
                               path: "apps/macos/ThemeGrade/Tests", resources: [.copy("Fixtures")]))
}
if hasSources("packages/ThemeGradeMedia/Tests") {
    targets.append(.testTarget(name: "ThemeGradeMediaTests", dependencies: ["ThemeGradeMedia"],
                               path: "packages/ThemeGradeMedia/Tests"))
}
if hasSources("native/core/src") && hasSources("packages/ThemeGradePersistence/Sources") {
    targets.append(.executableTarget(name: "ReferenceFixtureBindings",
        dependencies: ["CSQLite", "TGNativeCore", "ThemeGradeContracts", "ThemeGradeMedia", "ThemeGradePersistence"],
        path: "tools/reference-fixture-bindings"))
}
let package = Package(name: "ThemeGrade", platforms: [.macOS(.v14)], targets: targets, cxxLanguageStandard: .cxx20)
