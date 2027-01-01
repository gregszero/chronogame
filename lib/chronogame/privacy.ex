defmodule Chronogame.Privacy do
  @moduledoc """
  Player deletion / anonymization, including raw events in compressed chunks.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Players
  alias Chronogame.Players.Player
  alias Chronogame.Storage
  alias Chronogame.Workers.PlayerDeletionWorker

  def request_deletion(game, install_id) when is_binary(install_id) do
    case Players.get_player_by_install(game.id, install_id) do
      nil ->
        {:error, :not_found}

      player ->
        %{game_id: game.id, player_id: player.id, install_id: install_id}
        |> PlayerDeletionWorker.new()
        |> Oban.insert()
    end
  end

  def delete_player_data(game_id, player_id) do
    player = Repo.get_by(Player, id: player_id, game_id: game_id)

    if is_nil(player) do
      {:error, :not_found}
    else
      delete_events_batched(game_id, player_id, player.install_id)
      Chronogame.Performance.delete_player_rows(game_id, player_id, player.install_id)
      delete_crash_data(game_id, player_id, player.install_id)
      delete_feedback(game_id, player_id)
      Chronogame.Replays.delete_player_replays(game_id, player_id, player.install_id)
      Chronogame.Heatmaps.delete_player_points(game_id, player_id, player.install_id)
      Chronogame.Experiments.delete_player_data(game_id, player.install_id)
      delete_sessions(player_id)
      Chronogame.Analytics.FirstSeen.delete_player(game_id, player_id)
      anonymize_player(player)
      {:ok, :deleted}
    end
  end

  defp delete_events_batched(game_id, player_id, install_id) do
    # Hypertables may store older rows in compressed chunks. Timescale 2.11+
    # can DELETE from compressed chunks; we still batch by day and filter on
    # game_id (the compression segmentby column) to keep decompression small.
    %{rows: rows} =
      Repo.query!(
        """
        SELECT DISTINCT time_bucket(INTERVAL '1 day', time) AS bucket
        FROM events
        WHERE game_id = $1::uuid AND (player_id = $2::uuid OR install_id = $3)
        ORDER BY bucket
        """,
        [dump_uuid(game_id), dump_uuid(player_id), install_id]
      )

    Enum.each(rows, fn [bucket] ->
      Repo.query!(
        """
        DELETE FROM events
        WHERE game_id = $1::uuid
          AND (player_id = $2::uuid OR install_id = $3)
          AND time >= $4
          AND time < $4 + INTERVAL '1 day'
        """,
        [dump_uuid(game_id), dump_uuid(player_id), install_id, bucket]
      )
    end)

    :ok
  end

  defp delete_crash_data(game_id, player_id, install_id) do
    events =
      Repo.all(
        from e in Chronogame.Crashes.CrashEvent,
          where: e.game_id == ^game_id and e.player_id == ^player_id,
          select: {e.id, e.attachments}
      )

    Enum.each(events, fn {_id, attachments} ->
      Enum.each(List.wrap(attachments), fn
        %{"key" => key} when is_binary(key) -> Storage.delete(key)
        _ -> :ok
      end)
    end)

    Repo.delete_all(
      from e in Chronogame.Crashes.CrashEvent,
        where: e.game_id == ^game_id and e.player_id == ^player_id
    )

    if install_id do
      Repo.query!(
        "DELETE FROM crash_issue_users WHERE user_key = $1",
        [install_id]
      )
    end

    :ok
  end

  defp delete_feedback(game_id, player_id) do
    entries =
      Repo.all(
        from f in Chronogame.Feedback.Entry,
          where: f.game_id == ^game_id and f.player_id == ^player_id
      )

    Enum.each(entries, fn entry ->
      if entry.screenshot_key, do: Storage.delete(entry.screenshot_key)
    end)

    Repo.delete_all(
      from f in Chronogame.Feedback.Entry,
        where: f.game_id == ^game_id and f.player_id == ^player_id
    )
  end

  defp delete_sessions(player_id) do
    Repo.delete_all(from s in Chronogame.Players.Session, where: s.player_id == ^player_id)
  end

  defp anonymize_player(player) do
    token = "deleted-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

    player
    |> Player.changeset(%{
      install_id: token,
      external_player_id: nil,
      platform: nil,
      app_version: nil,
      content_version: nil,
      device_tier: nil,
      device_model: nil,
      device_type: nil,
      os_name: nil,
      os_version: nil,
      locale: nil,
      analytics_opt_out: true,
      anonymized_at: DateTime.utc_now(:second)
    })
    |> Repo.update()
  end

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
