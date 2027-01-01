defmodule ChronogameWeb.PlayersLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Games}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "loupe-players", platforms: ["android", "ios"]})

    ingest(game, "android-player", %{
      "platform" => "android",
      "device_tier" => "high",
      "device_model" => "Pixel 8",
      "os_name" => "Android",
      "os_version" => "14",
      "app_version" => "0.5.0",
      "content_version" => "c3"
    })

    ingest(game, "ios-player", %{
      "platform" => "ios",
      "device_tier" => "mid",
      "device_model" => "iPhone 12",
      "os_name" => "iOS",
      "os_version" => "16.7",
      "app_version" => "0.4.2",
      "content_version" => "c2"
    })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game}
  end

  test "players dashboard shows unique counts and breakdowns", %{conn: conn, game: game} do
    {:ok, view, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/players")

    assert has_element?(view, "#players-range")
    assert has_element?(view, "#players-version-trend")
    assert has_element?(view, "#breakdown-device")
    assert has_element?(view, "#breakdown-platform")
    assert has_element?(view, "#breakdown-os")
    assert has_element?(view, "#breakdown-app-version")
    assert has_element?(view, "#breakdown-content-version")
    assert has_element?(view, "#breakdown-device-pixel-8")
    assert has_element?(view, "#breakdown-platform-android")
  end

  test "clicking a platform bar cross-filters the other breakdowns", %{conn: conn, game: game} do
    {:ok, view, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/players")

    view
    |> element("#breakdown-platform-android")
    |> render_click()

    assert has_element?(view, "#players-active-filters")
    assert has_element?(view, "#filter-platform")
    assert has_element?(view, "#breakdown-device-pixel-8")
    refute has_element?(view, "#breakdown-device-iphone-12")
    assert has_element?(view, "#breakdown-platform-ios")
  end

  test "date range selector patches the dashboard", %{conn: conn, game: game} do
    {:ok, view, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/players")

    view
    |> element("#players-range")
    |> render_change(%{"range" => "30d"})

    assert_patch(view, ~p"/dashboard/games/#{game.slug}/players?range=30d")
  end

  test "directory still lists installs", %{conn: conn, game: game} do
    {:ok, view, html} = live(conn, ~p"/dashboard/games/#{game.slug}/players/directory")
    assert html =~ "android-player"
    assert has_element?(view, "#player-directory-search")
  end

  defp ingest(game, install_id, extra) do
    event =
      Map.merge(
        %{
          "event_id" => Ecto.UUID.generate(),
          "name" => "session_start",
          "install_id" => install_id,
          "session_id" => "#{install_id}-s1",
          "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
          "payload" => %{}
        },
        extra
      )

    {:ok, _} = Analytics.ingest_batch(game, %{"events" => [event]})
  end
end
