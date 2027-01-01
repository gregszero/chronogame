defmodule Chronogame.Performance do
  @moduledoc """
  Compact client performance ingest and dashboard queries.

  Clients send 30–60s window summaries (`perf_sample`) and load timings, never
  per-frame rows. Raw samples live in Timescale hypertables. Hourly continuous
  aggregates keep dashboard series cheap. Opted-out players are skipped at
  ingest and excluded from every dashboard query.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Players

  @max_batch 100
  @sample_kinds ~w(perf_sample sample)
  @timing_kinds ~w(load_timing timing)
  @timing_names ~w(cold_start first_interactive map_load asset_download)
  @fps_buckets [
    {"<20", 0, 20},
    {"20-30", 20, 30},
    {"30-45", 30, 45},
    {"45-60", 45, 60},
    {"60+", 60, 1000}
  ]
  @load_buckets [
    {"<500ms", 0, 500},
    {"0.5-1s", 500, 1000},
    {"1-2s", 1000, 2000},
    {"2-4s", 2000, 4000},
    {"4s+", 4000, 1_000_000}
  ]

  def ingest_batch(game, payload) when is_map(payload) do
    items = extract_items(payload)
    batch_opt_out = truthy?(payload["analytics_opt_out"] || payload[:analytics_opt_out])

    cond do
      items == [] ->
        {:error, :empty_batch}

      length(items) > @max_batch ->
        {:error, :batch_too_large}

      true ->
        results =
          items
          |> Enum.with_index()
          |> Enum.map(fn {raw, index} ->
            result_entry(index, ingest_one(game, raw, batch_opt_out))
          end)

        {:ok, summarize_results(results)}
    end
  end

  def ingest_one(game, raw, batch_opt_out \\ false) do
    server_now = to_usec(DateTime.utc_now())

    try do
      with {:ok, item} <- normalize_item(raw, server_now) do
        persist_item(game, item, batch_opt_out, server_now)
      end
    rescue
      exception ->
        {:error,
         %{
           event_id: id_from_raw(raw),
           reason: "ingest failed: #{Exception.message(exception)}"
         }}
    end
  end

  def ingest_from_event(game, envelope, batch_opt_out \\ false) do
    payload = stringify(envelope.payload)

    raw =
      payload
      |> Map.merge(%{
        "event_id" => envelope.event_id,
        "sample_id" => envelope.event_id,
        "timing_id" => envelope.event_id,
        "name" => envelope.name,
        "kind" => payload["kind"] || envelope.name,
        "install_id" => envelope.install_id,
        "player_id" => envelope.player_id,
        "session_id" => envelope.session_id,
        "timestamp" => envelope.client_timestamp || envelope.time,
        "app_version" => envelope.app_version || payload["app_version"],
        "content_version" => envelope.content_version || payload["content_version"],
        "platform" => envelope.platform || payload["platform"],
        "device_tier" => envelope.device_tier || payload["device_tier"],
        "device_model" => envelope.device_model || payload["device_model"] || payload["device"],
        "os_name" => envelope.os_name || payload["os_name"] || payload["os"],
        "os_version" => envelope.os_version || payload["os_version"],
        "analytics_opt_out" => envelope.analytics_opt_out
      })

    ingest_one(game, raw, batch_opt_out)
  end

  def dashboard(game_id, opts \\ []) do
    filters = normalize_filters(opts)

    %{
      kpis: kpis(game_id, filters),
      regressions: regressions(game_id, filters),
      maps: map_breakdown(game_id, filters),
      fps_histogram: fps_histogram(game_id, filters),
      load_histogram: load_histogram(game_id, filters),
      tiers: tier_correlation(game_id, filters),
      devices: breakdown(game_id, filters, "device_model"),
      os_versions: breakdown(game_id, filters, "os_version"),
      app_versions: breakdown(game_id, filters, "app_version"),
      hourly_fps: hourly_fps(game_id, filters),
      versions: list_app_versions(game_id, filters),
      filters: filters
    }
  end

  def refresh_aggregates! do
    for view <- ~w(perf_samples_hourly load_timings_hourly) do
      Repo.query!("CALL refresh_continuous_aggregate('#{view}', NULL, NULL)")
    end

    :ok
  end

  def delete_player_rows(game_id, player_id, install_id) do
    delete_hypertable_rows("perf_samples", game_id, player_id, install_id)
    delete_hypertable_rows("load_timings", game_id, player_id, install_id)
    :ok
  end

  defp persist_item(game, item, batch_opt_out, server_now) do
    result =
      Repo.transaction(fn ->
        case claim_id(game.id, item.id, item.record_kind, server_now) do
          {:ok, :claimed} ->
            persist_claimed(game, item, batch_opt_out, server_now)

          {:ok, :duplicate} ->
            {:ok, :duplicate, item.id}

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, {:ok, status, id}} ->
        {:ok, status, id}

      {:ok, other} ->
        other

      {:error, reason} ->
        {:error, %{event_id: item.id, reason: "ingest failed: #{inspect(reason)}"}}
    end
  end

  defp persist_claimed(game, item, batch_opt_out, server_now) do
    player_attrs = %{
      install_id: item.install_id,
      player_id: item.player_id,
      platform: item.platform,
      app_version: item.app_version,
      content_version: item.content_version,
      device_tier: item.device_tier,
      device_model: item.device_model,
      os_name: item.os_name,
      os_version: item.os_version,
      seen_at: item.time
    }

    player_attrs =
      if item.analytics_opt_out || batch_opt_out do
        Map.put(player_attrs, :analytics_opt_out, true)
      else
        player_attrs
      end

    {:ok, player} = Players.upsert_from_event(game.id, player_attrs)
    opted_out? = batch_opt_out or item.analytics_opt_out or (player && player.analytics_opt_out)

    if opted_out? do
      {:ok, :opted_out, item.id}
    else
      player_id = player && player.id

      if item.session_id do
        Players.touch_session(game.id, player_id, item.session_id, %{
          platform: item.platform,
          app_version: item.app_version,
          seen_at: item.time
        })
      end

      insert_row(game, item, player_id, server_now)
      {:ok, :accepted, item.id}
    end
  end

  defp insert_row(game, %{record_kind: "sample"} = item, player_id, server_now) do
    row = %{
      time: item.time,
      game_id: dump_uuid(game.id),
      sample_id: dump_uuid(item.id),
      player_id: dump_uuid(player_id),
      install_id: item.install_id,
      session_id: item.session_id,
      map_id: item.map_id,
      window_ms: item.window_ms,
      fps_avg: item.fps_avg,
      fps_p5: item.fps_p5,
      fps_p1: item.fps_p1,
      frame_ms_p95: item.frame_ms_p95,
      frame_ms_p99: item.frame_ms_p99,
      jank_count: item.jank_count,
      mem_static_avg_mb: item.mem_static_avg_mb,
      mem_static_peak_mb: item.mem_static_peak_mb,
      mem_video_avg_mb: item.mem_video_avg_mb,
      mem_video_peak_mb: item.mem_video_peak_mb,
      draw_calls_avg: item.draw_calls_avg,
      draw_calls_peak: item.draw_calls_peak,
      object_count_avg: item.object_count_avg,
      object_count_peak: item.object_count_peak,
      battery_pct: item.battery_pct,
      battery_state: item.battery_state,
      thermal_state: item.thermal_state,
      device_model: item.device_model,
      os_name: item.os_name,
      os_version: item.os_version,
      device_tier: item.device_tier,
      platform: item.platform,
      app_version: item.app_version,
      content_version: item.content_version,
      renderer: item.renderer,
      resolution: item.resolution,
      server_timestamp: server_now
    }

    {1, _} = Repo.insert_all("perf_samples", [row])
  end

  defp insert_row(game, %{record_kind: "timing"} = item, player_id, server_now) do
    row = %{
      time: item.time,
      game_id: dump_uuid(game.id),
      timing_id: dump_uuid(item.id),
      player_id: dump_uuid(player_id),
      install_id: item.install_id,
      session_id: item.session_id,
      kind: item.kind,
      duration_ms: item.duration_ms,
      map_id: item.map_id,
      asset_id: item.asset_id,
      device_model: item.device_model,
      os_name: item.os_name,
      os_version: item.os_version,
      device_tier: item.device_tier,
      platform: item.platform,
      app_version: item.app_version,
      content_version: item.content_version,
      renderer: item.renderer,
      resolution: item.resolution,
      server_timestamp: server_now
    }

    {1, _} = Repo.insert_all("load_timings", [row])
  end

  defp claim_id(game_id, sample_id, kind, received_at) do
    sql = """
    INSERT INTO ingested_perf_ids (game_id, sample_id, kind, received_at)
    VALUES ($1::uuid, $2::uuid, $3, $4)
    ON CONFLICT (game_id, sample_id) DO NOTHING
    RETURNING sample_id
    """

    case Repo.query(sql, [dump_uuid(game_id), dump_uuid(sample_id), kind, received_at]) do
      {:ok, %{num_rows: 1}} -> {:ok, :claimed}
      {:ok, %{num_rows: 0}} -> {:ok, :duplicate}
      {:error, reason} -> {:error, reason}
    end
  end

  defp normalize_item(raw, server_now) when is_map(raw) do
    raw = stringify(raw)
    payload = stringify(map_or_empty(raw["payload"]))
    raw = Map.merge(payload, raw)
    id = raw["sample_id"] || raw["timing_id"] || raw["event_id"]
    install_id = raw["install_id"] || raw["player_id"]
    record_kind = record_kind(raw)

    cond do
      not valid_uuid?(id) ->
        {:error, %{event_id: id, reason: "invalid sample_id"}}

      is_nil(install_id) or install_id == "" ->
        {:error, %{event_id: id, reason: "missing player_id or install_id"}}

      is_nil(record_kind) ->
        {:error, %{event_id: id, reason: "unknown performance kind"}}

      true ->
        case parse_datetime(raw["timestamp"] || raw["client_timestamp"]) do
          {:error, :invalid_timestamp} ->
            {:error, %{event_id: id, reason: "invalid timestamp"}}

          {:ok, client_ts} ->
            time = choose_time(client_ts, server_now)
            device = device_fields(raw)

            if record_kind == "sample" do
              normalize_sample(raw, id, install_id, time, device)
            else
              normalize_timing(raw, id, install_id, time, device)
            end
        end
    end
  end

  defp normalize_item(_, _), do: {:error, %{reason: "sample must be an object"}}

  defp normalize_sample(raw, id, install_id, time, device) do
    window_ms = parse_window_ms(raw)
    fps_avg = parse_float(raw["fps_avg"])
    fps_p5 = parse_float(raw["fps_p5"])
    fps_p1 = parse_float(raw["fps_p1"])
    frame_ms_p95 = parse_float(raw["frame_ms_p95"] || raw["frame_time_p95"])
    frame_ms_p99 = parse_float(raw["frame_ms_p99"] || raw["frame_time_p99"])

    cond do
      is_nil(window_ms) or window_ms < 20_000 or window_ms > 90_000 ->
        {:error, %{event_id: id, reason: "window_ms must be between 20000 and 90000"}}

      Enum.any?([fps_avg, fps_p5, fps_p1, frame_ms_p95, frame_ms_p99], &is_nil/1) ->
        {:error, %{event_id: id, reason: "missing fps or frame-time summary"}}

      true ->
        {:ok,
         Map.merge(device, %{
           record_kind: "sample",
           id: normalize_uuid(id),
           install_id: to_string(install_id),
           player_id: blank_to_nil(raw["player_id"]),
           session_id: blank_to_nil(raw["session_id"]),
           time: time,
           map_id: blank_to_nil(raw["map_id"] || raw["map"] || raw["scene"]),
           window_ms: window_ms,
           fps_avg: fps_avg,
           fps_p5: fps_p5,
           fps_p1: fps_p1,
           frame_ms_p95: frame_ms_p95,
           frame_ms_p99: frame_ms_p99,
           jank_count: parse_int(raw["jank_count"], 0),
           mem_static_avg_mb:
             parse_float(raw["mem_static_avg_mb"] || raw["memory_static_avg_mb"]),
           mem_static_peak_mb:
             parse_float(raw["mem_static_peak_mb"] || raw["memory_static_peak_mb"]),
           mem_video_avg_mb: parse_float(raw["mem_video_avg_mb"] || raw["memory_video_avg_mb"]),
           mem_video_peak_mb:
             parse_float(raw["mem_video_peak_mb"] || raw["memory_video_peak_mb"]),
           draw_calls_avg: parse_float(raw["draw_calls_avg"] || raw["draw_calls"]),
           draw_calls_peak: parse_int(raw["draw_calls_peak"], nil),
           object_count_avg: parse_float(raw["object_count_avg"] || raw["object_count"]),
           object_count_peak: parse_int(raw["object_count_peak"], nil),
           battery_pct: parse_float(raw["battery_pct"] || raw["battery_level"]),
           battery_state: blank_to_nil(raw["battery_state"]),
           thermal_state: blank_to_nil(raw["thermal_state"]),
           analytics_opt_out: truthy?(raw["analytics_opt_out"])
         })}
    end
  end

  defp normalize_timing(raw, id, install_id, time, device) do
    kind = timing_kind(raw)
    duration_ms = parse_int(raw["duration_ms"] || raw["ms"] || raw["load_ms"], nil)
    map_id = blank_to_nil(raw["map_id"] || raw["map"] || raw["scene"])

    cond do
      kind not in @timing_names ->
        {:error, %{event_id: id, reason: "invalid load_timing kind"}}

      is_nil(duration_ms) or duration_ms < 0 ->
        {:error, %{event_id: id, reason: "missing duration_ms"}}

      kind == "map_load" and is_nil(map_id) ->
        {:error, %{event_id: id, reason: "map_load requires map_id"}}

      true ->
        {:ok,
         Map.merge(device, %{
           record_kind: "timing",
           id: normalize_uuid(id),
           install_id: to_string(install_id),
           player_id: blank_to_nil(raw["player_id"]),
           session_id: blank_to_nil(raw["session_id"]),
           time: time,
           kind: kind,
           duration_ms: duration_ms,
           map_id: map_id,
           asset_id: blank_to_nil(raw["asset_id"] || raw["asset"]),
           analytics_opt_out: truthy?(raw["analytics_opt_out"])
         })}
    end
  end

  defp record_kind(raw) do
    name = raw["name"] || raw["kind"] || raw["type"]

    cond do
      name in @sample_kinds -> "sample"
      name in @timing_kinds -> "timing"
      name in @timing_names -> "timing"
      raw["fps_avg"] || raw["window_ms"] -> "sample"
      raw["duration_ms"] && (raw["kind"] || raw["name"]) -> "timing"
      true -> nil
    end
  end

  defp timing_kind(raw) do
    kind = raw["kind"] || raw["timing"] || raw["name"]
    if kind in @timing_kinds, do: raw["timing"] || raw["load_kind"], else: kind
  end

  defp device_fields(raw) do
    %{
      device_model: blank_to_nil(raw["device_model"] || raw["device"]),
      os_name: blank_to_nil(raw["os_name"] || raw["os"]),
      os_version: blank_to_nil(raw["os_version"]),
      device_tier: blank_to_nil(raw["device_tier"]),
      platform: blank_to_nil(raw["platform"]),
      app_version: blank_to_nil(raw["app_version"]),
      content_version: blank_to_nil(raw["content_version"]),
      renderer: blank_to_nil(raw["renderer"]),
      resolution: blank_to_nil(raw["resolution"])
    }
  end

  defp extract_items(%{"samples" => samples} = payload) when is_list(samples) do
    timings = List.wrap(payload["load_timings"] || payload["timings"] || [])

    Enum.map(samples, &put_default_name(&1, "perf_sample")) ++
      Enum.map(timings, &put_default_name(&1, "load_timing"))
  end

  defp extract_items(%{samples: samples} = payload) when is_list(samples) do
    extract_items(stringify(payload))
  end

  defp extract_items(%{"load_timings" => timings}) when is_list(timings) do
    Enum.map(timings, &put_default_name(&1, "load_timing"))
  end

  defp extract_items(%{"items" => items}) when is_list(items), do: items
  defp extract_items(%{"events" => events}) when is_list(events), do: events
  defp extract_items(item) when is_map(item), do: [item]
  defp extract_items(_), do: []

  defp put_default_name(item, name) when is_map(item) do
    item = stringify(item)
    Map.put_new(item, "name", name)
  end

  defp put_default_name(item, _name), do: item

  defp kpis(game_id, filters) do
    {sample_sql, sample_params} = sample_where(game_id, filters)
    {timing_sql, timing_params} = timing_where(game_id, filters)

    sample_row =
      query_one(
        """
        SELECT
          percentile_cont(0.5) WITHIN GROUP (ORDER BY s.fps_avg) AS median_fps,
          MAX(GREATEST(COALESCE(s.mem_static_peak_mb, 0), COALESCE(s.mem_video_peak_mb, 0))) AS peak_memory_mb,
          COUNT(*)::bigint AS sample_count
        FROM perf_samples s
        LEFT JOIN players p ON p.id = s.player_id
        WHERE #{sample_sql}
        """,
        sample_params
      )

    session_row =
      query_one(
        """
        SELECT
          COUNT(*)::bigint AS sessions,
          COUNT(*) FILTER (WHERE avg_fps < 30)::bigint AS slow_sessions
        FROM (
          SELECT s.session_id, AVG(s.fps_avg) AS avg_fps
          FROM perf_samples s
          LEFT JOIN players p ON p.id = s.player_id
          WHERE #{sample_sql} AND s.session_id IS NOT NULL
          GROUP BY s.session_id
        ) sess
        """,
        sample_params
      )

    cold =
      query_one(
        """
        SELECT percentile_cont(0.95) WITHIN GROUP (ORDER BY t.duration_ms) AS p95
        FROM load_timings t
        LEFT JOIN players p ON p.id = t.player_id
        WHERE #{timing_sql} AND t.kind = 'cold_start'
        """,
        timing_params
      )

    map_load =
      query_one(
        """
        SELECT percentile_cont(0.95) WITHIN GROUP (ORDER BY t.duration_ms) AS p95
        FROM load_timings t
        LEFT JOIN players p ON p.id = t.player_id
        WHERE #{timing_sql} AND t.kind = 'map_load'
        """,
        timing_params
      )

    sessions = to_int(session_row["sessions"])
    slow = to_int(session_row["slow_sessions"])

    %{
      median_fps: round_or_nil(sample_row["median_fps"], 1),
      pct_sessions_below_30:
        if(sessions > 0, do: Float.round(slow / sessions * 100, 1), else: 0.0),
      p95_cold_start_ms: round_or_nil(cold["p95"], 0),
      p95_map_load_ms: round_or_nil(map_load["p95"], 0),
      peak_memory_mb: round_or_nil(sample_row["peak_memory_mb"], 1),
      sample_count: to_int(sample_row["sample_count"]),
      session_count: sessions
    }
  end

  defp regressions(game_id, filters) do
    versions = list_app_versions(game_id, %{filters | app_version: nil})

    current = filters.app_version || List.first(versions)
    previous = previous_version(versions, current)

    if is_nil(current) or is_nil(previous) do
      %{current: current, previous: previous, flags: []}
    else
      current_kpis = kpis(game_id, %{filters | app_version: current})
      previous_kpis = kpis(game_id, %{filters | app_version: previous})

      flags =
        [
          regression_flag(
            "median_fps",
            "Median FPS",
            previous_kpis.median_fps,
            current_kpis.median_fps,
            :higher_better,
            3.0,
            0.05
          ),
          regression_flag(
            "pct_sessions_below_30",
            "Sessions below 30 FPS",
            previous_kpis.pct_sessions_below_30,
            current_kpis.pct_sessions_below_30,
            :lower_better,
            5.0,
            0.0
          ),
          regression_flag(
            "p95_cold_start_ms",
            "p95 cold start",
            previous_kpis.p95_cold_start_ms,
            current_kpis.p95_cold_start_ms,
            :lower_better,
            150.0,
            0.10
          ),
          regression_flag(
            "p95_map_load_ms",
            "p95 map load",
            previous_kpis.p95_map_load_ms,
            current_kpis.p95_map_load_ms,
            :lower_better,
            100.0,
            0.10
          ),
          regression_flag(
            "peak_memory_mb",
            "Peak memory",
            previous_kpis.peak_memory_mb,
            current_kpis.peak_memory_mb,
            :lower_better,
            16.0,
            0.10
          )
        ]
        |> Enum.reject(&is_nil/1)

      %{
        current: current,
        previous: previous,
        current_kpis: current_kpis,
        previous_kpis: previous_kpis,
        flags: flags
      }
    end
  end

  defp regression_flag(_id, _label, prev, curr, _dir, _abs, _rel)
       when is_nil(prev) or is_nil(curr),
       do: nil

  defp regression_flag(id, label, prev, curr, direction, abs_delta, rel_delta) do
    delta = curr - prev
    rel = if prev == 0, do: 0.0, else: delta / abs(prev)

    degraded? =
      case direction do
        :higher_better -> delta <= -abs_delta or rel <= -rel_delta
        :lower_better -> delta >= abs_delta or (rel_delta > 0 and rel >= rel_delta)
      end

    %{
      id: id,
      label: label,
      previous: prev,
      current: curr,
      delta: Float.round(delta * 1.0, 2),
      degraded?: degraded?
    }
  end

  defp map_breakdown(game_id, filters) do
    {sample_sql, sample_params} = sample_where(game_id, filters)
    {timing_sql, timing_params} = timing_where(game_id, filters)

    fps_rows =
      query_all(
        """
        SELECT
          COALESCE(s.map_id, '(unknown)') AS map_id,
          percentile_cont(0.5) WITHIN GROUP (ORDER BY s.fps_avg) AS median_fps,
          AVG(s.jank_count) AS avg_jank,
          MAX(GREATEST(COALESCE(s.mem_static_peak_mb, 0), COALESCE(s.mem_video_peak_mb, 0))) AS peak_memory_mb,
          COUNT(*)::bigint AS samples
        FROM perf_samples s
        LEFT JOIN players p ON p.id = s.player_id
        WHERE #{sample_sql}
        GROUP BY 1
        """,
        sample_params
      )

    load_rows =
      query_all(
        """
        SELECT
          COALESCE(t.map_id, '(unknown)') AS map_id,
          percentile_cont(0.95) WITHIN GROUP (ORDER BY t.duration_ms) AS p95_load_ms,
          COUNT(*)::bigint AS loads
        FROM load_timings t
        LEFT JOIN players p ON p.id = t.player_id
        WHERE #{timing_sql} AND t.kind = 'map_load'
        GROUP BY 1
        """,
        timing_params
      )

    fps = Map.new(fps_rows, fn row -> {row["map_id"], row} end)
    loads = Map.new(load_rows, fn row -> {row["map_id"], row} end)

    (Map.keys(fps) ++ Map.keys(loads))
    |> Enum.uniq()
    |> Enum.map(fn map_id ->
      row = Map.get(fps, map_id, %{})
      load = Map.get(loads, map_id, %{})

      %{
        map_id: map_id,
        median_fps: round_or_nil(row["median_fps"], 1),
        avg_jank: round_or_nil(row["avg_jank"], 1),
        peak_memory_mb: round_or_nil(row["peak_memory_mb"], 1),
        samples: to_int(row["samples"]),
        p95_load_ms: round_or_nil(load["p95_load_ms"], 0),
        loads: to_int(load["loads"])
      }
    end)
    |> Enum.sort_by(fn row -> {-(row.p95_load_ms || 0), row.median_fps || 999} end)
  end

  defp fps_histogram(game_id, filters) do
    {sql, params} = sample_where(game_id, filters)

    rows =
      query_all(
        """
        SELECT s.fps_avg
        FROM perf_samples s
        LEFT JOIN players p ON p.id = s.player_id
        WHERE #{sql}
        """,
        params
      )

    bucketize(Enum.map(rows, & &1["fps_avg"]), @fps_buckets)
  end

  defp load_histogram(game_id, filters) do
    {sql, params} = timing_where(game_id, filters)

    rows =
      query_all(
        """
        SELECT t.duration_ms
        FROM load_timings t
        LEFT JOIN players p ON p.id = t.player_id
        WHERE #{sql} AND t.kind = 'map_load'
        """,
        params
      )

    bucketize(Enum.map(rows, & &1["duration_ms"]), @load_buckets)
  end

  defp bucketize(values, buckets) do
    counts =
      Enum.reduce(values, %{}, fn value, acc ->
        label = bucket_label(value, buckets)
        Map.update(acc, label, 1, &(&1 + 1))
      end)

    Enum.map(buckets, fn {label, _, _} ->
      %{label: label, count: Map.get(counts, label, 0)}
    end)
  end

  defp bucket_label(nil, [{label, _, _} | _]), do: label

  defp bucket_label(value, buckets) do
    value = to_float(value) || 0.0

    Enum.find_value(buckets, fn {label, min, max} ->
      if value >= min and value < max, do: label
    end) || elem(List.last(buckets), 0)
  end

  defp tier_correlation(game_id, filters) do
    {sql, params} = sample_where(game_id, filters)
    {timing_sql, timing_params} = timing_where(game_id, filters)

    fps_rows =
      query_all(
        """
        SELECT
          COALESCE(s.device_tier, '(unknown)') AS device_tier,
          percentile_cont(0.5) WITHIN GROUP (ORDER BY s.fps_avg) AS median_fps,
          AVG(s.fps_p1) AS avg_fps_p1,
          MAX(GREATEST(COALESCE(s.mem_static_peak_mb, 0), COALESCE(s.mem_video_peak_mb, 0))) AS peak_memory_mb,
          COUNT(*)::bigint AS samples
        FROM perf_samples s
        LEFT JOIN players p ON p.id = s.player_id
        WHERE #{sql}
        GROUP BY 1
        """,
        params
      )

    load_rows =
      query_all(
        """
        SELECT
          COALESCE(t.device_tier, '(unknown)') AS device_tier,
          percentile_cont(0.95) WITHIN GROUP (ORDER BY t.duration_ms) AS p95_map_load_ms
        FROM load_timings t
        LEFT JOIN players p ON p.id = t.player_id
        WHERE #{timing_sql} AND t.kind = 'map_load'
        GROUP BY 1
        """,
        timing_params
      )

    loads = Map.new(load_rows, fn row -> {row["device_tier"], row} end)

    fps_rows
    |> Enum.map(fn row ->
      %{
        device_tier: row["device_tier"],
        median_fps: round_or_nil(row["median_fps"], 1),
        avg_fps_p1: round_or_nil(row["avg_fps_p1"], 1),
        peak_memory_mb: round_or_nil(row["peak_memory_mb"], 1),
        p95_map_load_ms: round_or_nil(get_in(loads, [row["device_tier"], "p95_map_load_ms"]), 0),
        samples: to_int(row["samples"])
      }
    end)
    |> Enum.sort_by(&tier_rank(&1.device_tier))
  end

  defp breakdown(game_id, filters, column)
       when column in ["device_model", "os_version", "app_version"] do
    {sql, params} = sample_where(game_id, filters)

    query_all(
      """
      SELECT
        COALESCE(s.#{column}, '(unknown)') AS key,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY s.fps_avg) AS median_fps,
        MAX(GREATEST(COALESCE(s.mem_static_peak_mb, 0), COALESCE(s.mem_video_peak_mb, 0))) AS peak_memory_mb,
        COUNT(*)::bigint AS samples
      FROM perf_samples s
      LEFT JOIN players p ON p.id = s.player_id
      WHERE #{sql}
      GROUP BY 1
      ORDER BY samples DESC, key ASC
      LIMIT 20
      """,
      params
    )
    |> Enum.map(fn row ->
      %{
        key: row["key"],
        median_fps: round_or_nil(row["median_fps"], 1),
        peak_memory_mb: round_or_nil(row["peak_memory_mb"], 1),
        samples: to_int(row["samples"])
      }
    end)
  end

  defp hourly_fps(game_id, filters) do
    opted_out? = opted_out_players?(game_id)

    if (opted_out? or filters.app_version) || filters.device_tier || filters.map_id do
      hourly_fps_raw(game_id, filters)
    else
      hourly_fps_cagg(game_id, filters)
    end
  end

  defp hourly_fps_cagg(game_id, filters) do
    rows =
      query_all(
        """
        SELECT
          bucket,
          CASE WHEN SUM(sample_count) = 0 THEN NULL
               ELSE SUM(fps_avg_sum) / SUM(sample_count)
          END AS fps
        FROM perf_samples_hourly
        WHERE game_id = $1::uuid AND bucket >= $2
        GROUP BY bucket
        ORDER BY bucket
        """,
        [dump_uuid(game_id), filters.since]
      )

    if rows == [] do
      hourly_fps_raw(game_id, filters)
    else
      Enum.map(rows, fn row ->
        %{bucket: row["bucket"], count: round_or_nil(row["fps"], 1) || 0}
      end)
    end
  end

  defp hourly_fps_raw(game_id, filters) do
    {sql, params} = sample_where(game_id, filters)

    query_all(
      """
      SELECT
        time_bucket(INTERVAL '1 hour', s.time) AS bucket,
        AVG(s.fps_avg) AS fps
      FROM perf_samples s
      LEFT JOIN players p ON p.id = s.player_id
      WHERE #{sql}
      GROUP BY 1
      ORDER BY 1
      """,
      params
    )
    |> Enum.map(fn row ->
      %{bucket: row["bucket"], count: round_or_nil(row["fps"], 1) || 0}
    end)
  end

  defp list_app_versions(game_id, filters) do
    {sql, params} = sample_where(game_id, %{filters | app_version: nil})

    query_all(
      """
      SELECT s.app_version, MAX(s.time) AS last_seen
      FROM perf_samples s
      LEFT JOIN players p ON p.id = s.player_id
      WHERE #{sql} AND s.app_version IS NOT NULL
      GROUP BY s.app_version
      """,
      params
    )
    |> Enum.map(& &1["app_version"])
    |> Enum.sort_by(&version_sort_key/1, :desc)
  end

  defp version_sort_key(version) when is_binary(version) do
    parts =
      version
      |> String.split(~r/[^0-9]+/, trim: true)
      |> Enum.map(fn part ->
        case Integer.parse(part) do
          {n, _} -> n
          :error -> 0
        end
      end)

    {parts, version}
  end

  defp version_sort_key(_), do: {[], ""}

  defp previous_version(versions, current) do
    versions
    |> Enum.drop_while(&(&1 != current))
    |> Enum.drop(1)
    |> List.first()
  end

  defp opted_out_players?(game_id) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT COUNT(*) FROM players WHERE game_id = $1::uuid AND analytics_opt_out = TRUE",
        [dump_uuid(game_id)]
      )

    count > 0
  end

  defp sample_where(game_id, filters) do
    {clauses, params} = base_where("s", game_id, filters)
    {Enum.join(clauses, " AND "), params}
  end

  defp timing_where(game_id, filters) do
    {clauses, params} = base_where("t", game_id, filters)
    {Enum.join(clauses, " AND "), params}
  end

  defp base_where(alias_name, game_id, filters) do
    clauses = [
      "#{alias_name}.game_id = $1::uuid",
      "#{alias_name}.time >= $2",
      "(p.id IS NULL OR p.analytics_opt_out = FALSE)"
    ]

    params = [dump_uuid(game_id), filters.since]

    {clauses, params} =
      Enum.reduce(
        [
          {"app_version", filters.app_version},
          {"device_tier", filters.device_tier},
          {"map_id", filters.map_id}
        ],
        {clauses, params},
        fn
          {_col, value}, acc when value in [nil, ""] ->
            acc

          {col, value}, {clauses, params} ->
            idx = length(params) + 1
            {clauses ++ ["#{alias_name}.#{col} = $#{idx}"], params ++ [value]}
        end
      )

    {clauses, params}
  end

  defp parse_window_ms(raw) do
    cond do
      ms = parse_int(raw["window_ms"], nil) -> ms
      seconds = parse_int(raw["window_seconds"], nil) -> seconds * 1000
      true -> nil
    end
  end

  defp normalize_filters(opts) do
    hours = Keyword.get(opts, :hours, 24 * 7)

    %{
      hours: hours,
      since: DateTime.add(DateTime.utc_now(), -hours, :hour),
      app_version: blank_to_nil(Keyword.get(opts, :app_version)),
      device_tier: blank_to_nil(Keyword.get(opts, :device_tier)),
      map_id: blank_to_nil(Keyword.get(opts, :map_id))
    }
  end

  defp delete_hypertable_rows(table, game_id, player_id, install_id) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT DISTINCT time_bucket(INTERVAL '1 day', time) AS bucket
        FROM #{table}
        WHERE game_id = $1::uuid AND (player_id = $2::uuid OR install_id = $3)
        ORDER BY bucket
        """,
        [dump_uuid(game_id), dump_uuid(player_id), install_id]
      )

    Enum.each(rows, fn [bucket] ->
      Repo.query!(
        """
        DELETE FROM #{table}
        WHERE game_id = $1::uuid
          AND (player_id = $2::uuid OR install_id = $3)
          AND time >= $4
          AND time < $4 + INTERVAL '1 day'
        """,
        [dump_uuid(game_id), dump_uuid(player_id), install_id, bucket]
      )
    end)
  end

  defp query_one(sql, params) do
    %{columns: columns, rows: rows} = Repo.query!(sql, params)

    case rows do
      [row] -> columns |> Enum.zip(row) |> Map.new()
      _ -> %{}
    end
  end

  defp query_all(sql, params) do
    %{columns: columns, rows: rows} = Repo.query!(sql, params)
    Enum.map(rows, fn row -> columns |> Enum.zip(row) |> Map.new() end)
  end

  defp summarize_results(results) do
    %{
      accepted: Enum.count(results, &(&1.status == "accepted")),
      duplicates: Enum.count(results, &(&1.status == "duplicate")),
      opted_out: Enum.count(results, &(&1.status == "opted_out")),
      rejected: Enum.count(results, &(&1.status == "rejected")),
      errors:
        results
        |> Enum.filter(&(&1.status == "rejected"))
        |> Enum.map(fn result ->
          %{event_id: result.event_id, reason: result.reason, index: result.index}
        end),
      results: results
    }
  end

  defp result_entry(index, {:ok, status, event_id}) do
    %{index: index, event_id: event_id, status: Atom.to_string(status)}
  end

  defp result_entry(index, {:error, reason}) when is_map(reason) do
    %{
      index: index,
      event_id: reason[:event_id] || reason["event_id"],
      status: "rejected",
      reason: reason[:reason] || reason["reason"] || "invalid sample"
    }
  end

  defp result_entry(index, {:error, reason}) do
    %{index: index, event_id: nil, status: "rejected", reason: inspect(reason)}
  end

  defp stringify(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify(_), do: %{}

  defp valid_uuid?(value) when is_binary(value), do: match?({:ok, _}, Ecto.UUID.cast(value))
  defp valid_uuid?(_), do: false

  defp normalize_uuid(value) do
    {:ok, uuid} = Ecto.UUID.cast(value)
    uuid
  end

  defp parse_datetime(nil), do: {:ok, nil}
  defp parse_datetime(""), do: {:error, :invalid_timestamp}
  defp parse_datetime(%DateTime{} = dt), do: {:ok, to_usec(dt)}

  defp parse_datetime(value) when is_integer(value) do
    {:ok, value |> DateTime.from_unix!() |> to_usec()}
  rescue
    _ -> {:error, :invalid_timestamp}
  end

  defp parse_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(String.trim(value)) do
      {:ok, dt, _offset} -> {:ok, to_usec(dt)}
      _ -> {:error, :invalid_timestamp}
    end
  end

  defp parse_datetime(_), do: {:error, :invalid_timestamp}

  defp to_usec(%DateTime{microsecond: {usec, _}} = dt), do: %{dt | microsecond: {usec, 6}}

  defp choose_time(nil, server_now), do: server_now

  defp choose_time(client_ts, server_now) do
    skew = abs(DateTime.diff(server_now, client_ts, :second))
    if skew <= 7 * 24 * 3600, do: client_ts, else: server_now
  end

  defp parse_int(nil, default), do: default
  defp parse_int(value, _default) when is_integer(value), do: value
  defp parse_int(value, _default) when is_float(value), do: trunc(value)

  defp parse_int(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> default
    end
  end

  defp parse_int(_, default), do: default

  defp parse_float(nil), do: nil
  defp parse_float(value) when is_float(value), do: value
  defp parse_float(value) when is_integer(value), do: value * 1.0

  defp parse_float(value) when is_binary(value) do
    case Float.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp parse_float(_), do: nil

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: to_string(value)

  defp map_or_empty(value) when is_map(value), do: value
  defp map_or_empty(_), do: %{}

  defp truthy?(value) when value in [true, "true", "1", 1], do: true
  defp truthy?(_), do: false

  defp dump_uuid(nil), do: nil

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end

  defp to_int(nil), do: 0
  defp to_int(%Decimal{} = value), do: Decimal.to_integer(value)
  defp to_int(value) when is_integer(value), do: value
  defp to_int(value) when is_float(value), do: trunc(value)
  defp to_int(_), do: 0

  defp to_float(nil), do: nil
  defp to_float(%Decimal{} = value), do: Decimal.to_float(value)
  defp to_float(value) when is_float(value), do: value
  defp to_float(value) when is_integer(value), do: value * 1.0
  defp to_float(_), do: nil

  defp round_or_nil(nil, _), do: nil
  defp round_or_nil(%Decimal{} = value, 0), do: value |> Decimal.round(0) |> Decimal.to_integer()

  defp round_or_nil(%Decimal{} = value, digits),
    do: value |> Decimal.to_float() |> Float.round(digits)

  defp round_or_nil(value, 0) when is_float(value), do: round(value)
  defp round_or_nil(value, digits) when is_float(value), do: Float.round(value, digits)
  defp round_or_nil(value, _) when is_integer(value), do: value
  defp round_or_nil(_, _), do: nil

  defp id_from_raw(raw) when is_map(raw) do
    raw["sample_id"] || raw[:sample_id] || raw["timing_id"] || raw[:timing_id] || raw["event_id"] ||
      raw[:event_id]
  end

  defp id_from_raw(_), do: nil

  defp tier_rank("low"), do: 0
  defp tier_rank("mid"), do: 1
  defp tier_rank("high"), do: 2
  defp tier_rank(_), do: 3
end
