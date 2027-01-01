defmodule Chronogame.FeedbackWorkflowTest do
  use Chronogame.DataCase, async: false
  use Oban.Testing, repo: Chronogame.Repo

  alias Chronogame.{Analytics, Crashes, Feedback, Games, Players, Privacy, Replays, Storage}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "feedback-flow", platforms: ["android", "ios"]})

    %{game: game}
  end

  test "defaults kind to feedback and infers rating-only", %{game: game} do
    {:ok, plain} = Feedback.create(game, %{"install_id" => "a", "text" => "hello", "rating" => 4})
    assert plain.kind == "feedback"
    assert plain.status == "new"
    assert is_nil(plain.read_at)

    {:ok, rating} = Feedback.create(game, %{"install_id" => "b", "rating" => 5})
    assert rating.kind == "rating"
    assert rating.rating == 5
  end

  test "stores optional session, attempt, bug fields, and kind", %{game: game} do
    {:ok, bug} =
      Feedback.create(game, %{
        "install_id" => "bug-install",
        "kind" => "bug",
        "text" => "hitch",
        "session_id" => "sess-9",
        "attempt_id" => "att-1",
        "map_id" => "harbor",
        "platform" => "android",
        "severity" => "high",
        "steps" => "rotate camera",
        "expected" => "smooth",
        "actual" => "freeze",
        "app_version" => "0.5.0"
      })

    assert bug.kind == "bug"
    assert bug.session_id == "sess-9"
    assert bug.attempt_id == "att-1"
    assert bug.severity == "high"
    assert bug.steps == "rotate camera"
    assert bug.platform == "android"
  end

  test "filters, unread count, triage, convert, merge, and insights", %{game: game} do
    {:ok, first} =
      Feedback.create(game, %{
        "install_id" => "p1",
        "text" => "harbor lighting",
        "rating" => 5,
        "map_id" => "harbor",
        "app_version" => "0.5.0",
        "platform" => "android"
      })

    {:ok, idea_a} =
      Feedback.create(game, %{
        "install_id" => "p2",
        "kind" => "idea",
        "text" => "Add colorblind markers for hidden objects"
      })

    {:ok, idea_b} =
      Feedback.create(game, %{
        "install_id" => "p3",
        "kind" => "idea",
        "text" => "Please add colorblind markers"
      })

    {:ok, bug} =
      Feedback.create(game, %{
        "install_id" => "p4",
        "kind" => "bug",
        "text" => "crash on rotate",
        "rating" => 1,
        "screenshot_key" => "feedback/feedback-flow/shot.png"
      })

    assert Feedback.unread_count(game.id) == 4
    assert [%{id: id}] = Feedback.list(game.id, kind: "feedback", map_id: "harbor", rating: 5)
    assert id == first.id
    assert Feedback.list(game.id, q: "rotate") |> Enum.map(& &1.id) == [bug.id]
    assert Feedback.list(game.id, has_screenshot: true) |> length() == 1
    assert Feedback.list(game.id, platform: "android", app_version: "0.5.0") != []

    {:ok, first} =
      Feedback.update_triage(first, %{"status" => "triaged", "tags" => "lighting, harbor"})

    assert first.status == "triaged"
    assert "lighting" in first.tags

    {:ok, _} = Feedback.bulk_update(game.id, [first.id, bug.id], %{"mark_read" => true})
    assert Feedback.unread_count(game.id) == 2

    {:ok, converted} = Feedback.convert_kind(bug, "idea")
    assert converted.kind == "idea"
    assert converted.status == "new"

    {:ok, %{target: target}} = Feedback.merge_idea(idea_a, idea_b)
    assert target.plus_one_count >= 1
    merged = Feedback.get_entry!(game.id, idea_a.id)
    assert merged.merged_into_id == idea_b.id
    refute Enum.any?(Feedback.list(game.id, kind: "idea"), &(&1.id == idea_a.id))

    insights = Feedback.insights(game.id)
    assert insights.average
    assert Enum.any?(insights.by_map, &(&1.key == "harbor"))
    assert Enum.any?(insights.by_app_version, &(&1.key == "0.5.0"))

    counts = Feedback.counts_by_kind_status(game.id)
    assert counts["feedback"].total >= 1
  end

  test "promotes a bug to a linked crash issue", %{game: game} do
    {:ok, bug} =
      Feedback.create(game, %{"install_id" => "bugger", "kind" => "bug", "text" => "NPE on load"})

    {:ok, bug} = Feedback.promote_to_crash_issue(bug)
    assert bug.crash_issue_id
    issue = Crashes.get_issue!(game.id, bug.crash_issue_id)
    assert issue.title =~ "NPE"
  end

  test "hides analytics context when the player opted out", %{game: game} do
    {:ok, _} = Players.set_opt_out(game.id, "opted", true)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [sample_event("opted", "sess-opt", "att-opt")]
      })

    {:ok, entry} =
      Feedback.create(game, %{
        "install_id" => "opted",
        "text" => "still sending",
        "session_id" => "sess-opt",
        "attempt_id" => "att-opt"
      })

    bundle = Feedback.context_bundle(Feedback.get_entry!(game.id, entry.id))
    assert bundle.hide_analytics?
    assert bundle.events == []
    refute bundle.replay?
  end

  test "privacy deletion removes feedback and screenshots", %{game: game} do
    key = "feedback/feedback-flow/delete-me.png"
    {:ok, _} = Storage.put(key, "png-bytes", "image/png")

    {:ok, entry} =
      Feedback.create(game, %{
        "install_id" => "gone",
        "text" => "please delete",
        "screenshot_key" => key
      })

    player = Players.get_player_by_install(game.id, "gone")
    {:ok, job} = Privacy.request_deletion(game, "gone")
    assert :ok = perform_job(Chronogame.Workers.PlayerDeletionWorker, job.args)

    assert Feedback.get_entry(game.id, entry.id) == nil
    assert {:error, _} = Storage.get(key)
    reloaded = Repo.get!(Chronogame.Players.Player, player.id)
    assert reloaded.anonymized_at
  end

  test "replay seek is a few seconds before submission", %{game: game} do
    start = DateTime.utc_now() |> DateTime.add(-20, :second) |> DateTime.truncate(:second)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          sample_event("replay-install", "sess-replay", "att-r", start)
        ]
      })

    raw =
      Jason.encode!(%{
        "session_id" => "sess-replay",
        "player_id" => "replay-install",
        "seq" => 0,
        "started_at" => DateTime.to_iso8601(start),
        "frames" => [%{"t" => 0, "k" => "state", "screen" => "case"}]
      })

    {:ok, _} = Replays.ingest_chunk(game, Jason.decode!(raw), raw)

    {:ok, entry} =
      Feedback.create(game, %{
        "install_id" => "replay-install",
        "text" => "saw a hitch",
        "session_id" => "sess-replay"
      })

    bundle = Feedback.context_bundle(Feedback.get_entry!(game.id, entry.id))
    assert bundle.replay?
    assert bundle.seek_ms >= 0
    # Seek is submission time minus the 5s lead, relative to replay start.
    assert bundle.seek_ms < 30_000
  end

  defp sample_event(install, session, attempt, timestamp \\ nil) do
    %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "hint_used",
      "install_id" => install,
      "session_id" => session,
      "timestamp" => DateTime.to_iso8601(timestamp || DateTime.utc_now()),
      "platform" => "android",
      "payload" => %{"attempt_id" => attempt, "map" => "harbor", "target" => "lantern"}
    }
  end
end
