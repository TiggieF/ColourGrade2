import Testing
@testable import ThemeGrade

/// Settings → Storage explains why a library copy stays, in words that don't name database records.
struct ManagedCopyWordingTests {
    @Test func everyCommonReasonHasItsOwnExplanation() {
        let cases = [
            ("Relink the source to a verified, byte-identical external file first", "wasn’t linked"),
            ("Approved or shared historical grade evidence uses this source", "approved grade"),
            ("Another project, source asset, or reference uses the same original", "Another project"),
            ("Retained reference membership uses this source", "reference"),
            ("This source predates managed-copy ownership tracking and must stay in the library", "older version"),
            ("Physical retirement is unavailable in a migrated library because older clients may still access managed copies", "older version"),
            ("An interrupted job may still hold the managed source", "Try again later"),
            ("An active, retryable, or opaque workflow may still use the managed copy", "Try again later"),
            ("This version can review still originals for managed-copy retirement", "Only photo copies"),
            ("The library contains an opaque artifact whose source dependencies cannot be proven", "to be safe"),
        ]
        for (reason, expected) in cases {
            let shown = ManagedCopySettings.plainReason(reason)
            #expect(shown.contains(expected), Comment(rawValue: "\(reason) → \(shown)"))
            #expect(!shown.lowercased().contains("managed") && !shown.lowercased().contains("retire"))
        }
    }

    @Test func anUnknownReasonStillReadsPlainly() {
        #expect(ManagedCopySettings.plainReason("The object is registered for a purpose beyond the managed source")
                == "Something else in the library still uses it.")
    }
}
