defmodule Chronogame.HeatmapsTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Games, Heatmaps, Maps, Players, Privacy, Replays}

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
       )

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "heatmap-game", platforms: ["android", "ios"]})

    {:ok, _} =
      Maps.put_map(game, "harbor", @png, "image/png", %{
        "version" => "c3",
        "name" => "Harbor",
        "bounds" => %{"min_x" => -10, "min_y" => 0, "max_x" => 10, "max_y" => 20}
      })

    %{game: game}
  end

  test "extracts taps, hints, finds, and stuck points from replay frames" do
    points = Heatmaps.extract_replay_points(sample_frames())

    assert Enum.any?(points, &(&1.kind == "tap"))
    assert Enum.any?(points, &(&1.kind == "hint" and &1.obj == "lantern"))
    assert Enum.any?(points, &(&1.kind == "found" and &1.obj == "lantern"))
    assert Enum.any?(points, &(&1.kind == "stuck"))
  end

  test "maps world coordinates onto north-up image pixels" do
    bounds = %{min_x: -10.0, min_y: 0.0, max_x: 10.0, max_y: 20.0}
    assert Heatmaps.world_to_pixel(-10.0, 0.0, bounds, 200, 100) == {0.0, 0.0}
    assert Heatmaps.world_to_pixel(10.0, 20.0, bounds, 200, 100) == {200.0, 100.0}
    {px, py} = Heatmaps.world_to_pixel(0.0, 10.0, bounds, 200, 100)
    assert_in_delta px, 100.0, 0.001
    assert_in_delta py, 50.0, 0.001
  end

  test "a point near min_y lands near the image top" do
    bounds = %{min_x: -10.0, min_y: 0.0, max_x: 10.0, max_y: 20.0}
    {_px, py} = Heatmaps.world_to_pixel(0.0, 0.2, bounds, 200, 100)
    assert py < 5.0
  end

  test "aggregates replay taps into a grid and filters by version and platform", %{game: game} do
    ingest_session(game, "android-player", "android", "c3", sample_frames())
    ingest_session(game, "ios-player", "ios", "c2", sample_frames())

    all = Heatmaps.aggregate(game.id, "harbor", from: days_ago(2), to: days_from_now(1))
    assert all.cols > 0
    assert Enum.any?(all.cells, &(&1.kind == "tap" and &1.weight > 0))
    assert all.totals["tap"] > 0

    android =
      Heatmaps.aggregate(game.id, "harbor",
        from: days_ago(2),
        to: days_from_now(1),
        platform: "android"
      )

    c3 =
      Heatmaps.aggregate(game.id, "harbor",
        from: days_ago(2),
        to: days_from_now(1),
        map_version: "c3"
      )

    assert android.totals["tap"] < all.totals["tap"]
    assert c3.totals["tap"] < all.totals["tap"]
    assert android.totals["tap"] > 0
  end

  test "excludes opted-out and deleted players", %{game: game} do
    ingest_session(game, "kept-player", "android", "c3", sample_frames())
    ingest_session(game, "opt-player", "android", "c3", sample_frames())
    {:ok, _} = Players.set_opt_out(game.id, "opt-player", true)

    after_opt = Heatmaps.aggregate(game.id, "harbor", from: days_ago(2), to: days_from_now(1))
    kept_only = after_opt.totals["tap"]

    ingest_session(game, "gone-player", "ios", "c3", sample_frames())
    player = Players.get_player_by_install(game.id, "gone-player")
    assert {:ok, :deleted} = Privacy.delete_player_data(game.id, player.id)

    after_delete = Heatmaps.aggregate(game.id, "harbor", from: days_ago(2), to: days_from_now(1))
    assert after_delete.totals["tap"] == kept_only
  end

  test "records hint_used events that include coordinates", %{game: game} do
    {:ok, _} =
      Chronogame.Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "hint_used",
            "install_id" => "event-player",
            "session_id" => "event-sess",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "content_version" => "c3",
            "payload" => %{
              "map" => "harbor",
              "target" => "lantern",
              "x" => 1.5,
              "y" => 8.0
            }
          }
        ]
      })

    heatmap = Heatmaps.aggregate(game.id, "harbor", from: days_ago(1), to: days_from_now(1))
    assert heatmap.totals["hint"] >= 1
  end

  defp ingest_session(game, install, platform, version, frames) do
    {:ok, _} =
      Players.upsert_from_event(game.id, %{install_id: install, platform: platform})

    started = DateTime.utc_now() |> DateTime.add(-3600, :second)

    chunk = %{
      "session_id" => "#{install}-sess",
      "player_id" => install,
      "map" => "harbor",
      "map_version" => version,
      "seq" => 0,
      "started_at" => DateTime.to_iso8601(started),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => %{"min_x" => -10, "min_y" => 0, "max_x" => 10, "max_y" => 20},
      "frames" => frames
    }

    {:ok, %{status: "accepted"}} = Replays.ingest_chunk(game, chunk, Jason.encode!(chunk))
  end

  defp sample_frames do
    taps =
      for n <- 0..5 do
        %{
          "t" => 500 + n * 200,
          "k" => "tap",
          "x" => 4.0 + n * 0.05,
          "y" => 6.0,
          "sx" => 100,
          "sy" => 100,
          "r" => "wrong"
        }
      end

    [
      %{"t" => 0, "k" => "cam", "x" => 1.0, "y" => 8.0, "zoom" => 1.0, "yaw" => 0},
      %{"t" => 40, "k" => "focus", "on" => true}
    ] ++
      taps ++
      [
        %{"t" => 9_200, "k" => "hint", "target" => "lantern", "x" => 1.5, "y" => 8.0},
        %{"t" => 9_400, "k" => "focus", "on" => false},
        %{
          "t" => 9_800,
          "k" => "tap",
          "x" => 1.5,
          "y" => 8.0,
          "sx" => 120,
          "sy" => 140,
          "r" => "found",
          "obj" => "lantern"
        },
        %{"t" => 10_000, "k" => "found", "obj" => "lantern", "x" => 1.5, "y" => 8.0}
      ]
  end

  defp days_ago(n), do: DateTime.add(DateTime.utc_now(), -n, :day)
  defp days_from_now(n), do: DateTime.add(DateTime.utc_now(), n, :day)
end
