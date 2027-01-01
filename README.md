# chronogame

Self-hosted game analytics, crash reporting, feedback, sessions, and visual replays. Point a Sentry-compatible SDK at your own server, send gameplay events with a per-game API key, and inspect the results in a Phoenix LiveView dashboard.

chronogame is built on Elixir, Phoenix LiveView, PostgreSQL, and TimescaleDB.

## What it does

- Ingest gameplay events in batches, idempotent on `event_id`
- Accept crash envelopes from official Sentry SDKs and group them into issues
- Collect player feedback, including optional screenshots
- Track anonymous players and sessions
- Replay a session on a map image from recorded camera, tap, hint, and find frames
- Show live events, payload breakdowns, and retention in an admin dashboard
- Expose a read-only MCP endpoint so an assistant can query the same data

## Screenshots

These images are from local seeded demo data, not real players.

![Overview](docs/images/overview.png)

![Live events](docs/images/live-events.png)

![Session replay](docs/images/session-replay.png)

![Event explorer](docs/images/event-explorer.png)

## 5-minute local quickstart

Requirements: Docker, or Elixir 1.17+ with PostgreSQL 16 and TimescaleDB.

```bash
docker compose up -d
mix setup
mix phx.server
```

`mix setup` creates the database, runs migrations, and seeds a local admin plus demo games and events.

Open [http://localhost:4000](http://localhost:4000) and sign in with the seeded local admin from `priv/repo/seeds.exs`. Change that password before sharing the machine. The seed also loads demo map images and heatmap replay data.

To generate live demo traffic:

```bash
mix chronogame.simulate
```

There is no public sign-up. Create another admin with:

```bash
mix chronogame.create_admin ops@example.com 'a-long-password-here'
```

To rebuild first-seen rows or load historical retention cohorts:

```bash
mix chronogame.backfill_first_seen
mix chronogame.simulate_retention --game loupe --days 45
```

## Self-hosting

### Plain Docker

Build the release image from the included `Dockerfile`, run TimescaleDB, and start the app with the environment variables below. Mount a volume at `/app/uploads` if you are not using S3.

```bash
docker build -t chronogame .
docker run --rm -p 4000:4000 \
  -e PHX_SERVER=true \
  -e PHX_HOST=chronogame.example.com \
  -e SECRET_KEY_BASE=... \
  -e DATABASE_URL=ecto://chronogame:...@db/chronogame \
  -e ADMIN_EMAIL=... \
  -e ADMIN_PASSWORD=... \
  -v chronogame_uploads:/app/uploads \
  chronogame
```

### Kamal

Copy [`config/deploy.example.yml`](config/deploy.example.yml) to your own deploy config and replace the placeholder host, registry, and secrets. [`config/deploy.yml`](config/deploy.yml) is the maintainer's deployment and is not a template.

On boot the release runs migrations, including `CREATE EXTENSION timescaledb`, and creates the first admin if none exists.

### Environment variables

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | Postgres URL |
| `SECRET_KEY_BASE` | Phoenix cookie and session secret |
| `PHX_HOST` | Public hostname |
| `PORT` | HTTP port, default 4000 |
| `ADMIN_EMAIL` / `ADMIN_PASSWORD` | First admin, created on boot if the admins table is empty |
| `S3_BUCKET` / `AWS_S3_BUCKET` | Optional bucket for screenshots, crash attachments, maps, and replays |
| `AWS_REGION` | S3 region |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | S3 credentials |
| `LOCAL_UPLOAD_ROOT` | Local file directory when S3 is unset. Production default `/app/uploads` |
| `MAX_UPLOAD_BYTES` | Screenshot and attachment size cap |
| `REPLAY_RETENTION_DAYS` | Raw replay chunk retention, default 30 |
| `REPLAY_PINNED_RETENTION_DAYS` | Retention for sessions kept for a crash, bug, or admin pin, default 90 |

If S3 is unset, files stay on local disk. Dashboard file links require an admin session.

## Create a game

1. Sign in to the dashboard.
2. Open **Manage games** and create a game.
3. Copy the API key immediately. It is shown once.
4. Open the game settings page for the Sentry DSN, CORS origins, and event schemas.

Clients can also fetch the DSN and endpoint list from `GET /api/v1/config` with the game API key. Pass `player_id` to fold in experiment assignments, or fetch them from `GET /api/v1/experiments?player_id=...`. See [docs/experiments.md](docs/experiments.md).

## SDK integration

Game clients authenticate with the per-game API key. Do not put a server secret in a client.

Browser builds must send an `Origin` that is on the game's CORS allowlist. Native clients that omit `Origin` keep working.

### Events

```bash
curl -X POST https://chronogame.example.com/api/v1/events \
  -H "Authorization: Bearer $GAME_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "events": [{
      "event_id": "550e8400-e29b-41d4-a716-446655440000",
      "name": "level_started",
      "schema_version": 1,
      "install_id": "device-123",
      "session_id": "sess-9",
      "timestamp": "2027-01-01T12:00:55Z",
      "app_version": "1.0.0",
      "content_version": "c3",
      "platform": "android",
      "device_tier": "mid",
      "device_model": "Pixel 8",
      "device_type": "phone",
      "os_name": "Android",
      "os_version": "14",
      "payload": {"map": "harbor", "level": 1}
    }]
  }'
```

Timestamps may be ISO8601 with 0 to 9 fractional digits and `Z` or a numeric offset. The batch response is HTTP 202:

```json
{
  "accepted": 1,
  "duplicates": 0,
  "opted_out": 0,
  "rejected": 0,
  "errors": [],
  "results": [
    {"index": 0, "event_id": "550e8400-e29b-41d4-a716-446655440000", "status": "accepted"}
  ]
}
```

`status` is `accepted`, `duplicate`, `opted_out`, or `rejected`. Ack the first three. Drop permanently rejected events.

Optional device fields on each event:

| Field | Example | Notes |
| --- | --- | --- |
| `device_model` | `Pixel 8` | Hardware model. Godot: `OS.get_model_name()` |
| `device_type` | `phone` | `phone`, `tablet`, `desktop`, `browser`, … |
| `os_name` | `Android` | Godot: `OS.get_name()` |
| `os_version` | `14` | Godot: `OS.get_version()` |

The Players dashboard keeps the latest known value per player. Crash envelopes can also fill these from Sentry `contexts.device` and `contexts.os`.

### Performance

Clients send 30–60s summaries, not per-frame rows, to `POST /api/v1/perf`. See [docs/performance.md](docs/performance.md) for the Godot contract. The dashboard Performance page shows FPS, load times, memory, device-tier correlation, and version regressions. Opted-out players are excluded.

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
    "session_id": "sess-9",
    "attempt_id": "att-1",
    "kind": "feedback",
    "context": {"map": "harbor", "camera": "iso"}
  }'
