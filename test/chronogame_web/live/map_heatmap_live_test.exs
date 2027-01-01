defmodule ChronogameWeb.MapHeatmapLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Games, Maps, Players, Replays}

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
       )

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "heatmap-live", platforms: ["android", "ios"]})

    {:ok, _} =
      Maps.put_map(game, "harbor", @png, "image/png", %{
        "version" => "c3",
        "name" => "Harbor",
        "bounds" => %{"min_x" => -10, "min_y" => 0, "max_x" => 10, "max_y" => 20}
      })

    {:ok, _} = Players.upsert_from_event(game.id, %{install_id: "live-map", platform: "android"})

    chunk = %{
      "session_id" => "live-map-sess",
      "player_id" => "live-map",
      "map" => "harbor",
      "map_version" => "c3",
      "seq" => 0,
      "started_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => %{"min_x" => -10, "min_y" => 0, "max_x" => 10, "max_y" => 20},
      "frames" => [
        %{
          "t" => 100,
          "k" => "tap",
          "x" => 1.2,
          "y" => 8.1,
          "sx" => 640,
          "sy" => 360,
          "r" => "wrong"
        },
        %{"t" => 200, "k" => "hint", "target" => "lantern", "x" => 1.5, "y" => 8.0},
        %{"t" => 300, "k" => "found", "obj" => "lantern", "x" => 1.5, "y" => 8.0}
      ]
    }

    {:ok, _} = Replays.ingest_chunk(game, chunk, Jason.encode!(chunk))

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game}
  end

  test "maps index links to a map heatmap page", %{conn: conn, game: game} do
    {:ok, lv, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/maps")
    assert has_element?(lv, "a[href='/dashboard/games/#{game.slug}/maps/harbor']")
  end

  test "map page shows heatmap canvas, filters, and layer toggles", %{conn: conn, game: game} do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/maps/harbor")
    assert html =~ "Harbor"
    assert has_element?(lv, "#map-heatmap")
    assert has_element?(lv, "#heatmap-canvas")
    assert has_element?(lv, "#heatmap-filters")
    assert has_element?(lv, "#layer-tap")
    assert has_element?(lv, "#layer-hint")
    assert has_element?(lv, "#layer-found")
    assert has_element?(lv, "#layer-stuck")

    html =
      lv
      |> form("#heatmap-filters", heatmap: %{platform: "android", map_version: "c3"})
      |> render_change()

    assert html =~ "Harbor"

    html = lv |> element("#layer-stuck") |> render_click()
    assert html =~ "Stuck points"
  end

  test "map page falls back to a grid when no image exists", %{conn: conn, game: game} do
    {:ok, _lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/maps/observatory")
    assert html =~ "no image uploaded, drawing a grid"
    assert html =~ "heatmap-canvas"
  end
end
