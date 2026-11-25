# TG-048 native tracked-mask publication

The coordinator can execute and publish one Farneback chunk against a natively approved, unfeathered manual anchor in one saved video occurrence and shot. It derives exact frame times and durations from the saved frame index, freezes the occurrence mapping, source, grade, theme, prior mask and proxy hashes, and validates the worker manifest, anchor lineage and each coverage and confidence plane.

The job reaches success in the same SQLite transaction that creates the immutable proposed or needs-review revision. The transaction records the tracker configuration, exact review spans, prior revision and frozen job snapshot. It preserves the project revision and saved grade. Failure before commit leaves the new revision unpublished. The same revision ID and request replay the original publication. A different request with that revision ID, or a second proposal for the same prior and interval, is rejected.

The headless real-worker regression covers a two-frame variable-rate proposal, native reopen, a portable bundle round trip, low-confidence review intervals, reviewed-anchor admission, duplicate requests, changed project context and injected commit failure. A native library validates the retained successful job when present. Portable bundles retain the proposal and immutable job snapshot. Runtime job rows are local to the originating library.

This is a single-chunk persistence slice. The coordinator currently accepts caller-supplied, correctly oriented working-linear proxy bytes. The app still needs to supply those bytes through its trusted video decoder. Multi-chunk assembly, correction and retracking UI, local mask rendering, and final acceptance remain open.
