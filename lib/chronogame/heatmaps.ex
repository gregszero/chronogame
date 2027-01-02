defmodule Chronogame.Heatmaps do
  @moduledoc """
  Per-map spatial heatmaps built from replay frames and Loupe events.

  Points are extracted at ingest so dashboard queries never scan raw replay
  JSON. Aggregation bins world coordinates into a fixed grid using map bounds.
  Opted-out and deleted players are excluded at query time.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Maps
  alias Chronogame.Maps.GameMap
  alias Chronogame.Players.Session
  alias Chronogame.Repo

  @kinds ~w(tap hint found stuck)
  @grid_long_side 64
  @repeat_tap_radius 1.4
  @repeat_tap_min 4
  @repeat_tap_window_ms 12_000
  @focus_dwell_ms 8_000
  @focus_radius 2.2

  def kinds, do: @kinds

  def ingest_replay_chunk(game, player, attrs, frames) when is_list(frames) do
    map = attrs[:map] || attrs["map"]

    if is_binary(map) and map != "" do
      platform = platform_for(game.id, player, attrs[:session_id] || attrs["session_id"])
      started_at = attrs[:started_at] || attrs["started_at"] || DateTime.utc_now()
      bounds = attrs[:bounds] || attrs["bounds"] || %{}

      points =
        frames
        |> extract_replay_points(game.id, map, bounds)
        |> Enum.map(fn point ->
          t = point.t || 0

          %{
            time: DateTime.add(started_at, t, :millisecond) |> to_usec(),
            game_id: dump_uuid(game.id),
            player_id: dump_uuid(player && player.id),
            install_id:
              (player && player.install_id) || attrs[:install_id] || attrs["install_id"],
            session_id: attrs[:session_id] || attrs["session_id"],
            map: map,
            map_version: attrs[:map_version] || attrs["map_version"],
            platform: platform,
            kind: point.kind,
            x: point.x,
            y: point.y,
            weight: point.weight,
            obj: point.obj,
            source: "replay"
          }
        end)

      insert_points(points)
    else
      :ok
    end
  end

  def ingest_replay_chunk(_, _, _, _), do: :ok

  def ingest_event(game, player, envelope) when is_map(envelope) do
    name = envelope[:name] || envelope["name"]
    payload = stringify(envelope[:payload] || envelope["payload"] || %{})
    map = payload["map"]

    if is_binary(map) and map != "" do
      points = event_points(game.id, map, name, payload)

      rows =
        Enum.map(points, fn point ->
          %{
            time: to_usec(envelope[:time] || envelope["time"] || DateTime.utc_now()),
            game_id: dump_uuid(game.id),
            player_id: dump_uuid(player && player.id),
            install_id: envelope[:install_id] || envelope["install_id"],
            session_id: envelope[:session_id] || envelope["session_id"],
            map: map,
            map_version: envelope[:content_version] || envelope["content_version"],
            platform: envelope[:platform] || envelope["platform"] || (player && player.platform),
            kind: point.kind,
            x: point.x,
            y: point.y,
            weight: point.weight,
            obj: point.obj,
            source: "event"
          }
        end)

      insert_points(rows)
    else
      :ok
    end
  end

  def ingest_event(_, _, _), do: :ok

  def delete_player_points(game_id, player_id, install_id) do
    Repo.query!(
      """
      DELETE FROM heatmap_points
      WHERE game_id = $1::uuid
        AND (player_id = $2::uuid OR install_id = $3)
      """,
      [dump_uuid(game_id), dump_uuid(player_id), install_id]
    )

    :ok
  end

  def refresh_aggregates! do
    Repo.query!("CALL refresh_continuous_aggregate('heatmap_points_daily', NULL, NULL)")
    :ok
  end

  def rollup_anonymized!(cutoff) do
    cutoff = to_usec(cutoff)

    Repo.query!(
      """
      INSERT INTO heatmap_grid_daily (
        id, day, game_id, map, map_version, platform, kind, qx, qy, weight, point_count
      )
      SELECT
        gen_random_uuid(),
        (h.time AT TIME ZONE 'UTC')::date,
        h.game_id,
        h.map,
        COALESCE(h.map_version, ''),
        COALESCE(h.platform, ''),
        h.kind,
        floor(h.x * 4)::integer,
        floor(h.y * 4)::integer,
        SUM(h.weight)::double precision,
        COUNT(*)::bigint
      FROM heatmap_points h
      LEFT JOIN players p
        ON p.game_id = h.game_id
       AND (p.id = h.player_id OR (h.player_id IS NULL AND p.install_id = h.install_id))
      WHERE h.time < $1
        AND (p.id IS NULL OR (COALESCE(p.analytics_opt_out, FALSE) = FALSE AND p.anonymized_at IS NULL))
      GROUP BY 2, 3, 4, 5, 6, 7, 8, 9
      ON CONFLICT (game_id, day, map, map_version, platform, kind, qx, qy)
      DO UPDATE SET
        weight = EXCLUDED.weight,
        point_count = EXCLUDED.point_count
      """,
      [cutoff]
    )

    :ok
  end

  def list_object_positions(game_id, map) when is_binary(map) and map != "" do
    Repo.all(
      from o in "map_object_positions",
        where: o.game_id == type(^game_id, Ecto.UUID) and o.map == ^map,
        select: %{obj: o.obj, x: o.x, y: o.y}
    )
  end

  def list_object_positions(_, _), do: []

  def list_map_ids(game_id) do
    uploaded = Enum.map(Maps.list_maps(game_id), & &1.map_id)

    from_points =
      Repo.all(
        from h in "heatmap_points",
          where: h.game_id == type(^game_id, Ecto.UUID) and not is_nil(h.map),
          distinct: true,
          select: h.map
      )

    from_replays =
      Repo.query!(
        "SELECT DISTINCT map FROM replay_chunks WHERE game_id = $1::uuid AND map IS NOT NULL AND map <> ''",
        [dump_uuid(game_id)]
      )
      |> Map.get(:rows)
      |> Enum.map(&hd/1)

    from_events =
      Repo.query!(
        """
        SELECT DISTINCT payload->>'map'
        FROM events
        WHERE game_id = $1::uuid
          AND payload->>'map' IS NOT NULL
          AND payload->>'map' <> ''
        """,
        [dump_uuid(game_id)]
      )
      |> Map.get(:rows)
      |> Enum.map(&hd/1)

    (uploaded ++ from_points ++ from_replays ++ from_events)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  def map_versions(game_id, map_id) do
    uploaded =
      Repo.all(
        from m in GameMap,
          where: m.game_id == ^game_id and m.map_id == ^map_id,
          select: m.version
      )

    from_points =
      Repo.all(
        from h in "heatmap_points",
          where:
            h.game_id == type(^game_id, Ecto.UUID) and h.map == ^map_id and
              not is_nil(h.map_version),
          distinct: true,
          select: h.map_version
      )

    (uploaded ++ from_points)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
    |> Enum.sort()
  end

  def platforms(game_id, map_id) do
    Repo.all(
      from h in "heatmap_points",
        where:
          h.game_id == type(^game_id, Ecto.UUID) and h.map == ^map_id and not is_nil(h.platform),
        distinct: true,
        select: h.platform
    )
    |> Enum.sort()
  end

  def bounds_for(game_id, map_id, version) do
    map = Maps.map_for_replay(game_id, map_id, version)

    cond do
      map ->
        %{min_x: map.min_x, min_y: map.min_y, max_x: map.max_x, max_y: map.max_y}

      true ->
        replay_bounds(game_id, map_id, version) || point_bounds(game_id, map_id) ||
          %{min_x: 0.0, min_y: 0.0, max_x: 1.0, max_y: 1.0}
    end
  end

  def aggregate(game_id, map_id, opts \\ []) do
    version = blank_to_nil(Keyword.get(opts, :map_version))
    platform = blank_to_nil(Keyword.get(opts, :platform))
    kinds = Keyword.get(opts, :kinds, @kinds) |> Enum.filter(&(&1 in @kinds))
    kinds = if kinds == [], do: @kinds, else: kinds
    {from, to} = time_range(opts)
    bounds = Keyword.get(opts, :bounds) || bounds_for(game_id, map_id, version)
    {cols, rows} = grid_size(bounds)

    cells =
      query_aggregate_cells(
        game_id,
        map_id,
        from,
        to,
        version,
        platform,
        kinds,
        bounds,
        cols,
        rows
      )

    totals =
      Enum.reduce(cells, %{}, fn cell, acc ->
        Map.update(acc, cell.kind, cell.count, &(&1 + cell.count))
      end)

    %{
      bounds: bounds,
      cols: cols,
      rows: rows,
      cells: cells,
      totals: totals,
      max_weight: cells |> Enum.map(& &1.weight) |> Enum.max(fn -> 0.0 end),
      from: from,
      to: to
    }
  end

  def world_to_pixel(x, y, bounds, width, height) do
    px = (x - bounds.min_x) / max(bounds.max_x - bounds.min_x, 0.0001) * width
    py = (y - bounds.min_y) / max(bounds.max_y - bounds.min_y, 0.0001) * height
    {px, py}
  end

  def extract_replay_points(frames, game_id \\ nil, map \\ nil, _bounds \\ %{}) do
    frames =
      frames
      |> Enum.map(&stringify/1)
      |> Enum.sort_by(&parse_int(&1["t"], 0))

    spatial = Enum.flat_map(frames, &frame_point(game_id, map, &1))
    stuck = stuck_points(frames)
    spatial ++ stuck
  end

  defp frame_point(game_id, map, %{"k" => "tap"} = frame) do
    result = frame["r"] || "none"

    if result == "ui" do
      []
    else
      case coords(frame) do
        {x, y} ->
          obj = blank_to_nil(frame["obj"])
          remember_object(game_id, map, obj, x, y)
          [%{kind: "tap", x: x, y: y, weight: 1.0, obj: obj, t: parse_int(frame["t"], 0)}]

        nil ->
          []
      end
    end
  end

  defp frame_point(game_id, map, %{"k" => "hint"} = frame) do
    obj = blank_to_nil(frame["target"] || frame["obj"])

    case coords(frame) || lookup_object(game_id, map, obj) do
      {x, y} ->
        remember_object(game_id, map, obj, x, y)
        [%{kind: "hint", x: x, y: y, weight: 1.0, obj: obj, t: parse_int(frame["t"], 0)}]

      nil ->
        []
    end
  end

  defp frame_point(game_id, map, %{"k" => "found"} = frame) do
    obj = blank_to_nil(frame["obj"])

    case coords(frame) || lookup_object(game_id, map, obj) do
      {x, y} ->
        remember_object(game_id, map, obj, x, y)
        [%{kind: "found", x: x, y: y, weight: 1.0, obj: obj, t: parse_int(frame["t"], 0)}]

      nil ->
        []
    end
  end

  defp frame_point(_, _, _), do: []

  defp stuck_points(frames) do
    repeat_tap_stuck(frames) ++ focus_dwell_stuck(frames)
  end

  defp repeat_tap_stuck(frames) do
    taps =
      frames
      |> Enum.filter(fn frame ->
        frame["k"] == "tap" and (frame["r"] || "none") in ["wrong", "none"]
      end)
      |> Enum.flat_map(fn frame ->
        case coords(frame) do
          {x, y} -> [%{x: x, y: y, t: parse_int(frame["t"], 0)}]
          nil -> []
        end
      end)

    taps
    |> cluster_taps()
    |> Enum.filter(&(length(&1) >= @repeat_tap_min))
    |> Enum.map(fn cluster ->
      {sx, sy} =
        Enum.reduce(cluster, {0.0, 0.0}, fn tap, {ax, ay} -> {ax + tap.x, ay + tap.y} end)

      n = length(cluster)

      %{
        kind: "stuck",
        x: sx / n,
        y: sy / n,
        weight: n * 1.0,
        obj: nil,
        t: cluster |> Enum.map(& &1.t) |> Enum.min()
      }
    end)
  end

  defp cluster_taps(taps) do
    Enum.reduce(taps, [], fn tap, clusters ->
      case Enum.find_index(clusters, &tap_fits_cluster?(tap, &1)) do
        nil -> clusters ++ [[tap]]
        idx -> List.update_at(clusters, idx, &(&1 ++ [tap]))
      end
    end)
  end

  defp tap_fits_cluster?(tap, cluster) do
    last = List.last(cluster)
    dt = tap.t - last.t
    dx = tap.x - last.x
    dy = tap.y - last.y

    dt >= 0 and dt <= @repeat_tap_window_ms and
      dx * dx + dy * dy <= @repeat_tap_radius * @repeat_tap_radius
  end

  defp focus_dwell_stuck(frames) do
    {_state, points} =
      Enum.reduce(frames, {%{on: false, start_t: nil, origin: nil, hinted: false}, []}, fn frame,
                                                                                           {state,
                                                                                            acc} ->
        t = parse_int(frame["t"], 0)

        cond do
          frame["k"] == "focus" and truthy?(frame["on"]) ->
            origin = last_cam_xy(frames, t)
            {%{on: true, start_t: t, origin: origin, hinted: false}, acc}

          frame["k"] == "focus" and not truthy?(frame["on"]) ->
            {%{on: false, start_t: nil, origin: nil, hinted: false},
             maybe_emit_dwell(state, t, acc)}

          frame["k"] == "cam" and state.on and state.origin ->
            case coords(frame) do
              {x, y} ->
                {ox, oy} = state.origin

                if dist2(x, y, ox, oy) > @focus_radius * @focus_radius do
                  {%{state | start_t: t, origin: {x, y}, hinted: false}, acc}
                else
                  {state, acc}
                end

              nil ->
                {state, acc}
            end

          frame["k"] == "hint" and state.on ->
            {%{state | hinted: true}, acc}

          frame["k"] == "found" ->
            {%{state | hinted: false, start_t: t}, acc}

          true ->
            {state, acc}
        end
      end)

    points
  end

  defp maybe_emit_dwell(%{on: true, start_t: start_t, origin: {x, y}, hinted: true}, t, acc)
       when is_integer(start_t) do
    dwell = t - start_t

    if dwell >= @focus_dwell_ms do
      [
        %{kind: "stuck", x: x, y: y, weight: dwell / 1000.0, obj: nil, t: start_t}
        | acc
      ]
    else
      acc
    end
  end

  defp maybe_emit_dwell(_, _, acc), do: acc

  defp last_cam_xy(frames, t) do
    frames
    |> Enum.filter(&(&1["k"] == "cam" and parse_int(&1["t"], 0) <= t))
    |> List.last()
    |> case do
      nil -> nil
      cam -> coords(cam)
    end
  end

  defp event_points(game_id, map, "hint_used", payload) do
    obj = blank_to_nil(payload["target"] || payload["obj"])

    case coords(payload) || lookup_object(game_id, map, obj) do
      {x, y} -> [%{kind: "hint", x: x, y: y, weight: 1.0, obj: obj}]
      nil -> []
    end
  end

  defp event_points(game_id, map, "object_found", payload) do
    finds = payload["finds"]

    cond do
      is_list(finds) ->
        Enum.flat_map(finds, fn find ->
          find = stringify(find)
          obj = blank_to_nil(find["id"] || find["obj"])

          case coords(find) || coords(payload) || lookup_object(game_id, map, obj) do
            {x, y} ->
              remember_object(game_id, map, obj, x, y)
              [%{kind: "found", x: x, y: y, weight: 1.0, obj: obj}]

            nil ->
              []
          end
        end)

      true ->
        obj = blank_to_nil(payload["obj"] || payload["target"] || payload["id"])

        case coords(payload) || lookup_object(game_id, map, obj) do
          {x, y} -> [%{kind: "found", x: x, y: y, weight: 1.0, obj: obj}]
          nil -> []
        end
    end
  end

  defp event_points(_, _, _, _), do: []

  defp query_aggregate_cells(
         game_id,
         map_id,
         from,
         to,
         version,
         platform,
         kinds,
         bounds,
         cols,
         rows
       ) do
    cutoff =
      DateTime.add(DateTime.utc_now(), -Chronogame.Replays.Retention.retention_days(), :day)

    cond do
      DateTime.compare(to, cutoff) != :gt ->
        grid_or_raw(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows)

      DateTime.compare(from, cutoff) != :lt ->
        recent_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows)

      true ->
        merge_cells(
          grid_or_raw(
            game_id,
            map_id,
            from,
            cutoff,
            version,
            platform,
            kinds,
            bounds,
            cols,
            rows
          ),
          recent_cells(game_id, map_id, cutoff, to, version, platform, kinds, bounds, cols, rows)
        )
    end
  end

  defp grid_or_raw(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows) do
    grid_cells =
      query_grid_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows)

    if grid_cells != [] do
      grid_cells
    else
      query_raw_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows)
    end
  end

  defp recent_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows) do
    span_hours = DateTime.diff(to, from, :hour)

    cagg_cells =
      if span_hours >= 24 do
        query_cagg_cells(
          game_id,
          map_id,
          from,
          to,
          version,
          platform,
          kinds,
          bounds,
          cols,
          rows
        )
      else
        []
      end

    if cagg_cells != [] do
      cagg_cells
    else
      query_raw_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows)
    end
  end

  defp query_grid_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows) do
    span_x = max(bounds.max_x - bounds.min_x, 0.0001)
    span_y = max(bounds.max_y - bounds.min_y, 0.0001)
    from_day = DateTime.to_date(from)
    to_day = inclusive_grid_day(to)

    sql = """
    SELECT
      LEAST($9 - 1, GREATEST(0, FLOOR(((c.qx / 4.0) - $7) / $11 * $9)))::int AS gx,
      LEAST($10 - 1, GREATEST(0, FLOOR(((c.qy / 4.0) - $8) / $12 * $10)))::int AS gy,
      c.kind,
      SUM(c.weight)::float AS weight,
      SUM(c.point_count)::bigint AS n
    FROM heatmap_grid_daily c
    WHERE c.game_id = $1::uuid
      AND c.map = $2
      AND c.day >= $3
      AND c.day <= $4
      AND ($5::text IS NULL OR c.map_version = $5)
      AND ($6::text IS NULL OR c.platform = $6)
      AND c.kind = ANY($13)
    GROUP BY 1, 2, 3
    """

    case Repo.query(sql, [
           dump_uuid(game_id),
           map_id,
           from_day,
           to_day,
           version,
           platform,
           bounds.min_x,
           bounds.min_y,
           cols,
           rows,
           span_x,
           span_y,
           kinds
         ]) do
      {:ok, %{rows: rows}} -> decode_cells(rows)
      {:error, _} -> []
    end
  end

  defp inclusive_grid_day(to) do
    date = DateTime.to_date(to)

    if DateTime.to_time(to) == ~T[00:00:00] do
      Date.add(date, -1)
    else
      date
    end
  end

  defp merge_cells(left, right) do
    (left ++ right)
    |> Enum.group_by(&{&1.gx, &1.gy, &1.kind})
    |> Enum.map(fn {{gx, gy, kind}, cells} ->
      %{
        gx: gx,
        gy: gy,
        kind: kind,
        weight: Enum.reduce(cells, 0.0, &(&1.weight + &2)),
        count: Enum.reduce(cells, 0, &(&1.count + &2))
      }
    end)
  end

  defp query_cagg_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows) do
    span_x = max(bounds.max_x - bounds.min_x, 0.0001)
    span_y = max(bounds.max_y - bounds.min_y, 0.0001)

    sql = """
    SELECT
      LEAST($9 - 1, GREATEST(0, FLOOR(((c.qx / 4.0) - $7) / $11 * $9)))::int AS gx,
      LEAST($10 - 1, GREATEST(0, FLOOR(((c.qy / 4.0) - $8) / $12 * $10)))::int AS gy,
      c.kind,
      SUM(c.weight)::float AS weight,
      SUM(c.point_count)::bigint AS n
    FROM heatmap_points_daily c
    LEFT JOIN players p ON p.id = c.player_id
    WHERE c.game_id = $1::uuid
      AND c.map = $2
      AND c.bucket >= $3
      AND c.bucket < $4
      AND ($5::text IS NULL OR c.map_version = $5)
      AND ($6::text IS NULL OR c.platform = $6)
      AND c.kind = ANY($13)
      AND (p.id IS NULL OR (COALESCE(p.analytics_opt_out, FALSE) = FALSE AND p.anonymized_at IS NULL))
    GROUP BY 1, 2, 3
    """

    case Repo.query(sql, [
           dump_uuid(game_id),
           map_id,
           from,
           to,
           version,
           platform,
           bounds.min_x,
           bounds.min_y,
           cols,
           rows,
           span_x,
           span_y,
           kinds
         ]) do
      {:ok, %{rows: rows}} -> decode_cells(rows)
      {:error, _} -> []
    end
  end

  defp query_raw_cells(game_id, map_id, from, to, version, platform, kinds, bounds, cols, rows) do
    span_x = max(bounds.max_x - bounds.min_x, 0.0001)
    span_y = max(bounds.max_y - bounds.min_y, 0.0001)

    sql = """
    SELECT
      LEAST($9 - 1, GREATEST(0, FLOOR((h.x - $7) / $11 * $9)))::int AS gx,
      LEAST($10 - 1, GREATEST(0, FLOOR((h.y - $8) / $12 * $10)))::int AS gy,
      h.kind,
      SUM(h.weight)::float AS weight,
      COUNT(*)::bigint AS n
    FROM heatmap_points h
    LEFT JOIN players p
      ON p.game_id = h.game_id
     AND (p.id = h.player_id OR (h.player_id IS NULL AND p.install_id = h.install_id))
    WHERE h.game_id = $1::uuid
      AND h.map = $2
      AND h.time >= $3
      AND h.time < $4
      AND ($5::text IS NULL OR h.map_version = $5)
      AND ($6::text IS NULL OR h.platform = $6)
      AND h.kind = ANY($13)
      AND (p.id IS NULL OR (COALESCE(p.analytics_opt_out, FALSE) = FALSE AND p.anonymized_at IS NULL))
    GROUP BY 1, 2, 3
    """

    case Repo.query(sql, [
           dump_uuid(game_id),
           map_id,
           from,
           to,
           version,
           platform,
           bounds.min_x,
           bounds.min_y,
           cols,
           rows,
           span_x,
           span_y,
           kinds
         ]) do
      {:ok, %{rows: rows}} -> decode_cells(rows)
      {:error, _} -> []
    end
  end

  defp decode_cells(rows) do
    Enum.map(rows, fn [gx, gy, kind, weight, n] ->
      %{gx: gx, gy: gy, kind: kind, weight: (weight || 0) * 1.0, count: n || 0}
    end)
  end

  defp grid_size(bounds) do
    span_x = max(bounds.max_x - bounds.min_x, 0.0001)
    span_y = max(bounds.max_y - bounds.min_y, 0.0001)

    if span_x >= span_y do
      cols = @grid_long_side
      rows = max(16, round(@grid_long_side * span_y / span_x))
      {cols, rows}
    else
      rows = @grid_long_side
      cols = max(16, round(@grid_long_side * span_x / span_y))
      {cols, rows}
    end
  end

  defp replay_bounds(game_id, map_id, version) do
    sql =
      if is_binary(version) do
        """
        SELECT bounds FROM replay_chunks
        WHERE game_id = $1::uuid AND map = $2 AND map_version = $3
          AND bounds <> '{}'::jsonb
        ORDER BY started_at DESC
        LIMIT 1
        """
      else
        """
        SELECT bounds FROM replay_chunks
        WHERE game_id = $1::uuid AND map = $2
          AND bounds <> '{}'::jsonb
        ORDER BY started_at DESC
        LIMIT 1
        """
      end

    params =
      if is_binary(version),
        do: [dump_uuid(game_id), map_id, version],
        else: [dump_uuid(game_id), map_id]

    case Repo.query(sql, params) do
      {:ok, %{rows: [[bounds]]}} -> parse_bounds(bounds)
      _ -> nil
    end
  end

  defp point_bounds(game_id, map_id) do
    case Repo.query(
           """
           SELECT MIN(x), MIN(y), MAX(x), MAX(y)
           FROM heatmap_points
           WHERE game_id = $1::uuid AND map = $2
           """,
           [dump_uuid(game_id), map_id]
         ) do
      {:ok, %{rows: [[min_x, min_y, max_x, max_y]]}}
      when is_number(min_x) and is_number(max_x) and max_x > min_x and max_y > min_y ->
        pad_x = (max_x - min_x) * 0.05
        pad_y = (max_y - min_y) * 0.05

        %{
          min_x: min_x - pad_x,
          min_y: min_y - pad_y,
          max_x: max_x + pad_x,
          max_y: max_y + pad_y
        }

      _ ->
        nil
    end
  end

  defp parse_bounds(bounds) when is_map(bounds) do
    bounds = stringify(bounds)
    min_x = num(bounds["min_x"])
    min_y = num(bounds["min_y"])
    max_x = num(bounds["max_x"])
    max_y = num(bounds["max_y"])

    if Enum.all?([min_x, min_y, max_x, max_y], &is_number/1) and max_x > min_x and max_y > min_y do
      %{min_x: min_x, min_y: min_y, max_x: max_x, max_y: max_y}
    else
      nil
    end
  end

  defp parse_bounds(_), do: nil

  defp platform_for(game_id, player, session_id) do
    cond do
      is_binary(session_id) ->
        case Repo.get_by(Session, game_id: game_id, session_id: session_id) do
          %Session{platform: platform} when is_binary(platform) -> platform
          _ -> player && player.platform
        end

      player ->
        player.platform

      true ->
        nil
    end
  end

  defp remember_object(nil, _, _, _, _), do: :ok
  defp remember_object(_, nil, _, _, _), do: :ok
  defp remember_object(_, _, nil, _, _), do: :ok

  defp remember_object(game_id, map, obj, x, y) do
    now = DateTime.utc_now(:second)

    Repo.insert_all(
      "map_object_positions",
      [
        %{
          id: dump_uuid(Ecto.UUID.generate()),
          game_id: dump_uuid(game_id),
          map: map,
          obj: obj,
          x: x,
          y: y,
          inserted_at: now,
          updated_at: now
        }
      ],
      on_conflict: [set: [x: x, y: y, updated_at: now]],
      conflict_target: [:game_id, :map, :obj]
    )

    :ok
  end

  defp lookup_object(nil, _, _), do: nil
  defp lookup_object(_, _, nil), do: nil

  defp lookup_object(game_id, map, obj) do
    case Repo.one(
           from o in "map_object_positions",
             where: o.game_id == type(^game_id, Ecto.UUID) and o.map == ^map and o.obj == ^obj,
             select: {o.x, o.y}
         ) do
      {x, y} when is_number(x) and is_number(y) -> {x * 1.0, y * 1.0}
      _ -> nil
    end
  end

  defp insert_points([]), do: :ok

  defp insert_points(points) do
    points
    |> Enum.chunk_every(500)
    |> Enum.each(fn chunk -> Repo.insert_all("heatmap_points", chunk) end)

    :ok
  end

  defp time_range(opts) do
    to = Keyword.get(opts, :to) || DateTime.utc_now()
    from = Keyword.get(opts, :from) || DateTime.add(to, -14, :day)
    {to_usec(from), to_usec(to)}
  end

  defp coords(map) when is_map(map) do
    x = num(map["x"] || map[:x])
    y = num(map["y"] || map[:y])
    if is_number(x) and is_number(y), do: {x * 1.0, y * 1.0}, else: nil
  end

  defp coords(_), do: nil

  defp stringify(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify(_), do: %{}

  defp num(value) when is_integer(value), do: value * 1.0
  defp num(value) when is_float(value), do: value

  defp num(value) when is_binary(value) do
    case Float.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp num(_), do: nil

  defp parse_int(value, _default) when is_integer(value), do: value

  defp parse_int(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> default
    end
  end

  defp parse_int(_, default), do: default

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: to_string(value)

  defp truthy?(value) when value in [true, "true", "1", 1], do: true
  defp truthy?(_), do: false

  defp dist2(x1, y1, x2, y2) do
    dx = x1 - x2
    dy = y1 - y2
    dx * dx + dy * dy
  end

  defp to_usec(%DateTime{microsecond: {usec, _}} = dt), do: %{dt | microsecond: {usec, 6}}

  defp to_usec(%NaiveDateTime{} = dt) do
    dt |> DateTime.from_naive!("Etc/UTC") |> to_usec()
  end

  defp to_usec(_), do: DateTime.utc_now() |> to_usec()

  defp dump_uuid(nil), do: nil

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
