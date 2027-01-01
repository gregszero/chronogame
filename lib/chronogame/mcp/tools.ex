defmodule Chronogame.MCP.Tools do
  @moduledoc """
  Read-only MCP tools. Queries are parameterized, capped, and timed out.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Analytics
  alias Chronogame.Analytics.Payload
  alias Chronogame.Analytics.Retention
  alias Chronogame.Crashes
  alias Chronogame.Feedback
  alias Chronogame.Games
  alias Chronogame.Heatmaps
  alias Chronogame.Performance
  alias Chronogame.Players.Insights
  alias Chronogame.Repo
  alias Chronogame.Replays
  alias Chronogame.Sessions

  @max_rows 100
  @max_days 90
  @timeout_ms 5_000
  @replay_frame_cap 40

  @tool_names ~w(
    list_games get_overview query_events event_breakdown list_sessions get_session
    get_replay_summary get_heatmap_summary list_issues get_issue list_feedback funnel retention players
    performance
  )

  def names, do: @tool_names

  def definitions do
    Enum.map(@tool_names, fn name ->
      %{
        name: name,
        description: description(name),
        inputSchema: %{type: "object", properties: %{}, additionalProperties: true}
      }
    end)
  end

  def call(token, name, args) when name in @tool_names do
    with_timeout(fn -> dispatch(token, name, stringify(args)) end)
  end

  def call(_token, name, _args), do: {:error, "unknown or mutating tool: #{name}"}

  defp dispatch(token, "list_games", _args) do
    games =
      Games.list_games()
      |> Enum.filter(&allowed?(token, &1.id))
      |> Enum.map(&%{id: &1.id, slug: &1.slug, name: &1.name, platforms: &1.platforms})

    {:ok, %{games: games}}
  end

  defp dispatch(token, "get_overview", args) do
    with {:ok, game} <- fetch_game(token, args) do
      days = clamp_days(args["days"], 7)

      {:ok,
       %{
         game: game.slug,
         days: days,
         dau: Analytics.dau(game.id),
         sessions: Analytics.session_count(game.id, days),
         events: event_count(game.id, days),
         top_events: Analytics.top_events(game.id, days, 8)
       }}
    end
  end

  defp dispatch(token, "query_events", args) do
    with {:ok, game} <- fetch_game(token, args) do
      limit = clamp_limit(args["limit"])
      offset = max(parse_int(args["offset"], 0), 0)
      {since, until} = time_range(args)

      rows =
        visible_events(game.id)
        |> maybe_name(args["name"])
        |> maybe_player(args["player_id"])
        |> maybe_session(args["session_id"])
        |> maybe_payload(args["payload_key"], args["payload_value"])
        |> where([e], e.time >= ^since and e.time < ^until)
        |> order_by([e], desc: e.time)
        |> offset(^offset)
        |> limit(^limit)
        |> Repo.all()

      {:ok,
       %{
         events: Enum.map(rows, &public_event/1),
         limit: limit,
         offset: offset,
         next_offset: if(length(rows) == limit, do: offset + limit, else: nil)
       }}
    end
  end

  defp dispatch(token, "event_breakdown", args) do
    with {:ok, game} <- fetch_game(token, args) do
      rows =
        Analytics.payload_breakdown(game.id,
          name: args["name"],
          property: args["property"],
          map: args["map"],
          hours: clamp_days(args["days"], 1) * 24,
          limit: clamp_limit(args["limit"])
        )

      {:ok, %{rows: rows}}
    end
  end

  defp dispatch(token, "list_sessions", args) do
    with {:ok, game} <- fetch_game(token, args) do
      sessions =
        game.id
        |> Sessions.list_game_sessions(limit: clamp_limit(args["limit"]), player: nil)
        |> Enum.reject(&hidden_player?(&1.player))
        |> Enum.map(&public_session/1)

      {:ok, %{sessions: sessions}}
    end
  end

  defp dispatch(token, "get_session", args) do
    with {:ok, game} <- fetch_game(token, args),
         detail when not is_nil(detail) <-
           Sessions.session_detail(game.id, args["session_id"] || "") do
      if hidden_player?(detail.session.player) do
        {:error, "session not found"}
      else
        {:ok,
         %{
           session: public_session(detail.session),
           summary: public_summary(detail.summary),
           timeline:
             detail.events
             |> Enum.take(@max_rows)
             |> Enum.map(fn event ->
               %{
                 time: event.time,
                 name: event.name,
                 offset_ms: event.offset_ms,
                 details: Payload.summarize(event)
               }
             end)
         }}
      end
    else
      nil -> {:error, "session not found"}
      other -> other
    end
  end

  defp dispatch(token, "get_replay_summary", args) do
    with {:ok, game} <- fetch_game(token, args) do
      session_id = args["session_id"] || ""
      include_frames = args["include_frames"] in [true, "true"]
      replay = Replays.load_session_replay(game.id, session_id, limit: 8)
      frames = replay.frames

      cases =
        frames
        |> Enum.group_by(&(&1["attempt_id"] || "session"))
        |> Enum.map(fn {attempt_id, case_frames} ->
          %{
            attempt_id: attempt_id,
            taps: Enum.count(case_frames, &(&1["k"] == "tap")),
            hints: Enum.count(case_frames, &(&1["k"] == "hint")),
            finds: Enum.count(case_frames, &(&1["k"] == "found"))
          }
        end)

      result = %{session_id: session_id, cases: cases, frame_count: length(frames)}

      result =
        if include_frames do
          Map.put(result, :frames, Enum.take(frames, @replay_frame_cap))
        else
          result
        end

      {:ok, result}
    end
  end

  defp dispatch(token, "get_heatmap_summary", args) do
    with {:ok, game} <- fetch_game(token, args) do
      map_id = args["map_id"] || args["map"] || ""

      if map_id == "" do
        {:error, "map_id is required"}
      else
        summary =
          Heatmaps.aggregate(game.id, map_id,
            from: DateTime.add(DateTime.utc_now(), -clamp_days(args["days"], 7), :day),
            to: DateTime.utc_now()
          )

        {:ok,
         %{
           map_id: map_id,
           totals: summary.totals,
           cell_count: length(summary.cells),
           max_weight: summary.max_weight
         }}
      end
    end
  end

  defp dispatch(token, "list_issues", args) do
    with {:ok, game} <- fetch_game(token, args) do
      issues =
        game.id
        |> Crashes.list_issues(limit: clamp_limit(args["limit"]), status: args["status"] || "all")
        |> Enum.map(&public_issue/1)

      {:ok, %{issues: issues}}
    end
  end

  defp dispatch(token, "get_issue", args) do
    with {:ok, game} <- fetch_game(token, args) do
      issue = Crashes.get_issue!(game.id, args["issue_id"])
      events = Crashes.list_issue_events(issue.id, 20)

      {:ok,
       %{
         issue: public_issue(issue),
         events:
           Enum.map(events, fn event ->
             %{
               event_id: event.event_id,
               occurred_at: event.occurred_at,
               session_id: event.session_id,
               player_id: event.player_id,
               message: event.message
             }
           end)
       }}
    end
  rescue
    Ecto.NoResultsError -> {:error, "issue not found"}
  end

  defp dispatch(token, "list_feedback", args) do
    with {:ok, game} <- fetch_game(token, args) do
      entries =
        game.id
        |> Feedback.list(
          limit: clamp_limit(args["limit"]),
          map_id: args["map_id"],
          kind: args["kind"],
          status: args["status"]
        )
        |> Enum.filter(fn entry ->
          rating_ok?(entry.rating, args["rating"]) and not hidden_player?(entry.player)
        end)
        |> Enum.map(fn entry ->
          %{
            id: entry.id,
            kind: entry.kind,
            status: entry.status,
            rating: entry.rating,
            body: entry.body,
            map_id: entry.map_id,
            session_id: entry.session_id,
            player_id: entry.player_id,
            inserted_at: entry.inserted_at
          }
        end)

      {:ok, %{feedback: entries}}
    end
  end

  defp dispatch(token, "funnel", args) do
    with {:ok, game} <- fetch_game(token, args) do
      steps = List.wrap(args["steps"]) |> Enum.filter(&is_binary/1) |> Enum.take(8)
      {since, until} = time_range(args)

      counts =
        Enum.map(steps, fn name ->
          count =
            visible_events(game.id)
            |> where([e], e.name == ^name and e.time >= ^since and e.time < ^until)
            |> select([e], count(e.player_id, :distinct))
            |> Repo.one()

          %{step: name, players: count || 0}
        end)

      {:ok, %{steps: with_conversion(counts)}}
    end
  end

  defp dispatch(token, "retention", args) do
    with {:ok, game} <- fetch_game(token, args) do
      report = Retention.report(game.id)
      summary = report.summary

      {:ok,
       %{
         d1: Map.get(summary, 1),
         d7: Map.get(summary, 7),
         d30: Map.get(summary, 30),
         total_players: report.total_players
       }}
    end
  end

  defp dispatch(token, "players", args) do
    with {:ok, game} <- fetch_game(token, args) do
      snapshot = Insights.snapshot(game.id, range: args["range"] || "7d")

      {:ok,
       %{
         total: snapshot.all_time,
         range: snapshot.range,
         range_total: snapshot.range_total,
         new_players: snapshot.new_players,
         returning_players: snapshot.returning_players,
         platforms: snapshot.breakdowns.platform,
         breakdowns: snapshot.breakdowns
       }}
    end
  end

  defp dispatch(token, "performance", args) do
    with {:ok, game} <- fetch_game(token, args) do
      hours = clamp_days(args["days"], 7) * 24

      dashboard =
        Performance.dashboard(game.id,
          hours: hours,
          app_version: args["app_version"],
          device_tier: args["device_tier"],
          map_id: args["map_id"]
        )

      {:ok,
       %{
         game: game.slug,
         hours: hours,
         kpis: dashboard.kpis,
         regressions: dashboard.regressions,
         maps: dashboard.maps,
         tiers: dashboard.tiers
       }}
    end
  end

  defp visible_events(game_id) do
    from e in Chronogame.Analytics.Event,
      left_join: p in Chronogame.Players.Player,
      on: p.id == e.player_id,
      where:
        e.game_id == ^game_id and
          (is_nil(e.player_id) or (p.analytics_opt_out == false and is_nil(p.anonymized_at)))
  end

  defp maybe_name(query, name) when name in [nil, ""], do: query
  defp maybe_name(query, name), do: where(query, [e], e.name == ^name)

  defp maybe_player(query, id) when id in [nil, ""], do: query
  defp maybe_player(query, id), do: where(query, [e], e.player_id == ^id)

  defp maybe_session(query, id) when id in [nil, ""], do: query
  defp maybe_session(query, id), do: where(query, [e], e.session_id == ^id)

  defp maybe_payload(query, key, value) do
    if Payload.valid_key?(key) and is_binary(value) and value != "" do
      where(query, [e], fragment("? ->> ? = ?", e.payload, ^key, ^value))
    else
      query
    end
  end

  defp fetch_game(token, args) do
    game =
      cond do
        is_binary(args["game_id"]) -> Games.get_game!(args["game_id"])
        is_binary(args["game"]) -> Games.get_game_by_slug(args["game"])
        true -> nil
      end

    cond do
      is_nil(game) -> {:error, "game is required"}
      allowed?(token, game.id) -> {:ok, game}
      true -> {:error, "game is outside this token scope"}
    end
  rescue
    Ecto.NoResultsError -> {:error, "game not found"}
  end

  defp allowed?(token, game_id) do
    token.game_ids == [] or to_string(game_id) in token.game_ids
  end

  defp hidden_player?(nil), do: false
  defp hidden_player?(player), do: player.analytics_opt_out or not is_nil(player.anonymized_at)

  defp public_event(event) do
    %{
      time: event.time,
      name: event.name,
      player_id: event.player_id,
      session_id: event.session_id,
      platform: event.platform,
      payload: event.payload
    }
  end

  defp public_session(session) do
    %{
      session_id: session.session_id,
      player_id: session.player_id,
      platform: session.platform,
      app_version: session.app_version,
      started_at: session.started_at,
      last_event_at: session.last_event_at,
      event_count: session.event_count,
      maps: Map.get(session, :maps) || []
    }
  end

  defp public_summary(summary) do
    %{
      player_id: summary.player && summary.player.id,
      platform: summary.platform,
      app_version: summary.app_version,
      started_at: summary.started_at,
      ended_at: summary.ended_at,
      duration_ms: summary.duration_ms,
      event_count: summary.event_count,
      maps: summary.maps,
      cases_started: summary.cases_started,
      cases_completed: summary.cases_completed,
      hints_used: summary.hints_used
    }
  end

  defp public_issue(issue) do
    %{
      id: issue.id,
      title: issue.title,
      status: issue.status,
      event_count: issue.event_count,
      last_seen_at: issue.last_seen_at
    }
  end

  defp event_count(game_id, days) do
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    visible_events(game_id)
    |> where([e], e.time >= ^since)
    |> Repo.aggregate(:count)
  end

  defp with_conversion(steps) do
    first = steps |> List.first() |> then(&((&1 && &1.players) || 0))

    Enum.map(steps, fn step ->
      rate = if first > 0, do: Float.round(step.players / first, 3), else: 0.0
      Map.put(step, :conversion, rate)
    end)
  end

  defp rating_ok?(_rating, nil), do: true
  defp rating_ok?(_rating, ""), do: true
  defp rating_ok?(rating, value), do: rating == parse_int(value, -1)

  defp time_range(args) do
    days = clamp_days(args["days"], 7)
    until = DateTime.utc_now()
    since = DateTime.add(until, -days, :day)
    {since, until}
  end

  defp clamp_limit(value), do: value |> parse_int(25) |> max(1) |> min(@max_rows)
  defp clamp_days(value, default), do: value |> parse_int(default) |> max(1) |> min(@max_days)

  defp parse_int(value, _default) when is_integer(value), do: value

  defp parse_int(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> default
    end
  end

  defp parse_int(_, default), do: default

  defp stringify(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify(_), do: %{}

  defp with_timeout(fun) do
    task = Task.async(fun)

    case Task.yield(task, @timeout_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _ -> {:error, "query timed out"}
    end
  end

  defp description("list_games"), do: "List games this token may read"
  defp description("get_overview"), do: "DAU, sessions, and event counts for a range"
  defp description("query_events"), do: "Query events with filters and pagination"
  defp description("event_breakdown"), do: "Group an event by a payload property"
  defp description("list_sessions"), do: "List recent sessions"
  defp description("get_session"), do: "Session summary and timeline"
  defp description("get_replay_summary"), do: "Replay taps, hints, and finds per case"
  defp description("get_heatmap_summary"), do: "Heatmap totals for one map"
  defp description("list_issues"), do: "List crash issues"
  defp description("get_issue"), do: "Crash issue detail"

  defp description("list_feedback"),
    do: "List feedback with kind, status, map, and rating filters"

  defp description("funnel"), do: "Ordered event funnel with conversion"
  defp description("retention"), do: "D1, D7, and D30 retention"
  defp description("players"), do: "Player counts by platform"
  defp description("performance"), do: "FPS, load times, memory, and version regressions"
  defp description(_), do: "Read-only analytics tool"
end
