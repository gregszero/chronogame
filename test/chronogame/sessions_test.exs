defmodule Chronogame.SessionsTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Analytics, Games, Sessions}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "session-game", platforms: ["android"]})

    session_id = "loupe-session-1"
    ingest_loupe_session(game, session_id)
    %{game: game, session_id: session_id}
  end

  test "lists sessions with maps and filters by player and platform", %{game: game} do
    sessions = Sessions.list_game_sessions(game.id)
    assert length(sessions) == 1
    session = hd(sessions)
    assert session.session_id == "loupe-session-1"
    assert "harbor" in session.maps
    assert session.event_count >= 8

    assert Sessions.list_game_sessions(game.id, player: "session-install") != []
    assert Sessions.list_game_sessions(game.id, platform: "ios") == []
  end

  test "builds a case-grouped timeline and summary", %{game: game, session_id: session_id} do
    detail = Sessions.session_detail(game.id, session_id)
    names = Enum.map(detail.events, & &1.name)

    assert names == [
             "session_started",
             "tutorial_step",
             "case_started",
             "object_found",
             "hint_used",
             "wrong_taps",
             "case_completed",
             "performance_sample"
           ]

    assert hd(detail.events).offset_ms == 0
    assert Enum.at(detail.events, 1).gap_ms > 0
    assert detail.summary.hints_used == 1
    assert detail.summary.cases_started == 1
    assert detail.summary.cases_completed == 1
    assert detail.summary.wrong_taps == 1
    assert "harbor" in detail.summary.maps

    case_group = Enum.find(detail.groups, &(&1.attempt_id == "att-harbor-1"))
    assert case_group.map == "harbor"
    assert case_group.hints == 1
    assert case_group.finds == 1
    assert case_group.stars == 3
  end

  defp ingest_loupe_session(game, session_id) do
    start = DateTime.utc_now() |> DateTime.add(-120, :second)

    events = [
      event("session_started", start, session_id, %{}),
      event("tutorial_step", DateTime.add(start, 5, :second), session_id, %{
        "step" => "look",
        "map" => "harbor",
        "seconds" => 5
      }),
      event("case_started", DateTime.add(start, 12, :second), session_id, %{
        "attempt_id" => "att-harbor-1",
        "map" => "harbor",
        "found" => 0,
        "total" => 6
      }),
      event("object_found", DateTime.add(start, 30, :second), session_id, %{
        "attempt_id" => "att-harbor-1",
        "map" => "harbor",
        "finds" => [%{"id" => "grandma", "hint_used" => true}]
      }),
      event("hint_used", DateTime.add(start, 40, :second), session_id, %{
        "attempt_id" => "att-harbor-1",
        "map" => "harbor",
        "target" => "lantern",
        "source" => "wallet",
        "balance" => 2
      }),
      event("wrong_taps", DateTime.add(start, 48, :second), session_id, %{
        "attempt_id" => "att-harbor-1",
        "map" => "harbor",
        "target" => "crate"
      }),
      event("case_completed", DateTime.add(start, 70, :second), session_id, %{
        "attempt_id" => "att-harbor-1",
        "map" => "harbor",
        "stars" => 3
      }),
      event("performance_sample", DateTime.add(start, 75, :second), session_id, %{
        "fps" => 58,
        "memory_mb" => 210,
        "map" => "harbor",
        "frame_ms" => 17
      })
    ]

    {:ok, result} = Analytics.ingest_batch(game, %{"events" => events})
    assert result.accepted == 8
  end

  defp event(name, time, session_id, payload) do
    %{
      "event_id" => Ecto.UUID.generate(),
      "name" => name,
      "install_id" => "session-install",
      "session_id" => session_id,
      "timestamp" => DateTime.to_iso8601(time),
      "platform" => "android",
      "app_version" => "0.5.0",
      "device_tier" => "mid",
      "payload" => payload
    }
  end
end
