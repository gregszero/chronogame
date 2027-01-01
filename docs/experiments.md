# Experiment contract v1

Loupe (and later games) fetch sticky A/B assignments from chronogame, apply variant params, and log exposure the first time a varied param actually matters. This document is the client contract.

## Auth

Send the per-game API key as `x-api-key` or `Authorization: Bearer`. Native clients may omit `Origin`. Browser clients must send an allowlisted `Origin`.

## Fetch assignments

Preferred:

```
GET /api/v1/experiments?player_id=device-123&platform=android&app_version=0.5.0
```

`install_id` is accepted as an alias for `player_id`. Use the same stable id the client already sends on analytics events (`install_id` / `player_id`).

The same assignment object is folded into config when `player_id` is present:

```
GET /api/v1/config?player_id=device-123&platform=android&app_version=0.5.0
```

`GET /api/v1/config` without `player_id` returns the usual SDK config and skips assignment.

### Response

```json
{
  "player_id": "device-123",
  "opted_out": false,
  "experiments": [
    {
      "key": "hint_difficulty",
      "variant": "generous",
      "params": {
        "hint_cooldown_seconds": 15,
        "starting_hint_balance": 5,
        "hints_per_rank_up": 2,
        "escalating_hint_steps": [0, 1]
      },
      "assignment_version": 1
    }
  ]
}
```

Each assignment always includes:

| Field | Meaning |
| --- | --- |
| `key` | Experiment key |
| `variant` | Variant key |
| `params` | Free-form JSON object for that variant |
| `assignment_version` | Integer. Changes when variants, weights, params, or targeting change |

The client uses `assignment_version` to tell when a cached assignment is stale.

Only **running** experiments that match targeting are returned. Draft and stopped experiments are omitted. A targeting miss (platform or app version) also omits that experiment.

`platform` and `app_version` query params are required for targeting to work. If an experiment targets platforms or versions and the client omits those params, the experiment is omitted.

## Assignment

Assignment is a deterministic hash of `(player_id, experiment key)`:

1. `SHA-256(player_id + ":" + experiment_key)`
2. First 8 bytes as an unsigned big-endian integer, modulo 10_000
3. Variants sorted by key; each takes a contiguous slice of buckets proportional to weight

The first successful assignment is stored. Later fetches return the stored variant even if weights change, unless that variant key no longer exists. The same player therefore stays in the same variant for the life of the experiment.

Fetching assignments leaves exposure unlogged. The client logs exposure later.

## Client boot, cache, and fallback

Fetch once at boot. Cache the successful response on disk, including `assignment_version` per experiment.

Apply params in this order:

1. **Successful fetch.** Replace the disk cache with the response. Apply each returned `params` object.
2. **Offline, timeout, or non-2xx.** Use the disk cache if present. If there is no cache, use **control**.
3. **Opted out** (`analytics_opt_out`, locally or because the response has `"opted_out": true`). Use **control**. Do not apply a cached treatment variant.
4. **Experiment missing from a successful response** (draft, stopped, or targeting miss). Use **control** for that experiment and drop it from the cache.

Do not re-fetch on every hint request. A later boot fetch may return a higher `assignment_version`; replace the cache and apply the new params.

## Control and defaults

**Control** is the variant marked control in the dashboard, usually key `control`. Its `params` are the baseline values.

**Compiled defaults** are the values baked into the client. They must match the intended control params so a fresh install behaves as control before the first successful fetch.

When this document says “fall back to control”:

- If the client has a cached or last-fetched control `params` object for that experiment, use those params.
- Otherwise use compiled defaults.

Loupe hint-difficulty params (example, not hardcoded on the server):

```json
{
  "hint_cooldown_seconds": 30,
  "starting_hint_balance": 3,
  "hints_per_rank_up": 1,
  "escalating_hint_steps": [0, 1, 2]
}
```

| Param | Meaning |
| --- | --- |
| `hint_cooldown_seconds` | Seconds before another hint can be requested |
| `starting_hint_balance` | Hints granted at the start of a case or rank |
| `hints_per_rank_up` | Hints granted on rank-up or equivalent reward |
| `escalating_hint_steps` | Ordered hint strength steps |

Params are a JSON object. Missing keys fall back to compiled defaults for that key. If `params` fails to parse, or contains an unknown or invalid param, the client must fall back to **control** for that experiment and log `experiment_error`. Do not apply a partial params object.