```

Feedback is stored even when the player has `analytics_opt_out` set. Analytics ingest still honors opt-out. Privacy deletion removes that player's feedback and screenshots.

Optional client fields: `kind` (`feedback` default, `bug`, `idea`, `rating`), `session_id`, `attempt_id`, `map_id`, `platform`, `severity`, `steps`, `expected`, `actual`. If `map_id` is omitted, the server copies `map_id`, `map`, or `level` from `context`. Full Godot notes: [docs/feedback.md](docs/feedback.md). The upload response includes `max_bytes`. When S3 is unset, `PUT` the file to the returned local URL; files larger than the size cap get `413`.

### Sentry DSN

```
https://<sentry_public_key>@chronogame.example.com/<project_id>
```

Godot:

```
[sentry]
dsn = "https://<sentry_public_key>@chronogame.example.com/<project_id>"
```

Unity:

```csharp
SentrySdk.Init(options =>
{
    options.Dsn = "https://<sentry_public_key>@chronogame.example.com/<project_id>";
});
```

JavaScript:

```js
Sentry.init({
  dsn: "https://<sentry_public_key>@chronogame.example.com/<project_id>",
});
```

The SDK posts to `/api/<project_id>/envelope/`. Uncompressed bodies and gzip or deflate are accepted. Native symbolication is not in v1. See [docs/symbolication.md](docs/symbolication.md).

Set Sentry tags `chronogame.session_id` and, during a case, `chronogame.attempt_id` so crash events link to the matching session replay. See [docs/replays.md](docs/replays.md).

### Feedback

`POST /api/v1/feedback` stores typed entries (`feedback`, `bug`, `idea`, `rating`) with optional session, attempt, map, and screenshot fields. Feedback is kept even when the player has opted out of analytics. Screenshot uploads use `POST /api/v1/feedback/uploads`. See [docs/feedback.md](docs/feedback.md).

### Replays

See [docs/replays.md](docs/replays.md) for chunk ingest, map image upload, playback coordinates, and retention.

## Event schema registry

Each game can list known event names and optional required payload properties in game settings. Unknown events are stored and flagged in the dashboard unless **strict** mode is on, in which case they are rejected. Known events missing required properties are rejected.

## Privacy

- `POST /api/v1/privacy/opt-out` stops analytics and replay storage for that install. Feedback is still accepted because it is an explicit player action.
- `POST /api/v1/privacy/delete` queues deletion of that player's events, crashes, feedback, sessions, and replays, then anonymizes the player row.
- Raw events are kept and compressed after one month. There is no automatic drop of analytics history.
- Raw replay chunks are deleted after 30 days, or 90 days when attached to a crash or bug investigation; anonymized aggregate heatmaps are kept indefinitely.
- Operators are responsible for player consent, a privacy notice, retention choices, and responding to access or deletion requests under LGPD, GDPR, or other applicable law. chronogame provides the opt-out and deletion endpoints; it does not collect consent for you.

## Architecture

```mermaid
flowchart LR
  Client[Game client] -->|API key| Events["/api/v1/events"]
  Client -->|Sentry DSN| Crashes["/api/project/envelope"]
  Client -->|API key| Feedback["/api/v1/feedback"]
  Client -->|API key| Replays["/api/v1/replays/chunks"]
  Events --> Timescale[(TimescaleDB events)]
  Crashes --> Postgres[(PostgreSQL)]
  Feedback --> Postgres
  Replays --> Files[S3 or local uploads]
  Dashboard[LiveView dashboard] --> Timescale
  Dashboard --> Postgres
  MCP["/mcp read-only"] --> Timescale
  MCP --> Postgres
