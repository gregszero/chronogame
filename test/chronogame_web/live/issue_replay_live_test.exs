defmodule ChronogameWeb.IssueReplayLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Crashes, Games, Replays}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "issue-replay", platforms: ["android"]})

    start = DateTime.utc_now() |> DateTime.add(-20, :second) |> DateTime.truncate(:microsecond)
    crash_at = DateTime.add(start, 12, :second)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "session_started",
            "install_id" => "issue-replay-install",
            "session_id" => "sess-issue-replay",
            "timestamp" => DateTime.to_iso8601(start),
            "platform" => "android",
            "payload" => %{}
          },
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "hint_used",
            "install_id" => "issue-replay-install",
            "session_id" => "sess-issue-replay",
            "timestamp" => start |> DateTime.add(8, :second) |> DateTime.to_iso8601(),
            "platform" => "android",
            "payload" => %{
              "attempt_id" => "att-harbor",
              "map" => "harbor",
              "target" => "lantern"
            }
          }
        ]
      })

    {:ok, ingested} =
      Crashes.ingest_event(game, %{
        "event_id" => "dddddddddddddddddddddddddddddddd",
        "timestamp" => DateTime.to_iso8601(crash_at),
        "platform" => "android",
        "user" => %{"id" => "issue-replay-install"},
        "tags" => %{
          "chronogame.session_id" => "sess-issue-replay",
          "chronogame.attempt_id" => "att-harbor"
        },
        "exception" => %{"values" => [%{"type" => "Error", "value" => "replay boom"}]}
      })

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())

    %{
      conn: conn,
      game: game,
      issue_id: ingested.issue_id,
      start: start,
      crash_at: crash_at
    }
  end

  test "issue page lists replay sessions and opens the event page", %{
    conn: conn,
    game: game,
    issue_id: issue_id,
    start: start
  } do
    ingest_replay(game, start)

    {:ok, _lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/issues/#{issue_id}")
    assert html =~ "Open replay"
    assert html =~ "sess-issue-replay"
    assert html =~ "att-harbor"
    assert html =~ "/issues/#{issue_id}/events/dddddddddddddddddddddddddddddddd"
  end

  test "issue event page shows attempt link and open replay", %{
    conn: conn,
    game: game,
    issue_id: issue_id,
    start: start
  } do
    ingest_replay(game, start)

    {:ok, lv, html} =
      live(
        conn,
        ~p"/dashboard/games/#{game.slug}/issues/#{issue_id}/events/dddddddddddddddddddddddddddddddd"
      )

    assert html =~ "Open replay"
    assert has_element?(lv, "#open-replay")
    assert has_element?(lv, "#issue-event-attempt")
    assert html =~ "att-harbor"
    assert html =~ "attempt=att-harbor"
    assert html =~ "seek="
  end

  test "open replay seeks the session player and marks the crash", %{
    conn: conn,
    game: game,
    issue_id: issue_id,
    start: start
  } do
    ingest_replay(game, start)

    {:ok, lv, _html} =
      live(
        conn,
        ~p"/dashboard/games/#{game.slug}/issues/#{issue_id}/events/dddddddddddddddddddddddddddddddd"
      )

    {:ok, session_lv, session_html} =
      lv
      |> element("#open-replay")
      |> render_click()
      |> follow_redirect(conn)

    assert session_html =~ "sess-issue-replay"
    assert has_element?(session_lv, "#crash-marker-dddddddddddddddddddddddddddddddd")
    assert has_element?(session_lv, "#replay-player")
    refute has_element?(session_lv, "#replay-missing")
  end

  test "missing replay falls back to the session event timeline", %{
    conn: conn,
    game: game,
    issue_id: issue_id
  } do
    {:ok, lv, html} =
      live(
        conn,
        ~p"/dashboard/games/#{game.slug}/issues/#{issue_id}/events/dddddddddddddddddddddddddddddddd"
      )

    assert html =~ "No replay stored"

    {:ok, session_lv, session_html} =
      lv
      |> element("#open-replay")
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(session_lv, "#replay-missing")
    assert session_html =~ "event timeline"
    assert session_html =~ "hint_used"
    assert has_element?(session_lv, "#crash-marker-dddddddddddddddddddddddddddddddd")
  end

  test "attempt query shows that attempt's events", %{conn: conn, game: game} do
    {:ok, lv, html} =
      live(conn, ~p"/dashboard/games/#{game.slug}/sessions/sess-issue-replay?attempt=att-harbor")

    assert html =~ "Showing attempt att-harbor"
    assert has_element?(lv, "#attempt-att-harbor")
    assert html =~ "hint_used"
  end

  defp ingest_replay(game, start) do
    payload = %{
      "session_id" => "sess-issue-replay",
      "player_id" => "issue-replay-install",
      "attempt_id" => "att-harbor",
      "map" => "harbor",
      "seq" => 0,
      "started_at" => DateTime.to_iso8601(start),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => %{"min_x" => -10, "min_y" => 2, "max_x" => 12, "max_y" => 20},
      "frames" => [
        %{"t" => 0, "k" => "state", "screen" => "case"},
        %{"t" => 12_000, "k" => "tap", "x" => 1.0, "y" => 2.0, "r" => "wrong"}
      ]
    }

    {:ok, %{status: "accepted"}} = Replays.ingest_chunk(game, payload, Jason.encode!(payload))
  end
end
