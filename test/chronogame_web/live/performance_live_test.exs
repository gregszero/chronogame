defmodule ChronogameWeb.PerformanceLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Games, Performance}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "perf-live", platforms: ["android"]})

    {:ok, _} =
      Performance.ingest_batch(game, %{
        "samples" => [
          %{
            "sample_id" => Ecto.UUID.generate(),
            "install_id" => "live-perf",
            "session_id" => "s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "map_id" => "harbor",
            "window_ms" => 45_000,
            "fps_avg" => 55.0,
            "fps_p5" => 44.0,
            "fps_p1" => 33.0,
            "frame_ms_p95" => 22.0,
            "frame_ms_p99" => 30.0,
            "jank_count" => 1,
            "mem_static_peak_mb" => 410.0,
            "device_model" => "Pixel 8",
            "os_version" => "14",
            "device_tier" => "mid",
            "app_version" => "0.4.2",
            "platform" => "android"
          }
        ],
        "load_timings" => [
          %{
            "timing_id" => Ecto.UUID.generate(),
            "install_id" => "live-perf",
            "session_id" => "s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "kind" => "cold_start",
            "duration_ms" => 1600,
            "device_tier" => "mid",
            "app_version" => "0.4.2"
          },
          %{
            "timing_id" => Ecto.UUID.generate(),
            "install_id" => "live-perf",
            "session_id" => "s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "kind" => "map_load",
            "map_id" => "harbor",
            "duration_ms" => 900,
            "device_tier" => "mid",
            "app_version" => "0.4.2"
          }
        ]
      })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game}
  end

  test "performance page shows KPIs, maps, histograms, and tiers", %{conn: conn, game: game} do
    {:ok, view, html} = live(conn, ~p"/dashboard/games/#{game.slug}/performance")

    assert html =~ "Performance"
    assert has_element?(view, "#perf-kpis")
    assert has_element?(view, "#perf-filters")
    assert has_element?(view, "#perf-regressions")
    assert has_element?(view, "#perf-maps")
    assert has_element?(view, "#perf-fps-histogram")
    assert has_element?(view, "#perf-load-histogram")
    assert has_element?(view, "#perf-tiers")
    assert html =~ "Median FPS"
    assert html =~ "harbor"
    assert html =~ "mid"
  end

  test "anonymous users cannot open the performance page", %{game: game} do
    assert {:error, {:redirect, %{to: "/admins/log-in"}}} =
             live(build_conn(), ~p"/dashboard/games/#{game.slug}/performance")
  end
end
