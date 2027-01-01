defmodule Chronogame.PayloadTest do
  use ExUnit.Case, async: true

  alias Chronogame.Analytics.Payload

  test "hint_used headline details are map and target" do
    summary =
      Payload.summarize(%{
        name: "hint_used",
        payload: %{
          "attempt_id" => "att-1",
          "map" => "harbor",
          "target" => "grandma",
          "source" => "wallet",
          "balance" => 2
        }
      })

    assert summary =~ "map=harbor"
    assert summary =~ "target=grandma"
    assert String.starts_with?(summary, "map=harbor · target=grandma")
  end

  test "hint_denied and hint_empty summaries omit target" do
    denied =
      Payload.summarize(%{
        name: "hint_denied",
        payload: %{"map" => "manor", "source" => "wallet", "reason" => "insufficient_balance"}
      })

    empty =
      Payload.summarize(%{
        name: "hint_empty",
        payload: %{"map" => "manor", "source" => "ad", "reason" => "no_remaining_targets"}
      })

    refute denied =~ "target="
    refute empty =~ "target="
    assert denied =~ "map=manor"
    assert empty =~ "reason=no_remaining_targets"
  end

  test "object_found summarizes finds and hinted count" do
    summary =
      Payload.summarize(%{
        name: "object_found",
        payload: %{
          "map" => "harbor",
          "finds" => [
            %{"id" => "grandma", "hint_used" => true},
            %{"id" => "lantern", "hint_used" => false}
          ]
        }
      })

    assert summary =~ "map=harbor"
    assert summary =~ "finds=2"
    assert summary =~ "hinted=1"
  end

  test "summarizer truncates long details" do
    summary =
      Payload.summarize(
        %{"map" => String.duplicate("harbor-", 20), "target" => "grandma"},
        max_len: 24
      )

    assert String.length(summary) == 24
    assert String.ends_with?(summary, "…")
  end
end
