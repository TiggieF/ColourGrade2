# TG-067 library migration and recovery

The P2 development app at `15d2614` wrote database schema 1 and installed two native video export recovery tables at launch. The P4 development app at `f791516` still wrote schema 1 and also installed its Final Cut return journal at launch. Both builds used the same baseline migration and immutable recipe format.

The current app installs the three export journals in migration 2. It preserves existing journal contents, verifies the expected journal columns and checks SQLite integrity and foreign keys before committing. The baseline script remains available for new libraries. The `Schema.swift` literals have the following SHA-256 digests, computed over the UTF-8 SQL as passed to SQLite.

| Migration | Source → target | Required app | SQL SHA-256 |
|---|---|---|---|
| Baseline | 0 → 1 | Historical schema-1 build or later | `ea492391a4b30e9153de598bbbc6442e9ee67c3f391f654d5f273132ede32c24` |
| Export journals | 1 → 2 | App reporting database schema 2 | `b39737570981e7f29ced43e3f793c7d3c828c490368bd72b1db8ace9f6698a3b` |

The migration holds a SQLite writer reservation while it backs up the committed source through SQLite’s online backup API. It checks disk capacity and writes a standalone database, verified content objects and a SHA-256 manifest under the library’s `.migration-backups` directory. The backup becomes visible through an exclusive rename before the schema transaction commits. An injected error after applying the journal DDL rolled the schema and its version back to 1, kept the prior records available, and left a verified backup that could be reopened. Deleting a referenced object caused the backup to fail before schema changes and left no published snapshot. The library rejected newer schema 99 with the original database bytes intact.

The backup manifest records export attempts from the original library. Opening the snapshot in the current app preserves the original writer’s staging output and leaves those copied attempts interrupted. Later attempts created in the copy can recover normally. A missing frozen export snapshot leaves the existing grade and staging files accessible and is reported when the export input is requested. The interrupted-export tests also cover migrating a populated version-1 video journal, restarting a partial export with its original frozen settings, recognizing an already-published file from its identity and digest, and preserving an unrelated file at the destination.

## Local verification

Two archived arm64 development apps independently generated still libraries on the target Mac. The P2 fixture entered with two recovery tables and the pre-migration P4 fixture entered with three. Each upgraded copy had all three tables and 48 registered objects. SQLite integrity and foreign-key checks passed. An independent check verified both v1 backup database hashes and all 96 backed-up artifact hashes and lengths. The current app reproduced each old recipe digest and the exact render SHA-256 `ddbfced198ca198ea78de4fba59ebeaf465e09e23bd5d516231b5bf8b1414469`. Each archived app reproduced the same recipe and render hashes from its own restored v1 backup, and rejected the corresponding v2 copy.

The targeted Swift suites exercise T-DATA-05/06 and the backup and export-lease portions of T-DATA-07. The coordinator tests cover linked and included-media bundle round trips and rejection of a tampered object before project publication. The development capability probe reported database schema 2, recipe schema `1.0.0` and renderer `tg-color-1`. Package provenance records the database schema alongside the recipe schemas and engine versions. The two package-provenance tests passed using the pinned Python environment.

The evidence is in `.build/evidence/tg067/` in the migration worktree, including `archived-replay.log`, `verified-swift.log` and `native-capabilities.json`. The archived replay commands used disposable copies. Production signing, clean-machine installation and full cache-collection acceptance remain open.
