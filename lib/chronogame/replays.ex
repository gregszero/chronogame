defmodule Chronogame.Replays do
  @moduledoc """
  Replay chunk ingest and playback loading.

  Raw chunks are deleted after the configured retention window. The
  `replay_chunks` table indexes session, attempt, map, seq, and time range.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Players
  alias Chronogame.Repo
  alias Chronogame.Replays.Chunk
  alias Chronogame.Storage

  @max_chunk_bytes 524_288
  @frame_kinds ~w(cam tap drag_start drag_end pinch_start pinch_end ui hint found focus marker state)

  def max_chunk_bytes, do: @max_chunk_bytes

  def ingest_chunk(game, payload, raw_json) when is_map(payload) and is_binary(raw_json) do
    payload = stringify(payload)

    if game.replays_enabled == false do
      {:ok,
       %{
         status: "disabled",
         session_id: payload["session_id"],
         seq: parse_int(payload["seq"])
       }}
    else
      with :ok <- validate_size(raw_json),
           {:ok, attrs} <- normalize(game, payload) do
        player = upsert_player(game, attrs)

        if player && player.analytics_opt_out do
          {:ok, %{status: "opted_out", session_id: attrs.session_id, seq: attrs.seq}}
        else
          store_chunk(game, player, attrs, raw_json)
        end
      end
    end
  end

  def list_chunks(game_id, session_id) do
    Repo.all(
      from c in Chunk,
        where: c.game_id == ^game_id and c.session_id == ^session_id,
        order_by: [asc: c.seq]
    )
  end

  def session_has_replay?(game_id, session_id)
      when is_binary(game_id) and is_binary(session_id) and session_id != "" do
    Repo.exists?(from c in Chunk, where: c.game_id == ^game_id and c.session_id == ^session_id)
  end

  def session_has_replay?(_, _), do: false

  def session_replay_started_at(game_id, session_id)
      when is_binary(game_id) and is_binary(session_id) and session_id != "" do
    Repo.one(
      from c in Chunk,
        where: c.game_id == ^game_id and c.session_id == ^session_id,
        order_by: [asc: c.seq],
        limit: 1,
        select: c.started_at
    )
  end

  def session_replay_started_at(_, _), do: nil

  def load_chunk_frames(%Chunk{} = chunk) do
    case Storage.get(chunk.storage_key) do
      {:ok, body} ->
        case Jason.decode(body) do
          {:ok, %{"frames" => frames}} when is_list(frames) -> {:ok, frames}
          _ -> {:error, :invalid_chunk}
        end

      error ->
        error
    end
  end

  def load_session_replay(game_id, session_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 4)
    after_seq = Keyword.get(opts, :after_seq, -1)

    chunks =
      Repo.all(
        from c in Chunk,
          where: c.game_id == ^game_id and c.session_id == ^session_id and c.seq > ^after_seq,
          order_by: [asc: c.seq],
          limit: ^limit
      )

    frames =
      Enum.flat_map(chunks, fn chunk ->
        case load_chunk_frames(chunk) do
          {:ok, frames} ->
            Enum.map(frames, fn frame ->
              frame
              |> stringify()
              |> Map.put("seq", chunk.seq)
              |> Map.put("map", chunk.map)
              |> Map.put("map_version", chunk.map_version)
              |> Map.put("attempt_id", chunk.attempt_id)
            end)

          _ ->
            []
        end
      end)

    first = List.first(chunks) || List.first(list_chunks(game_id, session_id))
    origin = first && session_origin(game_id, session_id)
    frames = Enum.map(frames, &put_session_time(&1, origin, chunks))

    %{
      chunks: chunks,
      frames: frames,
      bounds: first && first.bounds,
      viewport: first && first.viewport,
      map: first && first.map,
      map_version: first && first.map_version,
      next_seq: chunks |> List.last() |> then(&(&1 && &1.seq)),
      done?: length(chunks) < limit,
      origin: origin,
      has_replay?: not is_nil(first)
    }
  end

  def session_origin(game_id, session_id) do
    Repo.one(
      from c in Chunk,
        where: c.game_id == ^game_id and c.session_id == ^session_id,
        select: min(c.started_at)
    )
  end

  def has_replay?(game_id, session_id) when is_binary(session_id) and session_id != "" do
    Repo.exists?(from c in Chunk, where: c.game_id == ^game_id and c.session_id == ^session_id)
  end

  def has_replay?(_, _), do: false

  def delete_player_replays(game_id, player_id, install_id) do
    chunks =
      Repo.all(
        from c in Chunk,
          where:
            c.game_id == ^game_id and
              (c.player_id == ^player_id or c.install_id == ^install_id)
      )

    Enum.each(chunks, fn chunk -> Storage.delete(chunk.storage_key) end)

    Repo.delete_all(
      from c in Chunk,
        where:
          c.game_id == ^game_id and
            (c.player_id == ^player_id or c.install_id == ^install_id)
    )

    :ok
  end

  defp store_chunk(game, player, attrs, raw_json) do
    case Repo.get_by(Chunk, game_id: game.id, session_id: attrs.session_id, seq: attrs.seq) do
      %Chunk{} ->
        {:ok, %{status: "duplicate", session_id: attrs.session_id, seq: attrs.seq}}

      nil ->
        key = "replays/#{game.slug}/#{attrs.session_id}/#{attrs.seq}.json"

        with {:ok, _} <-
               Storage.put(key, raw_json, "application/json", max_bytes: @max_chunk_bytes),
             {:ok, _chunk} <-
               %Chunk{}
               |> Chunk.changeset(%{
                 game_id: game.id,
                 player_id: player && player.id,
                 install_id: attrs.install_id,
                 session_id: attrs.session_id,
                 attempt_id: attrs.attempt_id,
                 map: attrs.map,
                 map_version: attrs.map_version,
                 seq: attrs.seq,
                 started_at: attrs.started_at,
                 t_min: attrs.t_min,
                 t_max: attrs.t_max,
                 byte_size: byte_size(raw_json),
                 storage_key: key,
                 viewport: attrs.viewport,
                 bounds: attrs.bounds
               })
               |> Repo.insert() do
          Chronogame.Heatmaps.ingest_replay_chunk(game, player, attrs, attrs.frames)

          Chronogame.Crashes.SessionLink.backfill_from_replay(game.id, %Chunk{
            player_id: player && player.id,
            install_id: attrs.install_id,
            session_id: attrs.session_id,
            attempt_id: attrs.attempt_id,
            started_at: attrs.started_at,
            t_min: attrs.t_min,
            t_max: attrs.t_max
          })

          {:ok, %{status: "accepted", session_id: attrs.session_id, seq: attrs.seq}}
        else
          {:error, %Ecto.Changeset{}} ->
            {:ok, %{status: "duplicate", session_id: attrs.session_id, seq: attrs.seq}}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp upsert_player(game, attrs) do
    {:ok, player} =
      Players.upsert_from_event(game.id, %{
        install_id: attrs.install_id,
        player_id: attrs.player_id
      })

    player
  end

  defp normalize(game, payload) do
    session_id = payload["session_id"]
    install_id = payload["player_id"] || payload["install_id"]
    seq = parse_int(payload["seq"])
    frames = payload["frames"]
    started_at = parse_started_at(payload["started_at"])

    cond do
      not is_binary(session_id) or session_id == "" ->
        {:error, %{reason: "missing session_id"}}

      not is_binary(install_id) or install_id == "" ->
        {:error, %{reason: "missing player_id"}}

      not is_integer(seq) or seq < 0 ->
        {:error, %{reason: "invalid seq"}}

      not is_list(frames) ->
        {:error, %{reason: "frames must be a list"}}

      is_nil(started_at) ->
        {:error, %{reason: "invalid started_at"}}

      true ->
        {t_min, t_max} = frame_range(frames)

        {:ok,
         %{
           session_id: session_id,
           install_id: install_id,
           player_id: payload["player_id"],
           attempt_id: blank_to_nil(payload["attempt_id"]),
           map: blank_to_nil(payload["map"]),
           map_version: blank_to_nil(payload["map_version"]),
           seq: seq,
           started_at: started_at,
           frames: frames,
           t_min: t_min,
           t_max: t_max,
           viewport: map_or_empty(payload["viewport"]),
           bounds: normalize_bounds(payload),
           game_id: game.id
         }}
    end
  end

  defp normalize_bounds(payload) do
    bounds = map_or_empty(payload["bounds"])
    world = map_or_empty(payload["world"])

    cond do
      bounds != %{} ->
        bounds

      world != %{} ->
        %{
          "min_x" => 0,
          "min_y" => 0,
          "max_x" => world["w"] || world["width"],
          "max_y" => world["h"] || world["height"]
        }

      true ->
        %{}
    end
  end

  defp frame_range([]), do: {0, 0}

  defp frame_range(frames) do
    times =
      frames
      |> Enum.map(fn frame ->
        frame = stringify(frame)
        parse_int(frame["t"]) || 0
      end)

    {Enum.min(times), Enum.max(times)}
  end

  defp validate_size(raw) do
    if byte_size(raw) > @max_chunk_bytes, do: {:error, :too_large}, else: :ok
  end

  defp parse_started_at(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} ->
        {usec, _} = dt.microsecond
        %{dt | microsecond: {usec, 6}}

      _ ->
        nil
    end
  end

  defp parse_started_at(_), do: nil

  defp parse_int(value) when is_integer(value), do: value

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  defp stringify(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify(other), do: other

  defp map_or_empty(value) when is_map(value), do: stringify(value)
  defp map_or_empty(_), do: %{}

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: to_string(value)

  def frame_kinds, do: @frame_kinds

  defp put_session_time(frame, nil, _chunks), do: frame

  defp put_session_time(frame, origin, chunks) do
    seq = frame["seq"]
    chunk = Enum.find(chunks, &(&1.seq == seq))
    chunk_offset = chunk_offset_ms(chunk, origin)
    t = parse_int(frame["t"]) || 0
    Map.put(frame, "t", t + chunk_offset)
  end

  defp chunk_offset_ms(nil, _origin), do: 0

  defp chunk_offset_ms(%Chunk{started_at: started_at}, origin) do
    max(DateTime.diff(started_at, origin, :millisecond), 0)
  end
end