```

A/B experiments are per game: sticky hash assignment, variant params, exposure events, and a results page. The client contract is [docs/experiments.md](docs/experiments.md).

Per-map heatmaps live at `/dashboard/games/:slug/maps/:map_id`. Replay taps, hint-used targets, found points, and stuck points are extracted at ingest, aggregated server-side into a grid, and drawn on a canvas over the map image, or a plain grid when no image is uploaded. Filters cover date range, `map_version`, and platform. Opted-out and deleted players are excluded.

Install / first-seen is stored per player per game. The install timestamp is the earliest `first_open` or `session_start` when either event exists; otherwise it is the first stored event. `player_daily_activity` keeps cohort retention queries off the raw hypertable. The Retention page shows a per-game cohort triangle, D1/D3/D7/D14/D30 rates, rolling retention, and a curve, with platform, app version, and country filters.

## API reference

| Endpoint | Purpose |
| --- | --- |
| `GET /api/v1/config` | Game config and Sentry DSN |
| `POST /api/v1/events` | Event batches |
| `POST /api/v1/feedback` | Player feedback |
| `POST /api/v1/feedback/uploads` | Screenshot upload URL |
| `POST /api/v1/privacy/opt-out` | Analytics opt-out |
| `POST /api/v1/privacy/delete` | Player deletion |
| `POST /api/v1/replays/chunks` | Replay frames |
| `PUT /api/v1/maps/:map_id` | Versioned map image |
| `POST /api/:project_id/envelope` | Sentry envelope |
| `POST /mcp` | Read-only MCP |

MCP connection notes are in [docs/mcp.md](docs/mcp.md).

## Roadmap

- Cloud saves
- Purchase and hint ledgers
- Remote config
- Leaderboards

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), and [LICENSE](LICENSE).

## Tests

```bash
mix test
```
