# Feedback client contract

Godot (and other) clients POST player feedback to `/api/v1/feedback` with the per-game API key.

Feedback is stored even when the player has opted out of analytics. Analytics events and replays are not shown for opted-out players. Privacy deletion removes the player's feedback rows and screenshot files.

## Optional screenshot

```bash
curl -X POST http://localhost:4000/api/v1/feedback/uploads \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"filename":"shot.png","content_type":"image/png"}'
```

PUT the file to the returned URL, then send `screenshot_key` with the feedback body.

## Submit feedback

```bash
curl -X POST http://localhost:4000/api/v1/feedback \
  -H "Authorization: Bearer $LOUPE_API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "install_id": "device-123",
    "kind": "bug",
    "rating": 2,
    "text": "Camera hitch after rotating",
    "app_version": "0.5.0",
    "build": "42",
    "platform": "android",
    "screenshot_key": "feedback/loupe/....png",
    "map_id": "harbor",
    "session_id": "sess-9",
    "attempt_id": "att-1",
    "severity": "high",
    "steps": "Open harbor, pinch to zoom, rotate",
    "expected": "Camera stays smooth",
    "actual": "Frame hitch then freeze",
    "context": {"map": "harbor", "camera": "iso"}
  }'
```

### Fields

| Field | Required | Notes |
| --- | --- | --- |
| `install_id` | recommended | Also accepted as `player_id`. |
| `kind` | no | `feedback` (default), `bug`, `idea`, or `rating`. Unknown values fall back to `feedback`. If `kind` is omitted and the payload has a rating with no text, the server stores `rating`. |
| `rating` | no | Integer 1–5. |
| `text` | no | Also accepted as `body` or `message`. Max 8000 characters. |
| `app_version` | no | |
| `build` | no | Also accepted as `build_version`. |
| `platform` | no | Used for dashboard filters. Falls back to `context.platform`. |
| `screenshot_key` | no | Key returned by the upload endpoint. |
| `map_id` | no | If omitted, copied from `context.map_id`, `context.map`, or `context.level`. |
| `session_id` | no | Also accepted as `session`, or from `context`. Links the inbox entry to the session page and replay. |
| `attempt_id` | no | Also accepted as `attempt`, or from `context`. The detail page lists events for that attempt. |
| `severity` | no | Bugs: `low`, `medium`, `high`, `critical`. Also read from `context.severity`. |
| `steps` | no | Bug reproduction steps. Also read from `context.steps`. |
| `expected` | no | Expected behavior. Alias: `expected_behavior`. Also read from `context`. |
| `actual` | no | Actual behavior. Alias: `actual_behavior`. Also read from `context`. |
| `context` | no | Free-form map of extra client state. |

The response is HTTP 201:

```json
{
  "id": "…",
  "rating": 2,
  "map_id": "harbor",
  "kind": "bug",
  "session_id": "sess-9",
  "attempt_id": "att-1"
}
```

Send `session_id` whenever a session is active so the dashboard can open the replay a few seconds before the submission. Send `attempt_id` during a case or match so designers can jump to that attempt's events.
