defmodule Chronogame.Replays.Retention do
  @moduledoc """
  Daily replay retention.

  Raw chunks older than `REPLAY_RETENTION_DAYS` are deleted, including stored
  files. Sessions pinned by a crash, a bug report, or the admin toggle are kept
  for `REPLAY_PINNED_RETENTION_DAYS`. Heatmap points older than the raw window
  are rolled into an anonymized per-map grid before chunks are removed.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Repo
  alias Chronogame.Replays.Chunk
  alias Chronogame.Storage

  @default_days 30
  @default_pinned_days 90
  @batch_size 200

  def retention_days, do: config_days(:days, "REPLAY_RETENTION_DAYS", @default_days)

  def pinned_retention_days do
    max(
      config_days(:pinned_days, "REPLAY_PINNED_RETENTION_DAYS", @default_pinned_days),
      retention_days()
    )
  end

  def run(now \\ DateTime.utc_now()) do
    Chronogame.Heatmaps.rollup_anonymized!(DateTime.add(now, -retention_days(), :day))

    raw_cutoff = DateTime.add(now, -retention_days(), :day)
    pinned_cutoff = DateTime.add(now, -pinned_retention_days(), :day)

    deleted =
      delete_expired_chunks(raw_cutoff, pinned_cutoff)

    {:ok, %{deleted_chunks: deleted, raw_cutoff: raw_cutoff, pinned_cutoff: pinned_cutoff}}
  end

  def pinned?(game_id, session_id)
      when is_binary(game_id) and is_binary(session_id) and session_id != "" do
    manual_pin?(game_id, session_id) or crash_linked?(game_id, session_id) or
      bug_linked?(game_id, session_id)
  end

  def pinned?(_, _), do: false

  def manual_pin?(game_id, session_id) do
    Repo.exists?(
      from p in "replay_session_pins",
        where:
          p.game_id == type(^game_id, Ecto.UUID) and p.session_id == ^session_id and
            p.pinned == true
    )
  end

  def pin_status(game_id, session_id) do
    %{
      pinned: pinned?(game_id, session_id),
      manual: manual_pin?(game_id, session_id),
      crash: crash_linked?(game_id, session_id),
      bug: bug_linked?(game_id, session_id)
    }
  end

  def set_manual_pin(game_id, session_id, pinned?)
      when is_binary(session_id) and session_id != "" and is_boolean(pinned?) do
    now = DateTime.utc_now(:second)

    Repo.insert_all(
      "replay_session_pins",
      [
        %{
          id: dump_uuid(Ecto.UUID.generate()),
          game_id: dump_uuid(game_id),
          session_id: session_id,
          pinned: pinned?,
          inserted_at: now,
          updated_at: now
        }
      ],
      on_conflict: [set: [pinned: pinned?, updated_at: now]],
      conflict_target: [:game_id, :session_id]
    )

    {:ok, pin_status(game_id, session_id)}
  end

  defp delete_expired_chunks(raw_cutoff, pinned_cutoff) do
    raw_cutoff
    |> expired_chunks(pinned_cutoff)
    |> Enum.chunk_every(@batch_size)
    |> Enum.reduce(0, fn batch, acc ->
      Enum.each(batch, fn chunk -> Storage.delete(chunk.storage_key) end)
      ids = Enum.map(batch, & &1.id)
      {count, _} = Repo.delete_all(from c in Chunk, where: c.id in ^ids)
      acc + count
    end)
  end

  defp expired_chunks(raw_cutoff, pinned_cutoff) do
    chunks =
      Repo.all(
        from c in Chunk,
          where: c.started_at < ^raw_cutoff,
          select: %{
            id: c.id,
            game_id: c.game_id,
            session_id: c.session_id,
            started_at: c.started_at,
            storage_key: c.storage_key
          }
      )

    pinned = pinned_session_set(chunks)

    Enum.filter(chunks, fn chunk ->
      key = {chunk.game_id, chunk.session_id}

      cond do
        DateTime.compare(chunk.started_at, pinned_cutoff) == :lt -> true
        MapSet.member?(pinned, key) -> false
        true -> true
      end
    end)
  end

  defp pinned_session_set([]), do: MapSet.new()

  defp pinned_session_set(chunks) do
    pairs = chunks |> Enum.map(&{&1.game_id, &1.session_id}) |> Enum.uniq()
    game_ids = pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    session_ids = pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    manual =
      Repo.all(
        from p in "replay_session_pins",
          where:
            p.game_id in ^Enum.map(game_ids, &dump_uuid/1) and p.session_id in ^session_ids and
              p.pinned == true,
          select: {p.game_id, p.session_id}
      )

    crashes =
      Repo.all(
        from c in Chronogame.Crashes.CrashEvent,
          where:
            c.game_id in ^game_ids and c.session_id in ^session_ids and not is_nil(c.issue_id),
          select: {c.game_id, c.session_id}
      )

    bugs =
      Repo.all(
        from f in Chronogame.Feedback.Entry,
          where: f.game_id in ^game_ids and f.kind == "bug" and f.session_id in ^session_ids,
          select: {f.game_id, f.session_id}
      )

    (manual ++ crashes ++ bugs)
    |> Enum.map(fn {game_id, session_id} -> {normalize_id(game_id), session_id} end)
    |> MapSet.new()
  end

  defp crash_linked?(game_id, session_id) do
    Repo.exists?(
      from c in Chronogame.Crashes.CrashEvent,
        where: c.game_id == ^game_id and c.session_id == ^session_id and not is_nil(c.issue_id)
    )
  end

  defp bug_linked?(game_id, session_id) do
    Repo.exists?(
      from f in Chronogame.Feedback.Entry,
        where: f.game_id == ^game_id and f.kind == "bug" and f.session_id == ^session_id
    )
  end

  defp config_days(key, env_name, default) do
    configured =
      case Application.get_env(:chronogame, __MODULE__, []) |> Keyword.get(key) do
        n when is_integer(n) and n > 0 -> n
        _ -> parse_days(System.get_env(env_name), default)
      end

    max(configured, 1)
  end

  defp parse_days(nil, default), do: default
  defp parse_days("", default), do: default

  defp parse_days(value, default) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end

  defp normalize_id(id) when is_binary(id) and byte_size(id) == 16 do
    {:ok, uuid} = Ecto.UUID.load(id)
    uuid
  end

  defp normalize_id(id), do: id

  defp dump_uuid(nil), do: nil

  defp dump_uuid(value) when is_binary(value) and byte_size(value) == 16, do: value

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
