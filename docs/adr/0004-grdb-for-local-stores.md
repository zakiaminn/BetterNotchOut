# 0004. GRDB for clipboard history and other local stores

- Status: accepted
- Date: 2026-12-11
- Milestone: M6

## Context

Clipboard history (CLIP-01) has to survive restarts, hold up to a few thousand clips with their images and rich text, be searched as the user types, and be trimmed to the user's limit. Saved lists and snippets (CLIP-09) need ordering and identities that sync across Macs. The plan from the start was to keep bulk data in SQLite through GRDB.swift (MIT). Every new dependency gets an ADR explaining why the platform's own APIs aren't enough; this is GRDB's.

Platform options:

- **Core Data / SwiftData:** model files, migrations and threading rules that are harder to keep off the main thread; SwiftData needs macOS 14 and its background contexts are awkward under Swift 6 strict concurrency.
- **The raw `sqlite3` C API:** works, but every statement, binding, transaction and migration would be hand-written, which is exactly what GRDB is.
- **JSON or property-list files:** rewriting a whole file per copy doesn't scale to thousands of clips with images, and search would load everything into memory.

## Decision

Use GRDB.swift, pinned to an exact version (7.9.0), in the Features package as a per-feature dependency (`featureExtras` in `Packages/Features/Package.swift`), so only features that need SQLite link it.

- A `DatabasePool` (WAL) on disk: reads don't wait on writes, and every call is `async`, running on GRDB's own queues rather than the main thread. Image bytes never pass through the UI thread.
- Schema changes go through `DatabaseMigrator`; shipped migrations are never edited.
- Tests use an in-memory `DatabaseQueue` and build their own fixtures (including other apps' layouts for CLIP-03 import), never the user's files.
- Other apps' databases (Maccy, Alfred) are copied to a temporary folder and the copy is opened read-only.

## Consequences

- One more package to resolve and build (about 35 s on a clean build); the app grows by roughly 1.5 MB per architecture.
- GRDB's MIT license is GPL-3.0-compatible; it's listed in `CREDITS.md`.
- Later stores (screen time, network history, listening library) can reuse the same pattern.
