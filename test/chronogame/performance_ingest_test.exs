defmodule Chronogame.PerformanceIngestTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.{Games, Performance, Players, Privacy, Repo}

  setup do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "perf-test", platforms: ["android"]})
    key = hd(game.api_keys).raw_key
    %{game: game, key: key}
  end

  test "accepts compact samples and load timings", %{conn: conn, key: key, game: game} do
    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/perf", %{
        samples: [sample()],
        load_timings: [timing("cold_start"), timing("map_load", %{"map_id" => "harbor"})]
      })

    body = json_response(conn, 202)
    assert body["accepted"] == 3
    assert body["rejected"] == 0

    %{rows: [[samples]]} =
      Repo.query!("SELECT COUNT(*) FROM perf_samples WHERE game_id = $1", [uuid(game.id)])

    %{rows: [[timings]]} =
      Repo.query!("SELECT COUNT(*) FROM load_timings WHERE game_id = $1", [uuid(game.id)])

    assert samples == 1
    assert timings == 2
  end

  test "is idempotent on sample_id", %{conn: conn, key: key} do
    payload = sample()

    first =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/perf", %{samples: [payload]})
      |> json_response(202)

    assert first["accepted"] == 1

    second =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/perf", %{samples: [payload]})
      |> json_response(202)

    assert second["duplicates"] == 1
  end

  test "drops opted-out players", %{conn: conn, key: key, game: game} do
    {:ok, _} = Players.set_opt_out(game.id, "opted-perf", true)

    body =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/perf", %{samples: [sample(%{"install_id" => "opted-perf"})]})
      |> json_response(202)

    assert body["opted_out"] == 1

    %{rows: [[count]]} =
      Repo.query!("SELECT COUNT(*) FROM perf_samples WHERE game_id = $1", [uuid(game.id)])

    assert count == 0
  end

  test "rejects per-frame windows and missing map_id on map_load", %{conn: conn, key: key} do
    body =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/perf", %{
        samples: [sample(%{"window_ms" => 16})],
        load_timings: [timing("map_load")]
      })
      |> json_response(202)

    assert body["rejected"] == 2
    assert Enum.any?(body["errors"], &(&1["reason"] =~ "window_ms"))
    assert Enum.any?(body["errors"], &(&1["reason"] =~ "map_id"))
  end

  test "routes perf_sample events away from the events hypertable", %{
    conn: conn,
    key: key,
    game: game
  } do
    metrics = sample() |> Map.drop(["sample_id"])

    event = %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "perf_sample",
      "install_id" => metrics["install_id"],
      "session_id" => metrics["session_id"],
      "timestamp" => metrics["timestamp"],
      "app_version" => metrics["app_version"],
      "platform" => metrics["platform"],
      "device_tier" => metrics["device_tier"],
      "device_model" => metrics["device_model"],
      "os_name" => metrics["os_name"],
      "os_version" => metrics["os_version"],
      "payload" => Map.drop(metrics, ["device_model", "os_name", "os_version"])
    }

    body =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [event]})
      |> json_response(202)

    assert body["accepted"] == 1

    %{rows: [[events]]} =
      Repo.query!("SELECT COUNT(*) FROM events WHERE game_id = $1", [uuid(game.id)])

    %{rows: [[samples]]} =
      Repo.query!("SELECT COUNT(*) FROM perf_samples WHERE game_id = $1", [uuid(game.id)])

    assert events == 0
    assert samples == 1

    player = Chronogame.Players.get_player_by_install(game.id, metrics["install_id"])
    assert player.device_model == "Pixel 8"
    assert player.os_name == "Android"
    assert player.os_version == "14"
  end

  test "dashboard excludes players who opted out after ingest", %{game: game} do
    {:ok, _} = Performance.ingest_batch(game, %{"samples" => [sample(%{"fps_avg" => 60.0})]})

    {:ok, _} =
      Performance.ingest_batch(game, %{
        "samples" => [
          sample(%{"install_id" => "later-opt", "fps_avg" => 12.0, "session_id" => "slow"})
        ]
      })

    before = Performance.dashboard(game.id, hours: 24)
    assert before.kpis.sample_count == 2

    {:ok, _} = Players.set_opt_out(game.id, "later-opt", true)
    after_opt = Performance.dashboard(game.id, hours: 24)
    assert after_opt.kpis.sample_count == 1
    assert after_opt.kpis.median_fps == 60.0
  end

  test "flags a degraded app version against the previous one", %{game: game} do
    for _ <- 1..6 do
      {:ok, _} =
        Performance.ingest_batch(game, %{
          "samples" => [
            sample(%{
              "app_version" => "0.4.2",
              "fps_avg" => 58.0,
              "session_id" => "old-#{System.unique_integer([:positive])}"
            })
          ],
          "load_timings" => [
            timing("cold_start", %{"app_version" => "0.4.2", "duration_ms" => 1200}),
            timing("map_load", %{
              "app_version" => "0.4.2",
              "map_id" => "harbor",
              "duration_ms" => 800
            })
          ]
        })
    end

    for _ <- 1..6 do
      {:ok, _} =
        Performance.ingest_batch(game, %{
          "samples" => [
            sample(%{
              "app_version" => "0.5.0",
              "map_id" => "observatory",
              "fps_avg" => 28.0,
              "mem_static_peak_mb" => 520.0,
              "session_id" => "new-#{System.unique_integer([:positive])}"
            })
          ],
          "load_timings" => [
            timing("cold_start", %{"app_version" => "0.5.0", "duration_ms" => 2400}),
            timing("map_load", %{
              "app_version" => "0.5.0",
              "map_id" => "observatory",
              "duration_ms" => 2200
            })
          ]
        })
    end

    data = Performance.dashboard(game.id, hours: 24)
    assert data.versions == ["0.5.0", "0.4.2"]
    assert data.regressions.current == "0.5.0"
    assert data.regressions.previous == "0.4.2"

    older = Performance.dashboard(game.id, hours: 24, app_version: "0.4.2")
    assert older.regressions.current == "0.4.2"
    assert older.regressions.previous == nil
    assert Enum.any?(data.regressions.flags, &(&1.id == "median_fps" and &1.degraded?))
    assert Enum.any?(data.maps, &(&1.map_id == "observatory"))
    assert data.tiers != []
  end

  test "privacy deletion removes performance rows", %{game: game} do
    install = "perf-delete"

    {:ok, _} =
      Performance.ingest_batch(game, %{"samples" => [sample(%{"install_id" => install})]})

    player = Players.get_player_by_install(game.id, install)
    assert {:ok, :deleted} = Privacy.delete_player_data(game.id, player.id)

    %{rows: [[count]]} =
      Repo.query!("SELECT COUNT(*) FROM perf_samples WHERE player_id = $1", [uuid(player.id)])

    assert count == 0
  end

  defp sample(overrides \\ %{}) do
    Map.merge(
      %{
        "sample_id" => Ecto.UUID.generate(),
        "install_id" => "perf-install",
        "session_id" => "perf-sess",
        "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
        "map_id" => "harbor",
        "window_ms" => 45_000,
        "fps_avg" => 57.5,
        "fps_p5" => 48.0,
        "fps_p1" => 36.0,
        "frame_ms_p95" => 21.0,
        "frame_ms_p99" => 29.0,
        "jank_count" => 2,
        "mem_static_avg_mb" => 400.0,
        "mem_static_peak_mb" => 430.0,
        "mem_video_avg_mb" => 180.0,
        "mem_video_peak_mb" => 195.0,
        "draw_calls_avg" => 800,
        "object_count_avg" => 2200,
        "device_model" => "Pixel 8",
        "os_name" => "Android",
        "os_version" => "14",
        "device_tier" => "mid",
        "platform" => "android",
        "app_version" => "0.5.0",
        "content_version" => "c3",
        "renderer" => "mobile",
        "resolution" => "1280x720"
      },
      overrides
    )
  end

  defp timing(kind, overrides \\ %{}) do
    Map.merge(
      %{
        "timing_id" => Ecto.UUID.generate(),
        "install_id" => "perf-install",
        "session_id" => "perf-sess",
        "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
        "kind" => kind,
        "duration_ms" => 1500,
        "device_model" => "Pixel 8",
        "os_name" => "Android",
        "os_version" => "14",
        "device_tier" => "mid",
        "platform" => "android",
        "app_version" => "0.5.0",
        "content_version" => "c3",
        "renderer" => "mobile",
        "resolution" => "1280x720"
      },
      overrides
    )
  end

  defp uuid(id) do
    {:ok, dumped} = Ecto.UUID.dump(id)
    dumped
  end
end
