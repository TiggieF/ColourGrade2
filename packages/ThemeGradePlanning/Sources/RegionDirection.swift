public enum RegionDirection {
    /// An explicit spatial phrase triggers native target selection. Named subjects are never resolved from prose.
    public static func requiresTarget(_ instruction: String) -> Bool {
        let words = instruction.lowercased().split(whereSeparator: { !$0.isLetter })
        let markers: Set<Substring> = ["the", "this", "that", "only"]
        let regions: Set<Substring> = ["background", "face", "foreground", "jacket", "mask", "person",
                                       "region", "shirt", "sky", "subject"]
        return zip(words, words.dropFirst()).contains { markers.contains($0.0) && regions.contains($0.1) }
    }
}
