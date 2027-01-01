defmodule Chronogame.Sessions do
  @moduledoc """
  Per-game session listing, timeline, and summary queries.

  Event lookups use the existing `(game_id, session_id, time)` index on the
  Timescale events hypertable.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Analytics.Event
  alias Chronogame.Analytics.Payload
  alias Chronogame.Crashes.CrashEvent
  alias Chronogame.Feedback.Entry
  alias Chronogame.Players.Session
  alias Chronogame.Repo
  alias Chronogame.Replays.Chunk

  def list_game_sessions(game_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    player = Keyword.get(opts, :player)
    platform = Keyword.get(opts, :platform)
    from_date = Keyword.get(opts, :from)
    to_date = Keyword.get(opts, :to)

    query =
      from s in Session,
        where: s.game_id == ^game_id,
        order_by: [desc: s.last_event_at],
        limit: ^limit,
        preload: [:player]

    query =
      if player not in [nil, ""] do
        from s in query,
          join: p in assoc(s, :player),
          where: p.install_id == ^player or p.external_player_id == ^player
      else
        query
      end

    query =
      if platform not in [nil, ""] do
        from s in query, where: s.platform == ^platform
      else
        query
      end

    query =
      if match?(%DateTime{}, from_date) do
        from s in query, where: s.started_at >= ^from_date
      else
        query
      end

    query =
      if match?(%DateTime{}, to_date) do
        from s in query, where: s.started_at < ^to_date
      else
        query
      end

    sessions = Repo.all(query)
    maps = maps_for_sessions(game_id, Enum.map(sessions, & &1.session_id))

    Enum.map(sessions, fn session ->
      Map.put(session, :maps, Map.get(maps, session.session_id, []))
    end)
  end

  def get_game_session(game_id, session_id) when is_binary(session_id) do
    Repo.one(
      from s in Session,
        where: s.game_id == ^game_id and s.session_id == ^session_id,
        preload: [:player]
    ) || stub_session(game_id, session_id)
  end

  def session_events(game_id, session_id) do
    Repo.all(
      from e in Event,
        where: e.game_id == ^game_id and e.session_id == ^session_id,
        order_by: [asc: e.time, asc: e.event_id]
    )
  end

  def session_detail(game_id, session_id) do
    case get_game_session(game_id, session_id) do
      nil ->
        nil

      session ->
        events = session_events(game_id, session_id)
        timeline = annotate_timeline(events)
        groups = group_attempts(timeline)
        summary = summarize(session, events, game_id)

        %{
          session: session,
          events: timeline,
          groups: groups,
          summary: summary
        }
    end
  end

  def annotate_timeline(events) do
    start = events |> List.first() |> then(&(&1 && &1.time))

    events
    |> Enum.with_index()
    |> Enum.map(fn {event, index} ->
      prev = if index == 0, do: nil, else: Enum.at(events, index - 1)

      event
      |> Map.from_struct()
      |> Map.put(:offset_ms, diff_ms(start, event.time))
      |> Map.put(:gap_ms, if(prev, do: diff_ms(prev.time, event.time), else: 0))
    end)
  end

  def group_attempts(timeline) do
    timeline
    |> Enum.chunk_by(&attempt_key/1)
    |> Enum.map(fn events ->
      first = hd(events)
      last = List.last(events)
      key = attempt_key(first)

      %{
        key: key,
        attempt_id: key.attempt_id,
        map: key.map,
        started_at: first.time,
        ended_at: last.time,
        duration_ms: diff_ms(first.time, last.time),
        events: events,
        finds: count_finds(events),
        hints: Enum.count(events, &(&1.name == "hint_used")),
        stars: stars_for(events)
      }
    end)
  end

  defp summarize(session, events, game_id) do
    start = session.started_at
    finish = session.last_event_at

    maps =
      events |> Enum.map(&Payload.get(&1.payload, "map")) |> Enum.reject(&blank?/1) |> Enum.uniq()

    %{
      player: session.player,
      platform: session.platform,
      app_version: session.app_version,
      device_tier: events |> Enum.map(& &1.device_tier) |> Enum.reject(&blank?/1) |> List.last(),
      started_at: start,
      ended_at: finish,
      duration_ms: diff_ms(start, finish),
      event_count: length(events),
      maps: maps,
      cases_started: Enum.count(events, &(&1.name == "case_started")),
      cases_completed: Enum.count(events, &(&1.name == "case_completed")),
      hints_used: Enum.count(events, &(&1.name == "hint_used")),
      wrong_taps: Enum.count(events, &(&1.name in ["wrong_taps", "wrong_tap"])),
      purchases: Enum.count(events, &purchase_event?/1),
      ads: Enum.count(events, &ad_event?/1),
      crashes: session_crashes(game_id, session),
      feedback: session_feedback(game_id, session)
    }
  end

  defp stub_session(game_id, session_id) do
    crash =
      Repo.one(
        from c in CrashEvent,
          where: c.game_id == ^game_id and c.session_id == ^session_id,
          order_by: [asc: c.occurred_at],
          limit: 1,
          preload: [:player]
      )

    chunk =
      Repo.one(
        from ch in Chunk,
          where: ch.game_id == ^game_id and ch.session_id == ^session_id,
          order_by: [asc: ch.seq],
          limit: 1,
          preload: [:player]
      )

    started_at =
      (chunk && chunk.started_at) || (crash && crash.occurred_at)

    if started_at do
      player = (chunk && chunk.player) || (crash && crash.player)

      %Session{
        game_id: game_id,
        session_id: session_id,
        player_id: player && player.id,
        player: player,
        platform: (crash && crash.platform) || nil,
        app_version: (crash && crash.release) || nil,
        started_at: started_at,
        last_event_at: (crash && crash.occurred_at) || started_at,
        event_count: 0
      }
    end
  end

  defp session_crashes(game_id, session) do
    query =
      from c in CrashEvent,
        where: c.game_id == ^game_id,
        order_by: [desc: c.occurred_at],
        preload: [:issue]

    query =
      cond do
        is_binary(session.session_id) and session.player_id ->
          from c in query,
            where:
              c.session_id == ^session.session_id or
                (c.player_id == ^session.player_id and c.occurred_at >= ^session.started_at and
                   c.occurred_at <= ^session.last_event_at)

        is_binary(session.session_id) ->
          from c in query, where: c.session_id == ^session.session_id

        true ->
          from c in query, where: false
      end

    query
    |> Repo.all()
    |> Enum.map(&Chronogame.Crashes.ensure_session_link/1)
  end

  defp session_feedback(game_id, session) do
    finish = DateTime.add(session.last_event_at || session.started_at, 30, :minute)

    query =
      from f in Entry,
        where: f.game_id == ^game_id,
        order_by: [desc: f.inserted_at]

    query =
      cond do
        is_binary(session.session_id) and session.player_id ->
          from f in query,
            where:
              f.session_id == ^session.session_id or
                (f.player_id == ^session.player_id and f.inserted_at >= ^session.started_at and
                   f.inserted_at <= ^finish)

        is_binary(session.session_id) ->
          from f in query, where: f.session_id == ^session.session_id

        session.player_id ->
          from f in query,
            where:
              f.player_id == ^session.player_id and f.inserted_at >= ^session.started_at and
                f.inserted_at <= ^finish

        true ->
          from f in query, where: false
      end

    Repo.all(query)
  end

  defp maps_for_sessions(_game_id, []), do: %{}

  defp maps_for_sessions(game_id, session_ids) do
    sql = """
    SELECT session_id, ARRAY_AGG(DISTINCT payload->>'map')
    FROM events
    WHERE game_id = $1::uuid
      AND session_id = ANY($2)
      AND payload->>'map' IS NOT NULL
      AND payload->>'map' <> ''
    GROUP BY session_id
    """

    {:ok, dumped} = Ecto.UUID.dump(game_id)

    case Repo.query(sql, [dumped, session_ids]) do
      {:ok, %{rows: rows}} ->
        Map.new(rows, fn [session_id, maps] ->
          {session_id, Enum.reject(maps || [], &is_nil/1)}
        end)

      _ ->
        %{}
    end
  end

  defp attempt_key(event) do
    %{
      attempt_id: Payload.get(event.payload, "attempt_id"),
      map: Payload.get(event.payload, "map")
    }
  end

  defp count_finds(events) do
    Enum.reduce(events, 0, fn event, acc ->
      finds = Payload.get(event.payload, "finds")

      cond do
        event.name == "object_found" and is_list(finds) -> acc + length(finds)
        event.name == "object_found" -> acc + 1
        true -> acc
      end
    end)
  end

  defp stars_for(events) do
    events
    |> Enum.find(&(&1.name == "case_completed"))
    |> case do
      nil -> nil
      event -> Payload.get(event.payload, "stars")
    end
  end

  defp purchase_event?(event) do
    event.name in ["purchase", "iap", "purchase_completed"] or
      Payload.get(event.payload, "source") == "purchase"
  end

  defp ad_event?(event) do
    event.name in ["ad_watched", "ad_completed", "rewarded_ad"] or
      Payload.get(event.payload, "source") == "ad"
  end

  defp diff_ms(nil, _), do: 0
  defp diff_ms(_, nil), do: 0

  defp diff_ms(from, to) do
    max(DateTime.diff(to, from, :millisecond), 0)
  end

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?(_), do: false
end
