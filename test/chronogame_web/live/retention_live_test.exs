defmodule ChronogameWeb.RetentionLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.Analytics.RetentionSimulator
  alias Chronogame.Games

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "loupe-retention", platforms: ["android", "ios"]})

    as_of = Date.utc_today()
    install_on = Date.add(as_of, -10)

    RetentionSimulator.insert_fixture_player(game, %{
      install_id: "live-a",
      install_on: install_on,
      platform: "android",
      locale: "en-US",
      events: [
        %{day: install_on, name: "session_start"},
        %{day: Date.add(install_on, 1), name: "heartbeat"},
        %{day: Date.add(install_on, 7), name: "heartbeat"}
      ]
    })

    RetentionSimulator.insert_fixture_player(game, %{
      install_id: "live-b",
      install_on: install_on,
      platform: "ios",
      locale: "pt-BR",
      events: [%{day: install_on, name: "session_start"}]
    })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game, install_on: install_on}
  end

  test "retention page shows triangle, curve, and filters", %{
    conn: conn,
    game: game,
    install_on: install_on
  } do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/retention")
    assert html =~ "Cohort retention"
    assert has_element?(lv, "#retention-filters")
    assert has_element?(lv, "#retention-triangle")
    assert has_element?(lv, "#retention-curve")
    assert has_element?(lv, "#retention-summary")
    assert has_element?(lv, "#cohort-#{Date.to_iso8601(install_on)}")
    assert has_element?(lv, "#retention-country")
  end

  test "platform filter updates the cohort triangle", %{conn: conn, game: game} do
    {:ok, lv, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/retention")

    html =
      lv
      |> element("#retention-filters")
      |> render_change(%{"platform" => "ios", "grain" => "day", "mode" => "classic"})

    assert html =~ "Cohort triangle"
    assert has_element?(lv, "#retention-platform")
  end

  test "rolling mode and weekly grain are selectable", %{conn: conn, game: game} do
    {:ok, lv, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/retention")

    html =
      lv
      |> element("#retention-filters")
      |> render_change(%{"mode" => "rolling", "grain" => "week"})

    assert html =~ "Rolling"
    assert html =~ "Week of"
  end
end
