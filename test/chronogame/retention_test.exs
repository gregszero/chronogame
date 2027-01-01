defmodule Chronogame.RetentionTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.Analytics.{FirstSeen, Retention, RetentionSimulator}
  alias Chronogame.{Games, Players, Privacy, Repo}

  @as_of ~D[2026-12-15]
  @install_on ~D[2026-11-10]

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "retention-game", platforms: ["android", "ios"]})

    %{game: game}
  end

  test "first_seen prefers session_start over an earlier non-install event", %{game: game} do
    player =
      RetentionSimulator.insert_fixture_player(game, %{
        install_id: "install-prefer",
        install_on: @install_on,
        events: [
          %{day: @install_on, name: "heartbeat", hour: 8},
          %{day: Date.add(@install_on, 1), name: "session_start", hour: 9},
          %{day: Date.add(@install_on, 2), name: "heartbeat", hour: 10}
        ]
      })

    row = first_seen_row(game.id, player.id)
    assert row["source"] == "session_start"
    assert row["first_seen_on"] == Date.add(@install_on, 1)
    assert row["first_event_name"] == "heartbeat"
  end

  test "out-of-order earlier events move first_event_at without losing session_start", %{
    game: game
  } do
    player =
      RetentionSimulator.insert_fixture_player(game, %{
        install_id: "install-order",
        install_on: Date.add(@install_on, 2),
        events: [%{day: Date.add(@install_on, 2), name: "session_start"}]
      })

    earlier = DateTime.new!(@install_on, ~T[07:00:00], "Etc/UTC") |> Map.put(:microsecond, {0, 6})

    FirstSeen.record_event(game.id, player.id, %{
      time: earlier,
      name: "heartbeat",
      platform: "android",
      app_version: "0.5.0",
      locale: "en-US",
      payload: %{}
    })

    row = first_seen_row(game.id, player.id)
    assert row["source"] == "session_start"
    assert row["first_seen_on"] == Date.add(@install_on, 2)
    assert NaiveDateTime.to_date(row["first_event_at"]) == @install_on
  end

  test "classic D1/D3/D7 rates use fixed cohort fixtures and exclude opted-out players", %{
    game: game
  } do
    seed_classic_cohort(game)

    report =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        grain: "day",
        mode: "classic"
      )

    cohort = hd(report.cohorts)
    assert cohort.size == 4
    assert cell(cohort, 1).rate == 75.0
    assert cell(cohort, 3).rate == 25.0
    assert cell(cohort, 7).rate == 50.0
    assert cell(cohort, 14).rate == 25.0
    assert cell(cohort, 30).rate == 25.0
    assert report.summary[1].rate == 75.0
  end

  test "rolling retention counts a later return", %{game: game} do
    seed_classic_cohort(game)

    classic =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        mode: "classic"
      )

    rolling =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        mode: "rolling"
      )

    assert cell(hd(classic.cohorts), 3).rate == 25.0
    assert cell(hd(rolling.cohorts), 3).rate == 50.0
  end

  test "platform, version, and country filters shrink the cohort", %{game: game} do
    seed_classic_cohort(game)

    RetentionSimulator.insert_fixture_player(game, %{
      install_id: "ios-player",
      install_on: @install_on,
      platform: "ios",
      app_version: "0.4.2",
      locale: "pt-BR",
      events: [
        %{day: @install_on, name: "session_start"},
        %{day: Date.add(@install_on, 1), name: "heartbeat"}
      ]
    })

    android =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        platform: "android"
      )

    brazil =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        country: "BR"
      )

    version =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        app_version: "0.4.2"
      )

    assert hd(android.cohorts).size == 4
    assert hd(brazil.cohorts).size == 1
    assert hd(version.cohorts).size == 1
  end

  test "weekly grain groups install days", %{game: game} do
    RetentionSimulator.insert_fixture_player(game, %{
      install_id: "week-a",
      install_on: ~D[2026-11-09],
      events: [%{day: ~D[2026-11-09], name: "first_open"}]
    })

    RetentionSimulator.insert_fixture_player(game, %{
      install_id: "week-b",
      install_on: ~D[2026-11-11],
      events: [%{day: ~D[2026-11-11], name: "session_start"}]
    })

    report =
      Retention.report(game.id,
        as_of: @as_of,
        from: ~D[2026-11-09],
        to: ~D[2026-11-15],
        grain: "week"
      )

    assert length(report.cohorts) == 1
    assert hd(report.cohorts).size == 2
    assert hd(report.cohorts).key == ~D[2026-11-09]
  end

  test "weekly grain shows D0 for the in-progress week", %{game: game} do
    RetentionSimulator.insert_fixture_player(game, %{
      install_id: "partial-week",
      install_on: ~D[2026-12-15],
      events: [%{day: ~D[2026-12-15], name: "session_start"}]
    })

    report =
      Retention.report(game.id,
        as_of: ~D[2026-12-15],
        from: ~D[2026-12-14],
        to: ~D[2026-12-15],
        grain: "week"
      )

    cohort = hd(report.cohorts)
    assert cohort.key == ~D[2026-12-14]
    assert cell(cohort, 0).available?
    assert cell(cohort, 0).rate == 100.0
    refute cell(cohort, 1).available?
  end

  test "deleted players disappear from retention", %{game: game} do
    seed_classic_cohort(game)
    player = Players.get_player_by_install(game.id, "cohort-a")
    assert {:ok, :deleted} = Privacy.delete_player_data(game.id, player.id)

    report =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on
      )

    assert hd(report.cohorts).size == 3
  end

  test "experiment variant filter uses experiment_assignments", %{game: game} do
    seed_classic_cohort(game)
    options = Retention.filter_options(game.id)
    assert options.experiment.table == "experiment_assignments"

    report =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        variant: "B"
      )

    assert report.cohorts == [] or hd(report.cohorts).size == 0
  end

  test "experiment variant filter applies assignments by install id", %{game: game} do
    seed_classic_cohort(game)

    {:ok, experiment} =
      Chronogame.Experiments.create_experiment(
        game,
        %{"key" => "retention-filter", "name" => "Retention filter"},
        [
          %{"key" => "A", "name" => "A", "weight" => 1, "is_control" => true},
          %{"key" => "B", "name" => "B", "weight" => 1}
        ]
      )

    {:ok, _} = Chronogame.Experiments.set_status(experiment, "running")

    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.insert_all("experiment_assignments", [
      %{
        id: Ecto.UUID.bingenerate(),
        game_id: dump_uuid(game.id),
        experiment_id: dump_uuid(experiment.id),
        player_key: "cohort-a",
        variant_key: "A",
        assignment_version: 1,
        assigned_at: now,
        inserted_at: now,
        updated_at: now
      },
      %{
        id: Ecto.UUID.bingenerate(),
        game_id: dump_uuid(game.id),
        experiment_id: dump_uuid(experiment.id),
        player_key: "cohort-b",
        variant_key: "B",
        assignment_version: 1,
        assigned_at: now,
        inserted_at: now,
        updated_at: now
      }
    ])

    report =
      Retention.report(game.id,
        as_of: @as_of,
        from: @install_on,
        to: @install_on,
        variant: "A"
      )

    assert hd(report.cohorts).size == 1
  end

  test "simulate builds historical cohorts for the dashboard", %{game: game} do
    RetentionSimulator.simulate(game, days: 12, as_of: @as_of, prefix: "sim")

    report =
      Retention.report(game.id,
        as_of: @as_of,
        from: Date.add(@as_of, -12),
        to: @as_of
      )

    assert report.total_players > 0
    assert Enum.any?(report.curve, &(&1.offset == 1 and is_number(&1.rate)))
  end

  test "ingest records first_seen and daily activity", %{game: game} do
    {:ok, _} =
      Chronogame.Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "session_start",
            "install_id" => "live-install",
            "session_id" => "s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "app_version" => "0.5.0",
            "locale" => "de-DE"
          }
        ]
      })

    player = Players.get_player_by_install(game.id, "live-install")
    row = first_seen_row(game.id, player.id)
    assert row["source"] == "session_start"
    assert row["country"] == "DE"

    %{rows: [[count]]} =
      Repo.query!(
        "SELECT COUNT(*) FROM player_daily_activity WHERE player_id = $1::uuid",
        [dump_uuid(player.id)]
      )

    assert count == 1
  end

  defp seed_classic_cohort(game) do
    # 4 included players:
    # a returns D1 D3 D7 D14 D30
    # b returns D1 D7
    # c returns D1
    # d never returns
    # opted-out player also returns D1 and must be excluded
    fixtures = [
      {"cohort-a", [1, 3, 7, 14, 30], false},
      {"cohort-b", [1, 7], false},
      {"cohort-c", [1], false},
      {"cohort-d", [], false},
      {"cohort-opt", [1], true}
    ]

    Enum.each(fixtures, fn {install, returns, opt_out} ->
      events =
        [%{day: @install_on, name: "session_start"}] ++
          Enum.map(returns, fn offset ->
            %{day: Date.add(@install_on, offset), name: "heartbeat"}
          end)

      RetentionSimulator.insert_fixture_player(game, %{
        install_id: install,
        install_on: @install_on,
        platform: "android",
        app_version: "0.5.0",
        locale: "en-US",
        opt_out: opt_out,
        events: events
      })
    end)
  end

  defp cell(cohort, offset), do: Enum.find(cohort.cells, &(&1.offset == offset))

  defp first_seen_row(game_id, player_id) do
    %{columns: columns, rows: [row]} =
      Repo.query!(
        """
        SELECT source, first_seen_on, first_event_name, first_event_at, country
        FROM player_first_seen
        WHERE game_id = $1::uuid AND player_id = $2::uuid
        """,
        [dump_uuid(game_id), dump_uuid(player_id)]
      )

    columns |> Enum.zip(row) |> Map.new()
  end

  defp dump_uuid(id) do
    {:ok, dumped} = Ecto.UUID.dump(id)
    dumped
  end
end