If the player is opted out, the assignment API still returns running experiments, but every `variant` is the control key and `params` are the control params. `opted_out` is `true`. The server does not persist an assignment for opted-out players.

## Exposure

Log `experiment_exposure` the first time a varied param **matters**, not when assignments are fetched. For Loupe hint difficulty, that is the first hint request (or the first time cooldown, balance, rank-up grant, or escalating step is read).

Send it through the normal events API:

```
POST /api/v1/events
```

```json
{
  "events": [
    {
      "event_id": "550e8400-e29b-41d4-a716-446655440000",
      "name": "experiment_exposure",
      "schema_version": 1,
      "install_id": "device-123",
      "player_id": "device-123",
      "session_id": "sess-9",
      "timestamp": "2027-01-01T12:00:55Z",
      "app_version": "0.5.0",
      "platform": "android",
      "payload": {
        "experiment_key": "hint_difficulty",
        "variant_key": "generous",
        "assignment_version": 1
      }
    }
  ]
}
```

Required payload fields:

- `experiment_key`
- `variant_key`
- `assignment_version`

Send the values from the assignment the client actually applied. If the client fell back to compiled defaults and never received an assignment, do not send exposure.

Log exposure once per experiment per install. Retries are safe: ingest is idempotent on `event_id`, and the server keeps the first exposure per player and experiment.

If the player is opted out, do not send `experiment_exposure`. Analytics ingest already drops opted-out events.

`experiment_exposure` is a built-in event. It is accepted even when strict event schema is on. If a schema row exists, its required props still apply.

## Assignment errors

If a variant's `params` fail to parse, or contain unknown or invalid params, the client must:

1. Fall back to **control** for that experiment.
2. Log `experiment_error` with `experiment_key`, `variant_key`, `assignment_version`, and `reason`.
3. Skip `experiment_exposure` for that failed assignment. The player is on control, not the assigned variant.

Send it through `POST /api/v1/events`:

```json
{
  "events": [
    {
      "event_id": "7c9e6679-7425-40de-944b-e07fc1f90ae7",
      "name": "experiment_error",
      "schema_version": 1,
      "install_id": "device-123",
      "player_id": "device-123",
      "session_id": "sess-9",
      "timestamp": "2027-01-01T12:00:55Z",
      "app_version": "0.5.0",
      "platform": "android",
      "payload": {
        "experiment_key": "hint_difficulty",
        "variant_key": "generous",
        "assignment_version": 1,
        "reason": "unknown_param"
      }
    }
  ]
}
```

Required payload fields:

- `experiment_key`
- `variant_key`
- `assignment_version`
- `reason`

Use the assignment the client received, not the control fallback. Suggested `reason` values:

| Reason | When |
| --- | --- |
| `parse_failed` | `params` is missing, not an object, or cannot be parsed |
| `unknown_param` | `params` contains a key the client does not recognize |
| `invalid_param` | A known key has the wrong type or an out-of-range value |

Other short reason strings are allowed. Log `experiment_error` once per experiment per install for a given `assignment_version`. If a later fetch returns a new `assignment_version` and those params apply cleanly, the client may log exposure as usual.

If the player is opted out, do not send `experiment_error`.

`experiment_error` is a built-in event. It is accepted even when strict event schema is on. If a schema row exists, its required props still apply.

## Analysis

The dashboard results page defaults to **exposed** players: those with a stored `experiment_exposure`. Intent-to-treat (assigned players) is optional.

Opted-out players are excluded from sample size, metrics, significance tests, and SRM.

Players who logged `experiment_error` are excluded from the exposed-analysis set. The results page shows an error count per variant and flags those excluded players.

Primary Loupe metrics:

| Key | Definition | Test vs control |
| --- | --- | --- |
| `find_rate` | Objects found / objects available on started cases | Welch t-test |
| `hints_used_per_find` | `hint_used` count / finds | Welch t-test |
| `time_to_find` | Mean seconds to find (`payload.seconds`, else case_started → find) | Welch t-test |
| `completion_rate` | Players who fired `case_complete` | Two-proportion z-test |

Each variant reports sample size, metric mean or rate, and a 95% confidence interval. Sample ratio mismatch is a chi-square test of observed counts against variant weights; `p < 0.001` is flagged.

## Errors

| Status | When |
| --- | --- |
| 401 | Missing or invalid API key |
| 422 | `GET /api/v1/experiments` without `player_id` / `install_id` |

On any error the client follows the offline fallback: cache, then control.
