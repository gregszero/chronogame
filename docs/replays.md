# Replay contract v1

Loupe is a 3D game with a tilted perspective camera over a ground plane. This document is the server contract the client implements.

World coordinates are ground-plane units `{x, y}` where `y` is Godot world `z`.

## Auth

Game clients send the per-game API key as `x-api-key` or `Authorization: Bearer`. Gzip request bodies are accepted (`Content-Encoding: gzip`).

## Remote recording switch

`GET /api/v1/config` includes two per-game flags:

| Field | Type | Default | Meaning |
| --- | --- | --- | --- |
| `replays_enabled` | boolean | `true` | When `false`, the client must not record or upload replay chunks. |
| `replays_sample_rate` | float `0`–`1` | `1.0` | Fraction of sessions that record. `1.0` records every session; `0.0` records none. |

Read both fields when a session starts. Apply them for that session only.

When `replays_enabled` is `false`, the client **must stop recording entirely**. Do not capture frames, do not buffer chunks, do not upload, and do not poll `GET /api/v1/config` or `POST /api/v1/replays/chunks` hoping the flag comes back. Recording work is what causes client lag; skipping upload while still capturing is not enough.

`replays_sample_rate` is a **deterministic per-session coin flip**. Hash the `session_id` into a stable value in `[0, 1)` and record the session only when that value is strictly less than the sample rate. The same `session_id` must always get the same decision for a given rate, including after a process restart. Decide once at session start; do not resample per chunk.

If a client ignores `replays_enabled` and still posts chunks, the server returns HTTP 202 with `status` `disabled` and drops the chunk. Nothing is stored.

## Ingest chunks

`POST /api/v1/replays/chunks`

JSON body:

```json
{
  "session_id": "sess-9",
  "player_id": "device-123",
  "attempt_id": "att-1",
  "map": "harbor",
  "map_version": "c3",
  "seq": 0,
  "started_at": "2027-01-01T12:00:55Z",
  "viewport": {"w": 1280, "h": 720},
  "bounds": {"min_x": -12.5, "min_y": 4.0, "max_x": 18.0, "max_y": 22.5},
  "frames": []
}
```

- `attempt_id` and `map` may be null for menus.
- `map_version` is the game `content_version` string.
- `seq` is an integer, monotonic per session, starting at 0.
- `started_at` is ISO8601 with any fractional precision, `Z` or offset.
- `bounds` is required for Loupe. Generic games may send `world: {w, h}` instead; the server stores that as bounds from `(0,0)` to `(w,h)`.
- `viewport` is the screen size in pixels. `tap.sx` / `tap.sy` use this space.

Each frame has `t` in milliseconds since `started_at` and `k` for kind:

| `k` | Fields |
| --- | --- |
| `cam` | `x`, `y`, `zoom`, `yaw`. Optional `fp` (4 ground corners, clockwise from top-left) on older chunks. Send only when the camera moves, at most ~10 Hz (5 Hz on low tier). |
| `tap` | `x`, `y` ground point under the finger, or the hit object position when `r=found`. `sx`, `sy` viewport pixels. `r` is `found`, `wrong`, `ui`, or `none`. Optional `obj`. |
| `drag_start` / `drag_end` | |
| `pinch_start` / `pinch_end` | `zoom` |
| `ui` | `id`, e.g. `hint_button`, `pause`, `settings` |
| `hint` | `target`, optional `x`, `y` |
| `found` | `obj`, `x`, `y` |
| `focus` | `on` boolean |
| `marker` | `label` |
| `state` | `screen`: `menu`, `level_select`, `case`, `results`, or `pause` |

Idempotent on `(session_id, seq)`. A duplicate seq is accepted with no effect.

Per-chunk size cap is 512 KB. Larger bodies return HTTP 413.

If the player has `analytics_opt_out`, the chunk is not stored and the reply status is `opted_out`.

If the game has `replays_enabled` set to `false`, the chunk is not stored and the reply status is `disabled`.

Response is HTTP 202:

```json
{"status": "accepted", "session_id": "sess-9", "seq": 0}
```

`status` is `accepted`, `duplicate`, `opted_out`, `disabled`, or `rejected`.

## Storage

Raw chunk JSON is stored in S3 when configured, otherwise on the local uploads volume. Postgres table `replay_chunks` indexes `session_id`, `attempt_id`, `map`, `seq`, time range, and byte size. Raw replay chunks are deleted after 30 days, or 90 days when attached to a crash or bug investigation; anonymized aggregate heatmaps are kept indefinitely. A daily job removes expired chunk rows and their stored files. Admins can pin a session with **Keep for investigation** on the session page. `REPLAY_RETENTION_DAYS` and `REPLAY_PINNED_RETENTION_DAYS` override the defaults. LGPD privacy delete still removes a player's remaining chunks and stored files immediately.

## Map images

`PUT /api/v1/maps/:map_id` with the game API key.

Multipart:

- `image`: WebP preferred; PNG and JPEG are accepted. Max 8 MB. Longest side at most 2048 px.
- `meta`: JSON `{version, bounds: {min_x, min_y, max_x, max_y}, name?}`. `version` is the same `content_version` string used as replay `map_version`.

The image is an orthographic top-down render fitted exactly to `bounds`, north up. Image top = `min_y` (north), left = `min_x`. Ground coordinates map onto the image linearly:

- image x = `(x - min_x) / (max_x - min_x) * width`
- image y = `(y - min_y) / (max_y - min_y) * height`

Maps are stored versioned. Dashboard image reads require an admin session.

## Crash and error linking

Loupe must set these Sentry tags on every crash or error event so the dashboard can open the matching replay:

| Tag | When | Value |
| --- | --- | --- |
| `chronogame.session_id` | Always | The same `session_id` sent on analytics events and replay chunks |
| `chronogame.attempt_id` | While a case is active | The current case `attempt_id` |

Example Sentry scope:

```
Sentry.set_tag("chronogame.session_id", session_id)
Sentry.set_tag("chronogame.attempt_id", attempt_id)  # omit in menus
```

The server resolves a session in this order:

1. `chronogame.session_id` tag (preferred)
2. Sentry `contexts.session.id`, then legacy `session_id` tag / extra
3. The player's session whose time window covers the crash timestamp
4. A replay chunk for that player covering the same window

The resolved `session_id` and `attempt_id` are stored on the crash row at ingest. If the session or replay arrives later, the link is filled in lazily and cached.

On the issue event page, **Open replay** opens the session player a few seconds before the crash timestamp and draws a crash marker on the timeline. If no replay chunks exist, the session event timeline is shown instead. The issue page lists affected sessions that have replays. When `chronogame.attempt_id` is present, it links to that attempt's events on the session page.

## Playback

The dashboard session page draws the map image for the matching `map_version`, or a grid if none is uploaded. Player view is the default: the map is cropped and zoomed to the camera rectangle, north up (`image top = min_y`, `left = min_x`). Camera frames with `fp` use that ground polygon. Newer chunks omit `fp`; the player then builds the rectangle from `x`, `y`, `zoom`, `yaw`, and the chunk `viewport`, and holds the last camera sample between gaps. Overview mode shows the whole map with the camera rectangle drawn as a bright outlined quad. The event feed uses `m:ss` timestamps and plain English. Sentry events with level `error` or `warning` whose message starts with `Sentry:` are shown as muted SDK warnings, not crash markers. `state` frames appear as scrubber segments.
