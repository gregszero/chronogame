defmodule Chronogame.CrashSessionLinkTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Analytics, Crashes, Games, Replays}
  alias Chronogame.Crashes.CrashEvent
  alias Chronogame.Crashes.SessionLink

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "crash-link-game", platforms: ["android"]})

    %{game: game}
  end

  test "treats Sentry SDK messages as noise rather than crash markers" do
    sdk = %{
      level: "warning",
      message: "Sentry: File Logging",
      payload: %{"level" => "warning", "message" => "Sentry: File Logging"}
    }

    crash = %{
      level: "error",
      message: "Error: replay boom",
      payload: %{
        "exception" => %{
          "values" => [
            %{
              "type" => "Error",
              "value" => "replay boom",
              "stacktrace" => %{"frames" => [%{"filename" => "game.gd"}]}
            }
          ]
        }
      }
    }

    assert SessionLink.sdk_noise?(sdk)
    refute SessionLink.sdk_noise?(crash)
  end

  test "extracts the Loupe session and attempt tags", %{game: _game} do
    extracted =
      SessionLink.extract(%{
        "tags" => %{
          "chronogame.session_id" => "sess-loupe",
          "chronogame.attempt_id" => "att-9"
        }
      })

    assert extracted.session_id == "sess-loupe"
    assert extracted.attempt_id == "att-9"
    assert extracted.source == "tag"
  end

  test "stores session and attempt ids from chronogame tags at ingest", %{game: game} do
    {:ok, _} =
      Crashes.ingest_event(
        game,
        crash_event("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1", tags: loupe_tags())
      )

    crash = Repo.get_by!(CrashEvent, event_id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1")
    assert crash.session_id == "sess-link"
    assert crash.attempt_id == "att-harbor"
    assert crash.session_link_source == "tag"
  end

  test "falls back to the player session time window", %{game: game} do
    start = DateTime.utc_now() |> DateTime.add(-40, :second) |> DateTime.truncate(:microsecond)
    ingest_session(game, "sess-window", "window-install", start)

    {:ok, _} =
      Crashes.ingest_event(
        game,
        crash_event("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2",
          user: "window-install",
          timestamp: DateTime.add(start, 12, :second)
        )
      )

    crash = Repo.get_by!(CrashEvent, event_id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2")
    assert crash.session_id == "sess-window"
    assert crash.session_link_source == "player_window"
  end

  test "lazily links a crash after the session arrives and caches it", %{game: game} do
    occurred = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    {:ok, _} =
      Crashes.ingest_event(
        game,
        crash_event("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3",
          user: "late-install",
          timestamp: occurred
        )
      )

    crash = Repo.get_by!(CrashEvent, event_id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3")
    assert crash.session_id in [nil, ""]

    ingest_session(game, "sess-late", "late-install", DateTime.add(occurred, -8, :second))

    linked = Crashes.ensure_session_link(Repo.preload(crash, :player))
    assert linked.session_id == "sess-late"
    assert linked.session_link_source == "player_window"

    cached = Repo.get!(CrashEvent, crash.id)
    assert cached.session_id == "sess-late"
  end

  test "backfills a crash when a matching replay chunk arrives", %{game: game} do
    occurred = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    {:ok, _} =
      Crashes.ingest_event(
        game,
        crash_event("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa4",
          user: "replay-install",
          timestamp: occurred
        )
      )

    payload = %{
      "session_id" => "sess-from-replay",
      "player_id" => "replay-install",
      "attempt_id" => "att-1",
      "seq" => 0,
      "started_at" => occurred |> DateTime.add(-3, :second) |> DateTime.to_iso8601(),
      "frames" => [%{"t" => 0, "k" => "state", "screen" => "case"}]
    }

    assert {:ok, %{status: "accepted"}} =
             Replays.ingest_chunk(game, payload, Jason.encode!(payload))

    crash = Repo.get_by!(CrashEvent, event_id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa4")
    assert crash.session_id == "sess-from-replay"
    assert crash.session_link_source == "replay_window"
  end

  test "lists only issue sessions that have replays", %{game: game} do
    {:ok, result} =
      Crashes.ingest_event(
        game,
        crash_event("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa5", tags: loupe_tags())
      )

    payload = %{
      "session_id" => "sess-link",
      "player_id" => "install-crash",
      "seq" => 0,
      "started_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "frames" => [%{"t" => 0, "k" => "marker", "label" => "start"}]
    }

    {:ok, _} = Replays.ingest_chunk(game, payload, Jason.encode!(payload))

    rows = Crashes.list_issue_replay_sessions(game.id, result.issue_id)
    assert Enum.any?(rows, &(&1.session_id == "sess-link" and &1.has_replay?))
  end

  defp loupe_tags do
    %{
      "chronogame.session_id" => "sess-link",
      "chronogame.attempt_id" => "att-harbor"
    }
  end

  defp crash_event(event_id, opts) do
    tags = Keyword.get(opts, :tags, %{})
    user = Keyword.get(opts, :user, "install-crash")
    timestamp = Keyword.get(opts, :timestamp, DateTime.utc_now())

    %{
      "event_id" => event_id,
      "timestamp" => timestamp |> DateTime.truncate(:microsecond) |> DateTime.to_iso8601(),
      "platform" => "android",
      "user" => %{"id" => user},
      "tags" => tags,
      "exception" => %{
        "values" => [
          %{
            "type" => "NullBoom",
            "value" => "boom",
            "stacktrace" => %{
              "frames" => [
                %{
                  "filename" => "scene.gd",
                  "function" => "open_case",
                  "lineno" => 10,
                  "in_app" => true
                }
              ]
            }
          }
        ]
      }
    }
  end

  defp ingest_session(game, session_id, install_id, start) do
    {:ok, result} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "session_started",
            "install_id" => install_id,
            "session_id" => session_id,
            "timestamp" => DateTime.to_iso8601(start),
            "platform" => "android",
            "payload" => %{}
          },
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "case_started",
            "install_id" => install_id,
            "session_id" => session_id,
            "timestamp" => start |> DateTime.add(5, :second) |> DateTime.to_iso8601(),
            "platform" => "android",
            "payload" => %{"attempt_id" => "att-harbor", "map" => "harbor"}
          }
        ]
      })

    assert result.accepted == 2
  end
end
