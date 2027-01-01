defmodule ChronogameWeb.FeedbackLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Feedback, Games, Replays}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "feedback-live", platforms: ["android"]})

    start = DateTime.utc_now() |> DateTime.add(-12, :second)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "case_started",
            "install_id" => "live-fb",
            "session_id" => "live-fb-sess",
            "timestamp" => DateTime.to_iso8601(start),
            "platform" => "android",
            "app_version" => "0.5.0",
            "payload" => %{"attempt_id" => "att-live", "map" => "harbor"}
          }
        ]
      })

    raw =
      Jason.encode!(%{
        "session_id" => "live-fb-sess",
        "player_id" => "live-fb",
        "attempt_id" => "att-live",
        "map" => "harbor",
        "seq" => 0,
        "started_at" => DateTime.to_iso8601(start),
        "frames" => [%{"t" => 100, "k" => "tap", "x" => 1, "y" => 2, "r" => "wrong"}]
      })

    {:ok, _} = Replays.ingest_chunk(game, Jason.decode!(raw), raw)

    {:ok, bug} =
      Feedback.create(game, %{
        "install_id" => "live-fb",
        "kind" => "bug",
        "text" => "camera hitch",
        "rating" => 2,
        "session_id" => "live-fb-sess",
        "attempt_id" => "att-live",
        "map_id" => "harbor",
        "app_version" => "0.5.0",
        "platform" => "android",
        "severity" => "high",
        "steps" => "rotate",
        "expected" => "smooth",
        "actual" => "hitch"
      })

    {:ok, idea} =
      Feedback.create(game, %{
        "install_id" => "live-fb",
        "kind" => "idea",
        "text" => "Add colorblind markers"
      })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game, bug: bug, idea: idea}
  end

  test "inbox shows unread count, tabs, and filters", %{conn: conn, game: game} do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/feedback?kind=bug")
    assert html =~ "camera hitch"
    assert has_element?(lv, "#inbox-unread-count")
    assert has_element?(lv, "#feedback-filter")
    assert html =~ "Bugs"

    html =
      lv
      |> element("#feedback-filter")
      |> render_change(%{"kind" => "bug", "q" => "camera", "platform" => "android"})

    assert html =~ "camera hitch"
  end

  test "detail shows bug context, attempt events, and replay link", %{
    conn: conn,
    game: game,
    bug: bug
  } do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/feedback/#{bug.id}")
    assert html =~ "camera hitch"
    assert html =~ "rotate"
    assert has_element?(lv, "#bug-device-panel")
    assert has_element?(lv, "#attempt-events")
    assert has_element?(lv, "#open-replay")
    assert html =~ "Open replay at this moment"
    assert html =~ "t="

    html =
      lv
      |> element("#feedback-triage")
      |> render_submit(%{"status" => "confirmed", "tags" => "camera"})

    assert html =~ "Confirmed" or html =~ "confirmed"

    html = lv |> element("#promote-bug") |> render_click()
    assert html =~ "camera hitch"
    reloaded = Feedback.get_entry!(game.id, bug.id)
    assert reloaded.crash_issue_id
  end

  test "idea merge and insights pages render", %{conn: conn, game: game, idea: idea} do
    {:ok, other} =
      Feedback.create(game, %{
        "install_id" => "live-fb-2",
        "kind" => "idea",
        "text" => "Add colorblind markers please"
      })

    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/feedback/#{idea.id}")
    assert html =~ "Idea grouping"
    assert has_element?(lv, "#idea-plus-one")

    {:ok, _lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/feedback/#{other.id}")
    assert html =~ "Merge this idea" or html =~ "similar"

    {:ok, insights_lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/feedback/insights")
    assert html =~ "Average rating"
    assert has_element?(insights_lv, "#feedback-insights")
  end

  test "overview lists feedback counts per type and status", %{conn: conn, game: game} do
    {:ok, overview_lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}")
    assert html =~ "Feedback inbox"
    assert has_element?(overview_lv, "#feedback-overview-counts")
  end

  test "session page accepts a seek timestamp", %{conn: conn, game: game} do
    {:ok, _lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/sessions/live-fb-sess?t=3000")
    assert html =~ "live-fb-sess"
    assert html =~ "Play"
  end
end
