# chronogame

Personal game backend, analytics, crash ingest, and admin dashboard for Gregory Mendes's games. Loupe is first; supercreep and Micro Life can be added as more `games` rows. This repo is the backend and dashboard only — no game client integration yet.

## Stack

- Elixir / Phoenix LiveView (no separate SPA)
- PostgreSQL + TimescaleDB
- Oban for background jobs
- Phoenix PubSub, Channels, Presence, LiveDashboard, Telemetry
- AWS S3 via ExAws (presigned URLs). Local disk is used when `AWS_S3_BUCKET` is unset, including production (`/app/uploads`).
- Production deploys with Kamal from GitHub Actions

## Setup

Requirements: Elixir 1.17+, PostgreSQL 16 with TimescaleDB, or Docker.

```bash
# Option A: Docker
docker compose up -d

# Option B: local Postgres with TimescaleDB loaded
# shared_preload_libraries = 'timescaledb'
# CREATE EXTENSION timescaledb;

mix setup
mix phx.server
```

`mix setup` creates the database, runs migrations, and seeds:

- Admin: `admin@chronogame.local` / `chronogame-admin-pass`
- Games: `loupe`, `supercreep`
- Demo players, events, crashes, and feedback

Open [http://localhost:4000](http://localhost:4000) and sign in.

To show live dashboard updates:

```bash
mix chronogame.simulate
```

Create another admin:

```bash
mix chronogame.create_admin ops@example.com 'a-long-password-here'
```

There is no public sign-up.

## Environment variables

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | Production Postgres URL |
| `SECRET_KEY_BASE` | Phoenix cookie/session secret |
| `PHX_HOST` | Public hostname |
| `PORT` | HTTP port (default 4000) |
| `S3_BUCKET` / `AWS_S3_BUCKET` | S3 bucket for screenshots and large crash attachments |
| `AWS_REGION` | S3 region |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | S3 credentials |
| `LOCAL_UPLOAD_ROOT` | Local upload directory when S3 is unset (production default `/app/uploads`) |
| `MAX_UPLOAD_BYTES` | Screenshot/attachment size cap (default 5242880) |
| `ADMIN_EMAIL` / `ADMIN_PASSWORD` | First production admin, created on boot if none exists |
| `CHRONOGAME_ADMIN_EMAIL` / `CHRONOGAME_ADMIN_PASSWORD` | Optional local seed admin override |

If the S3 vars are empty, files are stored on local disk. In production that directory is the `chronogame_uploads` volume mounted at `/app/uploads`. Dashboard screenshot links require an admin session.

## API

Game clients authenticate with a per-game API key. Never put a server secret in a client.

Browser clients must send an `Origin` that is on the game's CORS allowlist (dashboard → game settings). Native clients that omit `Origin` keep working. The API no longer responds with `Access-Control-Allow-Origin: *`. Allowlist entries must be exact origins; wildcards are rejected.

### SDK config

```bash
curl http://localhost:4000/api/v1/config \
  -H "Authorization: Bearer $LOUPE_API_KEY"
```

Returns the game slug, platforms, Sentry DSN, schema strict flag, CORS origins, and endpoint paths so the client does not need a hand-copied DSN.

### Ingest events

```bash
curl -X POST http://localhost:4000/api/v1/events \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "events": [{
      "event_id": "550e8400-e29b-41d4-a716-446655440000",
      "name": "clue_found",
      "schema_version": 1,
      "install_id": "device-123",
      "session_id": "sess-9",
      "timestamp": "2026-12-31T20:00:00Z",
      "app_version": "0.5.0",
      "content_version": "c3",
      "platform": "android",
      "device_tier": "mid",
      "locale": "en-US",
      "entitlements": {"full_game": true},
      "payload": {"map": "harbor", "clue": "lantern"}
    }]
  }'
```

Batches are idempotent on `event_id`. Timestamps may be ISO8601 with 0–9 fractional digits and either `Z` or a numeric offset; they are stored as UTC microseconds. An invalid timestamp is a per-event `rejected` result and does not consume the event id. If a previous crash claimed an id without storing the event, a retry stores it instead of returning `duplicate`. The response stays `202` and still includes summary counts (`accepted`, `duplicates`, `opted_out`, `errors`) plus `rejected` and a per-index `results` array:

```json
{
  "accepted": 1,
  "duplicates": 0,
  "opted_out": 0,
  "rejected": 1,
  "errors": [{"index": 1, "event_id": "…", "reason": "missing name"}],
  "results": [
    {"index": 0, "event_id": "550e8400-e29b-41d4-a716-446655440000", "status": "accepted"},
    {"index": 1, "event_id": "…", "status": "rejected", "reason": "missing name"}
  ]
}
```

`status` is one of `accepted`, `duplicate`, `opted_out`, or `rejected`. Clients should ack `accepted`, `duplicate`, and `opted_out`, and drop permanently `rejected` events.

Optional per-game event schemas live in game settings. Unknown names are stored and flagged `unknown` in the dashboard unless **strict** mode is on, in which case they are rejected. Known events missing required payload props are rejected.

Raw events go to a Timescale hypertable and are never dropped. Chunks older than one month are compressed.

### Feedback

```bash
# Optional screenshot upload URL
curl -X POST http://localhost:4000/api/v1/feedback/uploads \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"filename":"shot.png","content_type":"image/png"}'

# PUT the file to the returned URL, then:
curl -X POST http://localhost:4000/api/v1/feedback \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "install_id": "device-123",
    "rating": 4,
    "text": "Harbor case was great",
    "app_version": "0.5.0",
    "build": "42",
    "screenshot_key": "feedback/loupe/....png",
    "map_id": "harbor",
    "context": {"map": "harbor", "camera": "iso"}
  }'
```

Feedback is stored even when the player has `analytics_opt_out` set. Analytics ingest still honors opt-out.

`map_id` is optional. If it is omitted, the server copies `map_id`, `map`, or `level` from `context`. The upload response includes `max_bytes`. When S3 is unset, `PUT` the file to the returned local URL; files larger than the size cap get `413`.

### Privacy

```bash
curl -X POST http://localhost:4000/api/v1/privacy/opt-out \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"install_id":"device-123","analytics_opt_out":true}'

curl -X POST http://localhost:4000/api/v1/privacy/delete \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"install_id":"device-123"}'
```

Deletion is an Oban job. Event rows are removed in daily batches so compressed Timescale chunks stay manageable.

## Point a Sentry SDK at chronogame

Each game has a Sentry project id and public key. Clients should read the DSN from `GET /api/v1/config`. The dashboard game settings page also shows it:

```
https://<sentry_public_key>@<host>/<sentry_project_id>
```

In the official Godot Sentry SDK:

```
[sentry]
dsn = "https://<sentry_public_key>@chronogame.example.com/<project_id>"
```

The SDK will POST envelopes to `/api/<project_id>/envelope/`. Auth is the DSN public key (`X-Sentry-Auth` or `?sentry_key=`). Uncompressed bodies and `Content-Encoding: gzip` or `deflate` are supported. Empty envelopes return 400. The legacy `/store/` endpoint is also implemented.

Native symbolication and minidumps are **not** in v1. See [docs/symbolication.md](docs/symbolication.md).

## Architecture

- `games` scopes every player, event, crash, and feedback row.
- Clients send analytics to `/api/v1/events` with a rotatable API key.
- Players are anonymous and upserted from `install_id`.
- Events land in the `events` hypertable. Continuous aggregates power hourly/daily counts, DAU/WAU/MAU, sessions, and top event names.
- Crash envelopes are grouped into issues by SDK fingerprint or exception type + top in-app frames. New and regressed issues broadcast over PubSub.
- Attachments larger than a few KB go to S3, or to local disk (`/app/uploads` in production) when S3 is unset.
- The LiveView dashboard is admin-only. Live events show a payload summary and expand to pretty JSON; Event explorer groups a payload property such as `hint_used` by `map`, then by `target`. Session pages list a playthrough timeline and a canvas replay. Replay ingest is documented in [docs/replays.md](docs/replays.md). LiveDashboard and Oban Web sit behind the same session.
- Later phases, not built yet: cloud saves, purchase ledger, hint ledger, remote config, map packs, leaderboards, gameplay replays.

## Production deploy

Every push to `main` runs `.github/workflows/deploy.yml`: tests against TimescaleDB, then `kamal deploy` to `root@31.97.252.19`. The same workflow can be started with **workflow_dispatch**.

chronogame shares the existing kamal-proxy with Clickbox. The workflow never reboots that proxy, never runs `kamal prune` beyond this service, and never runs `docker system prune`.

### DNS

Add a Cloudflare A record:

```
chronogame.lumus.gg  A  31.97.252.19
```

Leave the record DNS-only or proxied. If it is proxied, set Cloudflare SSL to **Full**. Until the record exists, the workflow smoke check warns and continues.

### GitHub Actions secrets

Already expected on `gregszero/chronogame`:

- `SSH_PRIVATE_KEY` — ed25519 deploy key whose public half is on the server
- `SECRET_KEY_BASE`
- `POSTGRES_PASSWORD`

Gregory still needs to add:

- `ADMIN_EMAIL`
- `ADMIN_PASSWORD`

Optional later:

- `AWS_ACCESS_KEY_ID`
- `AWS_SECRET_ACCESS_KEY`
- `AWS_REGION`
- `S3_BUCKET`

The workflow sets `KAMAL_REGISTRY_PASSWORD` to `GITHUB_TOKEN` (`packages: write`). `.kamal/secrets` reads every Kamal secret from the environment; empty optional values are fine.

On boot the release builds `DATABASE_URL` from `POSTGRES_PASSWORD` and host `chronogame-db`, runs migrations (including `CREATE EXTENSION timescaledb`), and creates the first admin if the admins table is empty. The password is never logged.

### Useful Kamal commands

```bash
kamal app logs -f
kamal app exec --interactive --reuse "bin/chronogame remote"
kamal accessory details db
```

Do not run `kamal proxy reboot`, `kamal accessory reboot db`, or any prune that would touch Clickbox.

## Tests

```bash
mix test
```
