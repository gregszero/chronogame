defmodule ChronogameWeb.SessionLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Games, Replays}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "session-live", platforms: ["android"]})

    start = DateTime.utc_now() |> DateTime.add(-30, :second)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "session_started",
            "install_id" => "live-session-install",
            "session_id" => "live-sess",
            "timestamp" => DateTime.to_iso8601(start),
            "platform" => "android",
            "payload" => %{}
          },
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "hint_used",
            "install_id" => "live-session-install",
            "session_id" => "live-sess",
            "timestamp" => start |> DateTime.add(8, :second) |> DateTime.to_iso8601(),
            "platform" => "android",
            "payload" => %{
              "attempt_id" => "att-1",
              "map" => "harbor",
              "target" => "grandma",
              "source" => "wallet",
              "balance" => 1
            }
          }
        ]
      })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game}
  end

  test "sessions list links to the session page", %{conn: conn, game: game} do
    {:ok, _lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions")
    assert html =~ "live-sess"
    assert html =~ "harbor"
  end

  test "session page shows summary, grouped timeline, and playback controls", %{
    conn: conn,
    game: game
  } do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions/live-sess")
    assert html =~ "live-session-install"
    assert html =~ "hint_used"
    assert html =~ "map=harbor"
    assert html =~ "target=grandma"
    assert html =~ "Play"
    assert html =~ "No replay is stored for this session"

    html = lv |> element("#session-play") |> render_click()
    assert html =~ "Pause"

    html = lv |> element("button", "hint_used") |> render_click()
    assert html =~ "attempt_id"
  end

  test "session page can pin and unpin a replay for investigation", %{conn: conn, game: game} do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions/live-sess")
    assert html =~ "Keep for investigation"
    refute Chronogame.Replays.Retention.manual_pin?(game.id, "live-sess")

    html = lv |> element("#keep-for-investigation") |> render_click()
    assert html =~ "Stop keeping"
    assert Chronogame.Replays.Retention.manual_pin?(game.id, "live-sess")

    html = lv |> element("#keep-for-investigation") |> render_click()
    assert html =~ "Keep for investigation"
    refute Chronogame.Replays.Retention.manual_pin?(game.id, "live-sess")
  end

  test "replay session page exposes the readable player chrome", %{conn: conn, game: game} do
    start = DateTime.utc_now() |> DateTime.add(-20, :second)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "session_started",
            "install_id" => "readable-replay-install",
            "session_id" => "readable-replay",
            "timestamp" => DateTime.to_iso8601(start),
            "platform" => "android",
            "payload" => %{}
          }
        ]
      })

    payload = %{
      "session_id" => "readable-replay",
      "player_id" => "readable-replay-install",
      "attempt_id" => "att-1",
      "map" => "harbor",
      "map_version" => "c3",
      "seq" => 0,
      "started_at" => DateTime.to_iso8601(start),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => %{"min_x" => -10, "min_y" => 2, "max_x" => 12, "max_y" => 20},
      "frames" => [
        %{"t" => 0, "k" => "state", "screen" => "case"},
        %{"t" => 200, "k" => "cam", "x" => 0.5, "y" => 10.0, "zoom" => 80, "yaw" => 0},
        %{"t" => 40_000, "k" => "found", "obj" => "police_officer", "x" => 1.0, "y" => 9.5}
      ]
    }

    {:ok, %{status: "accepted"}} = Replays.ingest_chunk(game, payload, Jason.encode!(payload))

    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions/readable-replay")
    assert has_element?(lv, "#replay-player")
    assert has_element?(lv, "#replay-feed")
    assert has_element?(lv, "#replay-follow")
    assert html =~ "Overview"
    assert html =~ "Found Police Officer"
    assert html =~ "Skip idle"
    refute html =~ "Follow camera"
  end

  test "live stream session ids link to the session page", %{conn: conn, game: game} do
    {:ok, _lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/events")
    assert html =~ "/dashboard/games/#{game.slug}/sessions/live-sess"
  end
end
