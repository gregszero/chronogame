defmodule Chronogame.EventExplorerTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Analytics, Games}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "explorer-game", platforms: ["android"]})

    ingest_hint(game, "harbor", "grandma")
    ingest_hint(game, "harbor", "grandma")
    ingest_hint(game, "harbor", "lantern")
    ingest_hint(game, "manor", "ledger")
    ingest_hint(game, "observatory", "compass")
    %{game: game}
  end

  test "filters recent events by payload property", %{game: game} do
    harbor =
      Analytics.list_recent_events(game_id: game.id, payload_key: "map", payload_value: "harbor")

    grandma =
      Analytics.list_recent_events(
        game_id: game.id,
        payload_key: "target",
        payload_value: "grandma"
      )

    assert length(harbor) == 3
    assert Enum.all?(harbor, &(&1.payload["map"] == "harbor"))
    assert length(grandma) == 2
  end

  test "breaks hint_used down by map, then by target within a map", %{game: game} do
    by_map = Analytics.payload_breakdown(game.id, name: "hint_used", property: "map", hours: 24)

    assert Enum.find(by_map, &(&1.value == "harbor")).count == 3
    assert Enum.find(by_map, &(&1.value == "manor")).count == 1

    by_target =
      Analytics.payload_breakdown(game.id,
        name: "hint_used",
        property: "target",
        map: "harbor",
        hours: 24
      )

    assert Enum.find(by_target, &(&1.value == "grandma")).count == 2
    assert Enum.find(by_target, &(&1.value == "lantern")).count == 1
    refute Enum.any?(by_target, &(&1.value == "ledger"))
  end

  defp ingest_hint(game, map, target) do
    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => "hint_used",
            "install_id" => "explorer-install",
            "session_id" => "s1",
            "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
            "platform" => "android",
            "payload" => %{
              "attempt_id" => Ecto.UUID.generate(),
              "map" => map,
              "target" => target,
              "source" => "wallet",
              "balance" => 2
            }
          }
        ]
      })
  end
end
