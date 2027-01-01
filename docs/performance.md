# Performance monitoring contract

Godot clients send **periodic summaries**, never per-frame rows. Each `perf_sample` covers one 30–60 second window on one scene or map. Load timings are separate one-shot events.

Auth is the per-game API key (`Authorization: Bearer` or `x-api-key`). Gzip bodies are accepted. Opted-out players are acknowledged and dropped.

Preferred ingest: `POST /api/v1/perf`. The same payloads are also accepted on `POST /api/v1/events` when `name` is `perf_sample` or `load_timing`.

`GET /api/v1/config` includes `endpoints.perf`.

## Device fields

Every sample and timing carries the same device identity used by players/devices:

| Field | Example | Godot source |
| --- | --- | --- |
| `device_model` | `Pixel 8` | `OS.get_model_name()` |
| `os_name` | `Android` | `OS.get_name()` |
| `os_version` | `14` | `OS.get_version()` |
| `device_tier` | `low` \| `mid` \| `high` | client classification |
| `platform` | `android` | export platform |
| `app_version` | `0.5.0` | `ProjectSettings` / version string |
| `content_version` | `c3` | content pack version |
| `renderer` | `mobile` | `RenderingServer.get_current_rendering_method()` |
| `resolution` | `1280x720` | `DisplayServer.window_get_size()` as `WxH` |

## POST /api/v1/perf

```json
{
  "samples": [
    {
      "sample_id": "550e8400-e29b-41d4-a716-446655440000",
      "install_id": "device-123",
      "session_id": "sess-9",
      "timestamp": "2027-01-01T12:00:55Z",
      "map_id": "harbor",
      "window_ms": 45000,
      "fps_avg": 58.2,
      "fps_p5": 47.0,
      "fps_p1": 32.5,
      "frame_ms_p95": 22.4,
      "frame_ms_p99": 31.8,
      "jank_count": 3,
      "mem_static_avg_mb": 412.0,
      "mem_static_peak_mb": 438.5,
      "mem_video_avg_mb": 186.0,
      "mem_video_peak_mb": 201.2,
      "draw_calls_avg": 820,
      "draw_calls_peak": 1104,
      "object_count_avg": 2400,
      "object_count_peak": 2610,
      "battery_pct": 64,
      "battery_state": "discharging",
      "thermal_state": "nominal",
      "device_model": "Pixel 8",
      "os_name": "Android",
      "os_version": "14",
      "device_tier": "mid",
      "platform": "android",
      "app_version": "0.5.0",
      "content_version": "c3",
      "renderer": "mobile",
      "resolution": "1280x720"
    }
  ],
  "load_timings": [
    {
      "timing_id": "550e8400-e29b-41d4-a716-446655440001",
      "install_id": "device-123",
      "session_id": "sess-9",
      "timestamp": "2027-01-01T12:00:10Z",
      "kind": "cold_start",
      "duration_ms": 1840,
      "device_model": "Pixel 8",
      "os_name": "Android",
      "os_version": "14",
      "device_tier": "mid",
      "platform": "android",
      "app_version": "0.5.0",
      "content_version": "c3",
      "renderer": "mobile",
      "resolution": "1280x720"
    }
  ]
}
```

Response matches event ingest: `202` with `accepted`, `duplicates`, `opted_out`, `rejected`, and per-index `results`. Idempotent on `sample_id` / `timing_id` / `event_id`.

### `perf_sample` fields

Required: `sample_id`, `install_id`, `window_ms` (20000–90000), `fps_avg`, `fps_p5`, `fps_p1`, `frame_ms_p95`, `frame_ms_p99`.

`map_id` (or `map` / `scene`) identifies the window. `jank_count` is the number of frames whose duration exceeded **50 ms**.

Memory is megabytes. Send both average and peak for static and video memory.

Battery and thermal fields are optional. Omit them when the OS does not expose them.

### `load_timing` kinds

| `kind` | Meaning | Extra fields |
| --- | --- | --- |
| `cold_start` | Process start → first rendered frame | |
| `first_interactive` | Process start → first input accepted | |
| `map_load` | Scene/map load duration | **`map_id` required** |
| `asset_download` | Content pack or asset fetch | optional `asset_id` |

`duration_ms` is required.

## Godot sampling

Keep a ring of frame times for the current window. Do **not** upload the ring.

```gdscript
# Per frame
var dt_ms := delta * 1000.0
_frame_ms.append(dt_ms)
if dt_ms > 50.0:
    _jank_count += 1

_fps.append(Performance.get_monitor(Performance.TIME_FPS))
_mem_static.append(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0)
_mem_video.append(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)
_draw_calls.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
_objects.append(Performance.get_monitor(Performance.OBJECT_COUNT))
```

Useful `Performance.get_monitor` values:

| Monitor | Use |
| --- | --- |
| `TIME_FPS` | FPS avg / p5 / p1 |
| `TIME_PROCESS` | optional CPU frame slice |
| `TIME_PHYSICS_PROCESS` | optional physics slice |
| `MEMORY_STATIC` | static memory bytes → MB |
| `MEMORY_STATIC_MAX` | process peak static memory |
| `OBJECT_COUNT` | object count |
| `OBJECT_NODE_COUNT` | optional node count |
| `OBJECT_RESOURCE_COUNT` | optional resource count |
| `RENDER_TOTAL_OBJECTS_IN_FRAME` | visible objects |
| `RENDER_TOTAL_PRIMITIVES_IN_FRAME` | optional primitives |
| `RENDER_TOTAL_DRAW_CALLS_IN_FRAME` | draw calls |
| `RENDER_VIDEO_MEM_USED` | video memory bytes → MB |
| `RENDER_TEXTURE_MEM_USED` | optional texture memory |
| `RENDER_BUFFER_MEM_USED` | optional buffer memory |

Frame-time p95/p99 come from the local `_frame_ms` list, not from `TIME_FPS`. Sort the window and pick the 95th and 99th percentiles.

Flush a sample every 30–60 seconds, and when the map/scene changes. Reset the window after each flush.

```gdscript
func _device_fields() -> Dictionary:
    var size := DisplayServer.window_get_size()
    return {
        "device_model": OS.get_model_name(),
        "os_name": OS.get_name(),
        "os_version": OS.get_version(),
        "device_tier": _device_tier(),
        "platform": OS.get_name().to_lower(),
        "app_version": ProjectSettings.get_setting("application/config/version", "0.0.0"),
        "content_version": content_version,
        "renderer": RenderingServer.get_current_rendering_method(),
        "resolution": "%dx%d" % [size.x, size.y],
    }
```

Battery, when available:

```gdscript
OS.get_power_percent_left()  # -1 if unknown
OS.get_power_state()         # POWERSTATE_CHARGING, etc.
```

Map `POWERSTATE_*` to `charging`, `discharging`, `charged`, `unknown`. Thermal state is platform-specific; send `nominal`, `fair`, `serious`, or `critical` when the OS reports it, otherwise omit the field.

Load timings:

```gdscript
# cold_start: Time.get_ticks_msec() at first rendered frame, minus boot ticks
# first_interactive: first accepted input
# map_load: wrap change_scene / map instantiate
# asset_download: HTTPRequest or PCK download elapsed ms
```

Honor analytics opt-out. Do not send performance samples after the player opts out.
