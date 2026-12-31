# chronogame

Personal game backend, analytics, crash ingest, and admin dashboard for Gregory Mendes's games. Loupe is first; supercreep and Micro Life can be added as more `games` rows. This repo is the backend and dashboard only — no game client integration yet.

## Stack

- Elixir / Phoenix LiveView (no separate SPA)
- PostgreSQL + TimescaleDB
- Oban for background jobs
- Phoenix PubSub, Channels, Presence, LiveDashboard, Telemetry
- AWS S3 via ExAws (presigned URLs). Local disk is used when `AWS_S3_BUCKET` is unset.
- Later deploy target: Kamal on Hetzner (`Dockerfile`, `config/deploy.yml`)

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
| `AWS_S3_BUCKET` | S3 bucket for screenshots and large crash attachments |
| `AWS_REGION` | S3 region |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | S3 credentials |
| `CHRONOGAME_ADMIN_EMAIL` / `CHRONOGAME_ADMIN_PASSWORD` | Optional seed admin override |

Bucket and region are not chosen yet; leave the AWS vars empty for local disk storage.

## API

Game clients authenticate with a per-game API key. Never put a server secret in a client.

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

Batches are idempotent on `event_id`. Raw events go to a Timescale hypertable and are never dropped. Chunks older than one month are compressed.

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
    "context": {"map": "harbor", "camera": "iso"}
  }'
```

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

Each game has a Sentry project id and public key. The dashboard game settings page shows the DSN:

```
https://<sentry_public_key>@<host>/<sentry_project_id>
```

In the official Godot Sentry SDK:

```
[sentry]
dsn = "https://<sentry_public_key>@chronogame.example.com/<project_id>"
```

The SDK will POST envelopes to `/api/<project_id>/envelope/`. Auth is the DSN public key (`X-Sentry-Auth` or `?sentry_key=`). Gzip is supported. The legacy `/store/` endpoint is also implemented.

Native symbolication and minidumps are **not** in v1. See [docs/symbolication.md](docs/symbolication.md).

## Architecture

- `games` scopes every player, event, crash, and feedback row.
- Clients send analytics to `/api/v1/events` with a rotatable API key.
- Players are anonymous and upserted from `install_id`.
- Events land in the `events` hypertable. Continuous aggregates power hourly/daily counts, DAU/WAU/MAU, sessions, and top event names.
- Crash envelopes are grouped into issues by SDK fingerprint or exception type + top in-app frames. New and regressed issues broadcast over PubSub.
- Attachments larger than a few KB go to S3 (or local disk in dev).
- The LiveView dashboard is admin-only. LiveDashboard and Oban Web sit behind the same session.
- Later phases, not built yet: cloud saves, purchase ledger, hint ledger, remote config, map packs, leaderboards, gameplay replays.

## Tests

```bash
mix test
```
