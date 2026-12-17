# TG-067 library migration and recovery

The P2 development app at `15d2614` wrote database schema 1 and installed two native video export recovery tables at launch. The P4 development app at `f791516` still wrote schema 1 and also installed its Final Cut return journal at launch. Both builds used the same baseline migration and immutable recipe format.

The schema-2 checkpoint introduced the three export journals. It preserves existing journal contents, verifies the expected journal columns and checks SQLite integrity and foreign keys before committing. The baseline script remains available for new libraries. The `Schema.swift` literals have the following SHA-256 digests, computed over the UTF-8 SQL as passed to SQLite.

| Migration | Source → target | Required app | SQL SHA-256 |
|---|---|---|---|
| Baseline | 0 → 1 | Historical schema-1 build or later | `ea492391a4b30e9153de598bbbc6442e9ee67c3f391f654d5f273132ede32c24` |
| Export journals | 1 → 2 | App reporting database schema 2 | `b39737570981e7f29ced43e3f793c7d3c828c490368bd72b1db8ace9f6698a3b` |
| Managed source copies | 2 → 3, or 1 → 3 through both DDL steps | App reporting database schema 3 | `a90ebe986552ab0b9a9958a35c8a1ab3b48a051f2eb1849c5ec90e69db9758fc` |
| Styles ([N17](../next-stage-plans.md#n17--styles-from-a-before-and-after)) | 3 → 4, or 1 or 2 → 4 through every step | App reporting database schema 4 | `d7993a95b832e786338b1279aeeddf35b5ee59fd03725d4cf93a6690cd91820b` |

The migration holds a SQLite writer reservation while it backs up the committed source through SQLite’s online backup API. It checks disk capacity and writes a standalone database, verified content objects and a SHA-256 manifest under the library’s `.migration-backups` directory. The backup becomes visible through an exclusive rename before the schema transaction commits. An injected error after applying the journal DDL rolled the schema and its version back to 1, kept the prior records available, and left a verified backup that could be reopened. Deleting a referenced object caused the backup to fail before schema changes and left no published snapshot. The library rejected newer schema 99 with the original database bytes intact.

The backup manifest records export attempts from the original library. Opening the snapshot in the current app preserves the original writer’s staging output and leaves those copied attempts interrupted. Later attempts created in the copy can recover normally. A missing frozen export snapshot leaves the existing grade and staging files accessible and is reported when the export input is requested. The interrupted-export tests also cover migrating a populated version-1 video journal, restarting a partial export with its original frozen settings, recognizing an already-published file from its identity and digest, and preserving an unrelated file at the destination.

## Local verification

Two archived arm64 development apps independently generated still libraries on the target Mac. The P2 fixture entered with two recovery tables and the pre-migration P4 fixture entered with three. Each upgraded copy had all three tables and 48 registered objects. SQLite integrity and foreign-key checks passed. An independent check verified both v1 backup database hashes and all 96 backed-up artifact hashes and lengths. The current app reproduced each old recipe digest and the exact render SHA-256 `ddbfced198ca198ea78de4fba59ebeaf465e09e23bd5d516231b5bf8b1414469`. Each archived app reproduced the same recipe and render hashes from its own restored v1 backup, and rejected the corresponding v2 copy.

The targeted Swift suites exercise T-DATA-05/06 and the backup and export-lease portions of T-DATA-07. The coordinator tests cover linked and included-media bundle round trips and rejection of a tampered object before project publication. The development capability probe reported database schema 2, recipe schema `1.0.0` and renderer `tg-color-1`. Package provenance records the database schema alongside the recipe schemas and engine versions. The two package-provenance tests passed using the pinned Python environment.

The evidence is in `.build/evidence/tg067/` in the migration worktree, including `archived-replay.log`, `verified-swift.log` and `native-capabilities.json`. The archived replay commands used disposable copies. Production signing, clean-machine installation and full cache-collection acceptance remain open.

## Schema 3 packaged cross-binary replay

The library records whether it was created on schema 3 or migrated. Migration preserves old source digests whose separate ownership could have been lost before schema 3. Physical retirement stays blocked on migrated libraries where an already-open older process could still hold a source URL. Interrupted attempts also block retirement for affected projects. The backend is integrated and the retirement action is outside the tested package.

The packaged `20933bc` app wrote and reopened a schema-2 still library. The packaged `f147790` app migrated its disposable copy to schema 3 and reproduced the same recipe and render hashes. The older app replayed those exact hashes from the restored schema-2 backup. It rejected the upgraded database and an independent comparison verified the database bytes remained unchanged. The backup database and all 72 recorded object hashes and lengths were verified. The migrated library passed SQLite integrity and foreign-key checks.

The source proof is at `.build/evidence/p4-schema3-verified/migration.vYXVqv/independent-migration-report.json` in the integration checkout. The capability manifest reported schema 3. The focused backend merge independently passed 54 Swift tests, including the migration, retirements and IPC regressions. Production-signed replacement and mixed-version physical retirement remain open.

## Repeat the packaged upgrade and rollback

Use a bootstrapped integration checkout and the detached checksum catalogue from each exact package.

```sh
THEMEGRADE_APP_BUNDLE="/path/to/candidate/ThemeGrade.app" \
  tools/themegrade verify-migration "/path/to/archived/ThemeGrade.app" \
  "/path/to/archived-checksums.json" "/path/to/candidate-checksums.json"
```

The command creates a disposable still library with the archived app and runs all replay processes from the evidence directory with a private home and temporary directory. It verifies both packages before and after execution, compares the saved source, recipe and render through upgrade and rollback, and checks SQLite integrity and foreign keys. It independently verifies the archived objects in the original, upgraded and restored copies and in the published backup. The older app must reject the upgraded schema and leave its database and any nonempty WAL byte-identical. The printed evidence directory contains the command logs and a `report.json` on success.

The local development check verified 48 objects per library for schema 1 at `f791516` and 72 for schema 2 at `20933bc` against the clean schema-3 package at `946b38e`. The reports are `.build/evidence/package-migration.Eam538/report.json` and `.build/evidence/package-migration.fH6WNo/report.json`. Release-signed replacement and verification on a second supported Mac remain open.
