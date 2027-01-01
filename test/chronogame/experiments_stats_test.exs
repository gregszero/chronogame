defmodule Chronogame.ExperimentsStatsTest do
  use ExUnit.Case, async: true

  alias Chronogame.Experiments.Assigner
  alias Chronogame.Experiments.Stats

  test "assignment hash is deterministic and sticky for the same player and key" do
    variants = [
      %{key: "control", weight: 1},
      %{key: "generous", weight: 1}
    ]

    first = Assigner.choose_variant("device-123", "hint_difficulty", variants)
    second = Assigner.choose_variant("device-123", "hint_difficulty", variants)
    assert first.key == second.key

    assert Assigner.bucket("device-123", "hint_difficulty") ==
             Assigner.bucket("device-123", "hint_difficulty")
  end

  test "different players can land in different buckets" do
    buckets =
      for i <- 1..40 do
        Assigner.bucket("player-#{i}", "hint_difficulty")
      end

    assert length(Enum.uniq(buckets)) > 1
  end

  test "two-proportion z-test flags a large rate difference" do
    result = Stats.two_proportion_z(80, 100, 40, 100)
    assert result.significant
    assert result.p_value < 0.05
  end

  test "welch t-test flags a large mean difference" do
    a = Enum.map(1..30, fn i -> 10.0 + rem(i, 3) * 0.1 end)
    b = Enum.map(1..30, fn i -> 4.0 + rem(i, 3) * 0.1 end)
    result = Stats.welch_t(a, b)
    assert result.significant
    assert result.p_value < 0.05
  end

  test "srm flags a severe split mismatch" do
    result = Stats.srm(%{"control" => 900, "generous" => 100}, %{"control" => 1, "generous" => 1})
    assert result.mismatch
    assert result.p_value < 0.001
  end

  test "srm accepts a balanced split" do
    result = Stats.srm(%{"control" => 510, "generous" => 490}, %{"control" => 1, "generous" => 1})
    refute result.mismatch
  end

  test "wilson interval stays inside 0..1" do
    ci = Stats.wilson_ci(8, 10)
    assert ci.low >= 0
    assert ci.high <= 1
    assert ci.low < ci.high
  end
end
