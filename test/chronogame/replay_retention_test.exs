defmodule Chronogame.ReplayRetentionTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Crashes, Feedback, Games, Heatmaps, Players, Replays, Repo, Storage}
  alias Chronogame.Replays.Retention
  alias Chronogame.Workers.ReplayRetentionWorker

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "retention-game", platforms: ["android"]})

    %{game: game}
  end

  test "first run deletes nothing when every replay is from today", %{game: game} do
    ingest_chunk(game, "today-sess", DateTime.utc_now())

    assert {:ok, %{deleted_chunks: 0}} = Retention.run()
    assert length(Replays.list_chunks(game.id, "today-sess")) == 1
    assert {:ok, _} = Storage.get(hd(Replays.list_chunks(game.id, "today-sess")).storage_key)
  end

  test "worker first run is safe on current data", %{game: game} do
    ingest_chunk(game, "worker-sess", DateTime.utc_now())
    assert :ok = ReplayRetentionWorker.perform(%Oban.Job{args: %{}})
    assert length(Replays.list_chunks(game.id, "worker-sess")) == 1
  end

  test "deletes unpinned chunks older than 30 days and their files", %{game: game} do
    old = DateTime.add(DateTime.utc_now(), -31, :day)
    ingest_chunk(game, "old-sess", old)
    chunk = hd(Replays.list_chunks(game.id, "old-sess"))

    assert {:ok, %{deleted_chunks: 1}} = Retention.run()
    assert Replays.list_chunks(game.id, "old-sess") == []
    assert {:error, _} = Storage.get(chunk.storage_key)
  end

  test "keeps crash-linked, bug-linked, and manually pinned sessions for 90 days", %{game: game} do
    kept_at = DateTime.add(DateTime.utc_now(), -40, :day)
    expired_at = DateTime.add(DateTime.utc_now(), -91, :day)

    ingest_chunk(game, "crash-sess", kept_at)
    ingest_chunk(game, "bug-sess", kept_at)
    ingest_chunk(game, "manual-sess", kept_at)
    ingest_chunk(game, "expired-pin-sess", expired_at)

    {:ok, _} =
      Crashes.ingest_event(game, %{
        "event_id" => "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "timestamp" => DateTime.to_iso8601(kept_at),
        "platform" => "other",
        "tags" => %{"chronogame.session_id" => "crash-sess"},
        "exception" => %{"values" => [%{"type" => "Error", "value" => "boom"}]}
      })

    {:ok, _} =
      Feedback.create(game, %{
        "install_id" => "bug-player",
        "kind" => "bug",
        "text" => "hitch",
        "session_id" => "bug-sess"
      })

    {:ok, _} = Retention.set_manual_pin(game.id, "manual-sess", true)
    {:ok, _} = Retention.set_manual_pin(game.id, "expired-pin-sess", true)

    assert Retention.pinned?(game.id, "crash-sess")
    assert Retention.pinned?(game.id, "bug-sess")
    assert Retention.pinned?(game.id, "manual-sess")

    assert {:ok, %{deleted_chunks: 1}} = Retention.run()
    assert length(Replays.list_chunks(game.id, "crash-sess")) == 1
    assert length(Replays.list_chunks(game.id, "bug-sess")) == 1
    assert length(Replays.list_chunks(game.id, "manual-sess")) == 1
    assert Replays.list_chunks(game.id, "expired-pin-sess") == []
  end

  test "manual unpin returns a session to the 30 day window", %{game: game} do
    old = DateTime.add(DateTime.utc_now(), -40, :day)
    ingest_chunk(game, "unpin-sess", old)
    {:ok, _} = Retention.set_manual_pin(game.id, "unpin-sess", true)
    {:ok, _} = Retention.set_manual_pin(game.id, "unpin-sess", false)

    refute Retention.pinned?(game.id, "unpin-sess")
    assert {:ok, %{deleted_chunks: 1}} = Retention.run()
    assert Replays.list_chunks(game.id, "unpin-sess") == []
  end

  test "heatmap reads the anonymized grid for data older than 30 days", %{game: game} do
    old = DateTime.add(DateTime.utc_now(), -40, :day)
    ingest_chunk(game, "heat-sess", old, heatmap_frames())

    cutoff = DateTime.add(DateTime.utc_now(), -30, :day)
    assert :ok = Heatmaps.rollup_anonymized!(cutoff)

    %{rows: [[grid_rows]]} = Repo.query!("SELECT COUNT(*) FROM heatmap_grid_daily")
    assert grid_rows > 0

    Repo.query!("DELETE FROM heatmap_points WHERE game_id = $1", [uuid(game.id)])

    heatmap =
      Heatmaps.aggregate(game.id, "harbor",
        from: DateTime.add(old, -1, :day),
        to: DateTime.add(old, 1, :day),
        bounds: %{min_x: -10.0, min_y: 0.0, max_x: 10.0, max_y: 20.0}
      )

    assert heatmap.totals["tap"] > 0
    refute inspect(heatmap.cells) =~ "heat-sess"
  end

  defp ingest_chunk(game, session_id, started_at, frames \\ default_frames()) do
    {:ok, _} =
      Players.upsert_from_event(game.id, %{
        install_id: "#{session_id}-player",
        platform: "android"
      })

    chunk = %{
      "session_id" => session_id,
      "player_id" => "#{session_id}-player",
      "map" => "harbor",
      "map_version" => "c3",
      "seq" => 0,
      "started_at" => DateTime.to_iso8601(started_at),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => %{"min_x" => -10, "min_y" => 0, "max_x" => 10, "max_y" => 20},
      "frames" => frames
    }

    {:ok, %{status: "accepted"}} = Replays.ingest_chunk(game, chunk, Jason.encode!(chunk))
  end

  defp default_frames do
    [%{"t" => 0, "k" => "cam", "x" => 1.0, "y" => 8.0, "zoom" => 1.0, "yaw" => 0}]
  end

  defp heatmap_frames do
    [
      %{"t" => 100, "k" => "tap", "x" => 1.2, "y" => 8.1, "sx" => 10, "sy" => 10, "r" => "wrong"},
      %{"t" => 200, "k" => "hint", "target" => "lantern", "x" => 1.5, "y" => 8.0},
      %{"t" => 300, "k" => "found", "obj" => "lantern", "x" => 1.5, "y" => 8.0}
    ]
  end

  defp uuid(id) do
    {:ok, dumped} = Ecto.UUID.dump(id)
    dumped
  end
end
