defmodule ChronogameWeb.EventExplorerLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Games}

  setup %{conn: conn} do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "loupe-live", platforms: ["android"]})

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "hint_used",
            "install_id" => "live-install",
            "session_id" => "s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "payload" => %{
              "map" => "harbor",
              "target" => "grandma",
              "source" => "wallet",
              "balance" => 1,
              "attempt_id" => "att-9"
            }
          }
        ]
      })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game}
  end

  test "live events show hint_used map and target and expand payload", %{conn: conn, game: game} do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/events")
    assert html =~ "map=harbor"
    assert html =~ "target=grandma"

    html =
      lv
      |> element("#events-filter")
      |> render_change(%{"payload_key" => "target", "payload_value" => "grandma"})

    assert html =~ "target=grandma"

    html = lv |> element("tr[phx-click=toggle]") |> render_click()
    assert html =~ "attempt_id"
    assert html =~ "grandma"
  end

  test "event explorer defaults to hint_used by map and can drill into target", %{
    conn: conn,
    game: game
  } do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/explorer")
    assert html =~ "hint_used grouped by map"
    assert html =~ "harbor"

    html = lv |> element("tr[phx-value-map=harbor]") |> render_click()
    assert html =~ "grouped by target"
    assert html =~ "grandma"
  end
end
