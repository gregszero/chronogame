defmodule Chronogame.ExperimentsTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Analytics, Experiments, Games, Players}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "loupe-exp", platforms: ["android", "ios"]})

    {:ok, experiment} = create_running(game)
    %{game: game, experiment: experiment}
  end

  test "assignment is sticky and returns params plus assignment version", %{
    game: game,
    experiment: experiment
  } do
    {:ok, first} = Experiments.assign_player(game, "device-a", platform: "android")
    {:ok, second} = Experiments.assign_player(game, "device-a", platform: "android")

    assert first.experiments == second.experiments
    [assignment] = first.experiments
    assert assignment.key == "hint_difficulty"
    assert assignment.variant in ["control", "generous"]
    assert is_map(assignment.params)
    assert assignment.assignment_version == experiment.assignment_version
    assert Map.has_key?(assignment.params, "hint_cooldown_seconds")
  end

  test "opted-out players receive control and are not assigned", %{game: game} do
    {:ok, _} = Players.set_opt_out(game.id, "opted-device", true)
    {:ok, body} = Experiments.assign_player(game, "opted-device", platform: "android")

    assert body.opted_out
    [assignment] = body.experiments
    assert assignment.variant == "control"
    assert assignment.params["hint_cooldown_seconds"] == 30

    {:ok, again} = Experiments.assign_player(game, "fresh-device", platform: "android")
    refute again.opted_out
  end

  test "targeting omits players outside platform or version", %{
    game: game,
    experiment: experiment
  } do
    {:ok, _} =
      Experiments.update_experiment(experiment, %{
        "targeting_platforms" => ["android"],
        "targeting_min_app_version" => "0.5.0"
      })

    {:ok, miss} =
      Experiments.assign_player(game, "ios-device", platform: "ios", app_version: "0.5.0")

    assert miss.experiments == []

    {:ok, old} =
      Experiments.assign_player(game, "old-device", platform: "android", app_version: "0.4.0")

    assert old.experiments == []

    {:ok, hit} =
      Experiments.assign_player(game, "new-device", platform: "android", app_version: "0.5.1")

    assert length(hit.experiments) == 1
  end

  test "draft experiments are not served", %{game: game, experiment: experiment} do
    {:ok, _} = Experiments.set_status(experiment, "stopped")
    {:ok, body} = Experiments.assign_player(game, "device-b", platform: "android")
    assert body.experiments == []
  end

  test "exposure events are recorded once and analysis excludes opt-out", %{
    game: game,
    experiment: experiment
  } do
    {:ok, assigned} = Experiments.assign_player(game, "exposed-1", platform: "android")
    [assignment] = assigned.experiments

    ingest_exposure(game, "exposed-1", assignment)
    ingest_exposure(game, "exposed-1", assignment)
    ingest_metric_events(game, "exposed-1")

    {:ok, _} = Players.set_opt_out(game.id, "opted-exposed", true)
    ingest_exposure(game, "opted-exposed", assignment)

    results = Experiments.results(game.id, experiment.id, population: :exposed)
    assert results.sample_size == 1
    variant = Enum.find(results.variants, &(&1.key == assignment.variant))
    assert variant.sample_size == 1

    find = Enum.find(variant.metrics, &(&1.key == "find_rate"))
    assert find.n == 1
    assert find.value == 0.5
  end

  test "experiment_error players are counted per variant and excluded from exposed analysis", %{
    game: game,
    experiment: experiment
  } do
    {:ok, good} = Experiments.assign_player(game, "exposed-ok", platform: "android")
    [good_assignment] = good.experiments
    ingest_exposure(game, "exposed-ok", good_assignment)
    ingest_metric_events(game, "exposed-ok")

    {:ok, failed} = Experiments.assign_player(game, "exposed-bad", platform: "android")
    [failed_assignment] = failed.experiments
    ingest_exposure(game, "exposed-bad", failed_assignment)
    ingest_error(game, "exposed-bad", failed_assignment, "unknown_param")
    ingest_metric_events(game, "exposed-bad")

    results = Experiments.results(game.id, experiment.id, population: :exposed)
    assert results.sample_size == 1
    assert results.error_count == 1
    assert results.excluded_errors == 1

    failed_variant = Enum.find(results.variants, &(&1.key == failed_assignment.variant))
    assert failed_variant.error_count == 1

    remaining = Enum.find(results.variants, &(&1.key == good_assignment.variant))
    assert remaining.sample_size >= 1
  end

  test "ITT includes second-precision events from the assignment second", %{
    game: game,
    experiment: experiment
  } do
    {:ok, assigned} = Experiments.assign_player(game, "itt-second", platform: "android")
    [assignment] = assigned.experiments
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          event("itt-second", "case_started", now, %{
            "attempt_id" => "att-itt",
            "total" => 2,
            "map" => "harbor"
          }),
          event("itt-second", "object_found", now, %{
            "attempt_id" => "att-itt",
            "seconds" => 9,
            "finds" => [%{"id" => "lantern"}]
          })
        ]
      })

    results = Experiments.results(game.id, experiment.id, population: :itt)
    variant = Enum.find(results.variants, &(&1.key == assignment.variant))
    find = Enum.find(variant.metrics, &(&1.key == "find_rate"))
    assert find.n >= 1
    assert find.value == 0.5
  end

  test "privacy deletion removes assignments and exposures", %{game: game} do
    {:ok, assigned} = Experiments.assign_player(game, "delete-me", platform: "android")
    [assignment] = assigned.experiments
    ingest_exposure(game, "delete-me", assignment)

    player = Players.get_player_by_install(game.id, "delete-me")
    assert player
    :ok = Experiments.delete_player_data(game.id, "delete-me")

    results = Experiments.results(game.id, assigned_experiment_id(game), population: :itt)
    assert results.sample_size == 0
  end

  defp create_running(game) do
    params = Experiments.loupe_hint_params()

    {:ok, experiment} =
      Experiments.create_experiment(
        game,
        %{
          "name" => "Hint difficulty",
          "key" => "hint_difficulty",
          "primary_metrics" => Chronogame.Experiments.Metrics.default_keys()
        },
        [
          %{
            "key" => "control",
            "name" => "Control",
            "weight" => 1,
            "params" => params["control"],
            "is_control" => true
          },
          %{
            "key" => "generous",
            "name" => "Generous",
            "weight" => 1,
            "params" => params["generous"],
            "is_control" => false
          }
        ]
      )

    Experiments.set_status(experiment, "running")
  end

  defp ingest_exposure(game, player_id, assignment) do
    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "experiment_exposure",
            "install_id" => player_id,
            "session_id" => "#{player_id}-s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "app_version" => "0.5.0",
            "payload" => %{
              "experiment_key" => assignment.key,
              "variant_key" => assignment.variant,
              "assignment_version" => assignment.assignment_version
            }
          }
        ]
      })
  end

  defp ingest_error(game, player_id, assignment, reason) do
    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "experiment_error",
            "install_id" => player_id,
            "session_id" => "#{player_id}-s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "app_version" => "0.5.0",
            "payload" => %{
              "experiment_key" => assignment.key,
              "variant_key" => assignment.variant,
              "assignment_version" => assignment.assignment_version,
              "reason" => reason
            }
          }
        ]
      })
  end

  defp ingest_metric_events(game, player_id) do
    now = DateTime.utc_now()

    events = [
      event(player_id, "case_started", now, %{
        "attempt_id" => "att-1",
        "total" => 2,
        "map" => "harbor"
      }),
      event(player_id, "object_found", DateTime.add(now, 12, :second), %{
        "attempt_id" => "att-1",
        "seconds" => 12,
        "finds" => [%{"id" => "lantern", "hint_used" => true}]
      }),
      event(player_id, "hint_used", DateTime.add(now, 8, :second), %{
        "attempt_id" => "att-1",
        "map" => "harbor",
        "target" => "lantern"
      }),
      event(player_id, "case_complete", DateTime.add(now, 20, :second), %{
        "attempt_id" => "att-1",
        "map" => "harbor"
      })
    ]

    {:ok, _} = Analytics.ingest_batch(game, %{"events" => events})
  end

  defp event(player_id, name, time, payload) do
    %{
      "event_id" => Ecto.UUID.generate(),
      "name" => name,
      "install_id" => player_id,
      "session_id" => "#{player_id}-s1",
      "timestamp" => DateTime.to_iso8601(time),
      "platform" => "android",
      "payload" => payload
    }
  end

  defp assigned_experiment_id(game) do
    Experiments.get_experiment_by_key(game.id, "hint_difficulty").id
  end
end
