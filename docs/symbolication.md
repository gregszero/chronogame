# Native symbolication and minidumps (v1 TODO)

Chronogame v1 stores Sentry events as JSON and groups them by fingerprint. It does **not** symbolicate native stacks and does **not** accept minidumps.

## Why this is deferred

Loupe ships on Godot. Native crashes arrive as Sentry events today; full native symbolication needs:

1. Debug information files (dSYM, Breakpad `.sym`, or PDB) uploaded per release.
2. A symbol store keyed by debug id / code id.
3. A minidump processor (`/api/<project_id>/minidump/`) that walks threads and maps instruction addresses through those symbols.
4. Frame rewriting so the dashboard stack trace shows function names instead of addresses.

## Design sketch for a later phase

- Add `debug_files` metadata (game_id, release, debug_id, object name, S3 key).
- Accept uploads from CI to a private S3 prefix, never from game clients.
- Implement `POST /api/<project_id>/minidump/` as multipart, store the dump in S3, enqueue an Oban job.
- The job shells out to a pinned processor or uses a library, writes a synthetic Sentry event, then reuses the existing issue grouping path.
- Keep raw dumps; never drop them as part of analytics retention (there is none).

Until that lands, Godot/Sentry SDK events that already include managed or script frames will still group and display.
