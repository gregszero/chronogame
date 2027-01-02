defmodule ChronogameWeb.DashboardNavLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Crashes, Feedback, Games, Players}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "nav-loupe", platforms: ["android"]})

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "session_start",
            "install_id" => "nav-player",
            "session_id" => "nav-session",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "payload" => %{}
          }
        ]
      })

    {:ok, _} =
      Feedback.create(game, %{
        "install_id" => "nav-player",
        "kind" => "idea",
        "text" => "Add a night mode"
      })

    {:ok, _} =
      Crashes.ingest_event(game, %{
        "event_id" => "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
        "platform" => "android",
        "user" => %{"id" => "nav-player"},
        "exception" => %{
          "values" => [%{"type" => "NavCrash", "value" => "sidebar badge"}]
        }
      })

    player = Players.get_player_by_install(game.id, "nav-player")
    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game, player: player}
  end

  test "game dashboard renders grouped nav, switcher, badges, and mobile toggle", %{
    conn: conn,
    game: game
  } do
    {:ok, view, _html} = live(conn, ~p"/dashboard/games/#{game.slug}")

    assert has_element?(view, "#dashboard-sidebar")
    assert has_element?(view, "#game-switcher")
    assert has_element?(view, "#mobile-nav-toggle")
    assert has_element?(view, "#mobile-nav-open")
    assert has_element?(view, "#nav-group-players")
    assert has_element?(view, "#nav-group-sessions")
    assert has_element?(view, "#nav-group-gameplay")
    assert has_element?(view, "#nav-group-quality")
    assert has_element?(view, "#nav-group-growth")
    assert has_element?(view, "#nav-group-settings")
    assert has_element?(view, "#nav-players-directory")
    assert has_element?(view, "#nav-maps")
    assert has_element?(view, "#nav-explorer")
    assert has_element?(view, "#nav-issues")
    assert has_element?(view, "#nav-performance")
    assert has_element?(view, "#nav-experiments")
    assert has_element?(view, "#nav-game-settings")
    assert has_element?(view, "#nav-mcp-tokens")
    assert has_element?(view, "#nav-admin")
    assert has_element?(view, "#nav-feedback-unread-count")
    assert has_element?(view, "#nav-issues-open-count")
    refute has_element?(view, "#dashboard-breadcrumbs")
  end

  test "all-games dashboard hides game-only destinations", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/dashboard")

    assert has_element?(view, "#nav-overview")
    assert has_element?(view, "#nav-events")
    assert has_element?(view, "#nav-group-gameplay")
    assert has_element?(view, "#nav-games")
    refute has_element?(view, "#nav-players-directory")
    refute has_element?(view, "#nav-game-settings")
    assert has_element?(view, "#game-switcher")
  end

  test "marks the current page active, including nested player routes", %{
    conn: conn,
    game: game,
    player: player
  } do
    {:ok, overview, _} = live(conn, ~p"/dashboard/games/#{game.slug}")
    assert has_element?(overview, "#nav-overview[aria-current=page]")
    refute has_element?(overview, "#nav-players-overview[aria-current=page]")

    {:ok, players, _} = live(conn, ~p"/dashboard/games/#{game.slug}/players")
    assert has_element?(players, "#nav-players-overview[aria-current=page]")
    refute has_element?(players, "#nav-players-directory[aria-current=page]")

    {:ok, directory, _} = live(conn, ~p"/dashboard/games/#{game.slug}/players/directory")
    assert has_element?(directory, "#nav-players-directory[aria-current=page]")

    {:ok, profile, _} = live(conn, ~p"/dashboard/games/#{game.slug}/players/#{player.id}")
    assert has_element?(profile, "#nav-players-directory[aria-current=page]")
    refute has_element?(profile, "#nav-players-overview[aria-current=page]")

    {:ok, sessions, _} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions")
    assert has_element?(sessions, "#nav-sessions[aria-current=page]")

    {:ok, session, _} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions/nav-session")
    assert has_element?(session, "#nav-sessions[aria-current=page]")
  end

  test "page titles and breadcrumbs match the menu labels", %{conn: conn, game: game} do
    {:ok, view, html} = live(conn, ~p"/dashboard/games/#{game.slug}/players/directory")
    assert html =~ "Directory"
    assert has_element?(view, "#dashboard-breadcrumbs", "Players")
    assert has_element?(view, "#dashboard-breadcrumbs", "Directory")

    {:ok, maps, maps_html} = live(conn, ~p"/dashboard/games/#{game.slug}/maps")
    assert maps_html =~ "Maps/Heatmaps"
    assert has_element?(maps, "#nav-maps[aria-current=page]")
  end
end
