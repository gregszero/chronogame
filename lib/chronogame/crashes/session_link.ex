defmodule Chronogame.Crashes.SessionLink do
  @moduledoc """
  Resolves a Sentry crash event to a gameplay session and optional attempt.

  Loupe sets `chronogame.session_id` (and `chronogame.attempt_id` during a case)
  on every Sentry event. Those values match analytics `session_id` and replay
  chunk `session_id`. When the tags are missing, the crash is matched to the
  player's session or replay whose time window covers the crash timestamp.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Crashes
  alias Chronogame.Crashes.CrashEvent
  alias Chronogame.Players.Player
  alias Chronogame.Players.Session
  alias Chronogame.Repo
  alias Chronogame.Replays.Chunk

  @session_tag "chronogame.session_id"
  @attempt_tag "chronogame.attempt_id"
  @lead_in_ms 5_000
  @window_before_seconds 120
  @window_after_seconds 900

  def session_tag, do: @session_tag
  def attempt_tag, do: @attempt_tag
  def lead_in_ms, do: @lead_in_ms

  def extract(event) when is_map(event) do
    tags = Crashes.tags(event)

    session_id =
      first_present([
        tags[@session_tag],
        context_session_id(event),
        tags["session_id"],
        extra_value(event, "session_id")
      ])

    attempt_id =
      first_present([
        tags[@attempt_tag],
        tags["attempt_id"],
        extra_value(event, "attempt_id"),
        context_value(event, "attempt_id")
      ])

    source =
      cond do
        present?(tags[@session_tag]) -> "tag"
        present?(context_session_id(event)) -> "context"
        present?(tags["session_id"]) or present?(extra_value(event, "session_id")) -> "legacy_tag"
        true -> nil
      end

    %{session_id: session_id, attempt_id: attempt_id, source: source}
  end

  def resolve(game_id, player, event, occurred_at) when is_map(event) do
    extracted = extract(event)

    cond do
      present?(extracted.session_id) ->
        {:ok,
         %{
           session_id: extracted.session_id,
           attempt_id: extracted.attempt_id,
           source: extracted.source
         }}

      player ->
        case resolve_by_player_window(game_id, player, occurred_at) do
          {:ok, session_id, source} ->
            {:ok, %{session_id: session_id, attempt_id: extracted.attempt_id, source: source}}

          :error ->
            {:ok, %{session_id: nil, attempt_id: extracted.attempt_id, source: nil}}
        end

      true ->
        {:ok, %{session_id: nil, attempt_id: extracted.attempt_id, source: nil}}
    end
  end

  def ensure_cached(%CrashEvent{} = crash) do
    crash = Repo.preload(crash, :player)

    cond do
      present?(crash.session_id) and present?(crash.session_link_source) ->
        crash

      present?(crash.session_id) ->
        persist(crash, %{
          session_id: crash.session_id,
          attempt_id: crash.attempt_id || extract(crash.payload || %{}).attempt_id,
          source: crash.session_link_source || "cached"
        })

      true ->
        case resolve(crash.game_id, crash.player, crash.payload || %{}, crash.occurred_at) do
          {:ok, %{session_id: session_id} = link} when is_binary(session_id) ->
            persist(crash, link)

          _ ->
            crash
        end
    end
  end

  def backfill_from_replay(game_id, %Chunk{} = chunk) do
    window_start = DateTime.add(chunk_start(chunk), -@window_before_seconds, :second)
    window_end = DateTime.add(chunk_end(chunk), @window_after_seconds, :second)

    query =
      from c in CrashEvent,
        where: c.game_id == ^game_id,
        where: is_nil(c.session_id) or c.session_id == "",
        where: c.occurred_at >= ^window_start and c.occurred_at <= ^window_end

    query =
      cond do
        chunk.player_id && present?(chunk.install_id) ->
          from c in query,
            left_join: p in Player,
            on: p.id == c.player_id,
            where: c.player_id == ^chunk.player_id or p.install_id == ^chunk.install_id

        chunk.player_id ->
          from c in query, where: c.player_id == ^chunk.player_id

        present?(chunk.install_id) ->
          from c in query,
            join: p in Player,
            on: p.id == c.player_id,
            where: p.install_id == ^chunk.install_id

        true ->
          from c in query, where: false
      end

    query
    |> Repo.all()
    |> Enum.each(fn crash ->
      persist(crash, %{
        session_id: chunk.session_id,
        attempt_id: crash.attempt_id || chunk.attempt_id,
        source: "replay_window"
      })
    end)

    :ok
  end

  def list_issue_replay_sessions(game_id, issue_id) do
    session_ids =
      Repo.all(
        from c in CrashEvent,
          where: c.issue_id == ^issue_id and c.game_id == ^game_id,
          where: not is_nil(c.session_id) and c.session_id != "",
          distinct: true,
          select: c.session_id
      )

    replay_ids =
      if session_ids == [] do
        MapSet.new()
      else
        Repo.all(
          from ch in Chunk,
            where: ch.game_id == ^game_id and ch.session_id in ^session_ids,
            distinct: true,
            select: ch.session_id
        )
        |> MapSet.new()
      end

    events =
      Repo.all(
        from c in CrashEvent,
          where: c.issue_id == ^issue_id and c.game_id == ^game_id,
          where: c.session_id in ^session_ids,
          order_by: [desc: c.occurred_at],
          preload: [:player]
      )

    events
    |> Enum.group_by(& &1.session_id)
    |> Enum.map(fn {session_id, crashes} ->
      latest = hd(crashes)

      %{
        session_id: session_id,
        crash_count: length(crashes),
        latest_crash: latest,
        has_replay?: MapSet.member?(replay_ids, session_id),
        player: latest.player
      }
    end)
    |> Enum.sort_by(& &1.latest_crash.occurred_at, {:desc, DateTime})
  end

  def replay_target(%CrashEvent{} = crash) do
    crash = ensure_cached(crash)
    has_replay? = present?(crash.session_id) and replay_exists?(crash.game_id, crash.session_id)
    crash_t_ms = crash_offset_ms(crash)
    seek_ms = max(crash_t_ms - @lead_in_ms, 0)

    %{
      crash: crash,
      session_id: crash.session_id,
      attempt_id: crash.attempt_id,
      has_replay?: has_replay?,
      crash_t_ms: crash_t_ms,
      seek_ms: seek_ms
    }
  end

  def crash_markers(game_id, session_id, crashes, origin) do
    crashes
    |> Enum.reject(&sdk_noise?/1)
    |> Enum.map(&marker_for(game_id, session_id, &1, origin))
  end

  def sdk_warnings(game_id, session_id, crashes, origin) do
    crashes
    |> Enum.filter(&sdk_noise?/1)
    |> Enum.map(&marker_for(game_id, session_id, &1, origin))
  end

  def sdk_noise?(crash) do
    level = crash_level(crash)
    message = crash_message(crash)
    level in ["error", "warning"] and sentry_sdk_message?(message)
  end

  def replay_origin(game_id, session_id) when is_binary(session_id) do
    Repo.one(
      from ch in Chunk,
        where: ch.game_id == ^game_id and ch.session_id == ^session_id,
        select: min(ch.started_at)
    )
  end

  def replay_origin(_game_id, _session_id), do: nil

  def replay_exists?(game_id, session_id) when is_binary(session_id) and session_id != "" do
    Repo.exists?(from ch in Chunk, where: ch.game_id == ^game_id and ch.session_id == ^session_id)
  end

  def replay_exists?(_, _), do: false

  defp marker_for(game_id, session_id, crash, origin) do
    t_ms =
      case origin do
        %DateTime{} = origin -> max(DateTime.diff(crash.occurred_at, origin, :millisecond), 0)
        _ -> 0
      end

    %{
      event_id: crash.event_id,
      issue_id: crash.issue_id,
      title: crash.message || crash.event_id,
      occurred_at: crash.occurred_at,
      t_ms: t_ms,
      attempt_id: crash.attempt_id,
      session_id: session_id,
      game_id: game_id,
      level: crash_level(crash)
    }
  end

  defp crash_level(%{level: level}) when is_binary(level) and level != "",
    do: String.downcase(level)

  defp crash_level(%{payload: payload}) when is_map(payload) do
    case payload["level"] || payload[:level] do
      level when is_binary(level) and level != "" -> String.downcase(level)
      _ -> "error"
    end
  end

  defp crash_level(_), do: "error"

  defp crash_message(%{message: message}) when is_binary(message) and message != "", do: message

  defp crash_message(%{payload: payload}) when is_map(payload) do
    cond do
      is_binary(payload["message"]) ->
        payload["message"]

      is_map(payload["message"]) ->
        payload["message"]["formatted"] || payload["message"]["message"] || ""

      true ->
        ""
    end
  end

  defp crash_message(_), do: ""

  defp sentry_sdk_message?(message) when is_binary(message) do
    message
    |> String.trim()
    |> String.starts_with?("Sentry:")
  end

  defp sentry_sdk_message?(_), do: false

  defp persist(%CrashEvent{} = crash, link) do
    attrs = %{
      session_id: link.session_id,
      attempt_id: link.attempt_id || crash.attempt_id,
      session_link_source: link.source
    }

    case crash |> CrashEvent.changeset(attrs) |> Repo.update() do
      {:ok, updated} -> updated
      {:error, _} -> crash
    end
  end

  defp resolve_by_player_window(game_id, player, occurred_at) do
    player_id = player_id(player)

    case session_in_window(game_id, player_id, occurred_at) do
      session_id when is_binary(session_id) ->
        {:ok, session_id, "player_window"}

      nil ->
        case replay_in_window(game_id, player, occurred_at) do
          session_id when is_binary(session_id) -> {:ok, session_id, "replay_window"}
          nil -> :error
        end
    end
  end

  defp session_in_window(_game_id, nil, _occurred_at), do: nil

  defp session_in_window(game_id, player_id, occurred_at) do
    window_start = DateTime.add(occurred_at, -@window_after_seconds, :second)
    window_end = DateTime.add(occurred_at, @window_before_seconds, :second)

    Repo.one(
      from s in Session,
        where: s.game_id == ^game_id and s.player_id == ^player_id,
        where: s.started_at <= ^window_end and s.last_event_at >= ^window_start,
        order_by: [desc: s.started_at],
        limit: 1,
        select: s.session_id
    )
  end

  defp replay_in_window(game_id, player, occurred_at) do
    window_start = DateTime.add(occurred_at, -@window_after_seconds, :second)
    window_end = DateTime.add(occurred_at, @window_before_seconds, :second)
    player_id = player_id(player)
    install_id = install_id(player)

    query =
      from ch in Chunk,
        where: ch.game_id == ^game_id,
        where: ch.started_at <= ^window_end,
        order_by: [desc: ch.started_at],
        limit: 1,
        select: ch.session_id

    query =
      cond do
        player_id && present?(install_id) ->
          from ch in query, where: ch.player_id == ^player_id or ch.install_id == ^install_id

        player_id ->
          from ch in query, where: ch.player_id == ^player_id

        present?(install_id) ->
          from ch in query, where: ch.install_id == ^install_id

        true ->
          from ch in query, where: false
      end

    chunk = Repo.one(query)

    if chunk do
      # Keep the lookup cheap: started_at is indexed with session_id. The
      # window_start bound is applied in Elixir so we do not need a computed
      # end timestamp in SQL.
      chunks =
        Repo.all(
          from ch in Chunk,
            where: ch.game_id == ^game_id and ch.session_id == ^chunk,
            select: {ch.started_at, ch.t_max}
        )

      covers? =
        Enum.any?(chunks, fn {started_at, t_max} ->
          chunk_end_at = DateTime.add(started_at, t_max || 0, :millisecond)
          DateTime.compare(chunk_end_at, window_start) != :lt
        end)

      if covers?, do: chunk, else: nil
    end
  end

  defp crash_offset_ms(%CrashEvent{} = crash) do
    origin =
      replay_origin(crash.game_id, crash.session_id) ||
        session_started_at(crash.game_id, crash.session_id)

    case origin do
      %DateTime{} = origin -> max(DateTime.diff(crash.occurred_at, origin, :millisecond), 0)
      _ -> 0
    end
  end

  defp session_started_at(_game_id, session_id) when session_id in [nil, ""], do: nil

  defp session_started_at(game_id, session_id) do
    Repo.one(
      from s in Session,
        where: s.game_id == ^game_id and s.session_id == ^session_id,
        select: s.started_at
    )
  end

  defp chunk_start(%Chunk{started_at: started_at, t_min: t_min}) do
    DateTime.add(started_at, t_min || 0, :millisecond)
  end

  defp chunk_end(%Chunk{started_at: started_at, t_max: t_max}) do
    DateTime.add(started_at, t_max || 0, :millisecond)
  end

  defp context_session_id(event) do
    get_in(event, ["contexts", "session", "id"]) ||
      get_in(event, ["contexts", "chronogame", "session_id"])
  end

  defp context_value(event, key) do
    get_in(event, ["contexts", "chronogame", key])
  end

  defp extra_value(event, key) do
    extra = event["extra"]
    if is_map(extra), do: extra[key], else: nil
  end

  defp first_present(values), do: Enum.find(values, &present?/1)

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_), do: false

  defp player_id(%Player{id: id}), do: id
  defp player_id(%{id: id}), do: id
  defp player_id(_), do: nil

  defp install_id(%Player{install_id: install_id}), do: install_id
  defp install_id(%{install_id: install_id}), do: install_id
  defp install_id(_), do: nil
end
