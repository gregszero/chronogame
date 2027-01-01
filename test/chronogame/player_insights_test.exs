defmodule Chronogame.PlayerInsightsTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Analytics, Crashes, Games, Players, Privacy}
  alias Chronogame.Players.Insights

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "insights-game", platforms: ["android", "ios"]})

    %{game: game}
  end

  test "stores optional device fields and keeps the latest value per player", %{game: game} do
    ingest(game, "install-a", %{
      "device_model" => "Pixel 6a",
      "device_type" => "phone",
      "os_name" => "Android",
      "os_version" => "13",
      "app_version" => "0.4.2",
      "content_version" => "c2",
      "platform" => "android",
      "device_tier" => "mid"
    })

    ingest(game, "install-a", %{
      "device_model" => "Pixel 8",
      "os_version" => "14",
      "app_version" => "0.5.0",
      "content_version" => "c3"
    })

    player = Players.get_player_by_install(game.id, "install-a")
    assert player.device_model == "Pixel 8"
    assert player.device_type == "phone"
    assert player.os_name == "Android"
    assert player.os_version == "14"
    assert player.app_version == "0.5.0"
    assert player.content_version == "c3"
    assert player.platform == "android"
  end

  test "counts unique players, not events, and splits new vs returning", %{game: game} do
    now = DateTime.utc_now()

    ingest(game, "new-player", %{
      "timestamp" => DateTime.to_iso8601(now),
      "platform" => "android",
      "app_version" => "0.5.0"
    })

    ingest(game, "new-player", %{
      "timestamp" => DateTime.to_iso8601(now),
      "platform" => "android",
      "app_version" => "0.5.0"
    })

    ingest(game, "returning-player", %{
      "timestamp" => now |> DateTime.add(-2, :day) |> DateTime.to_iso8601(),
      "platform" => "ios",
      "app_version" => "0.4.2"
    })

    ingest(game, "returning-player", %{
      "timestamp" => DateTime.to_iso8601(now),
      "platform" => "ios",
      "app_version" => "0.5.0"
    })

    snapshot = Insights.snapshot(game.id, range: "24h")
    assert snapshot.all_time == 2
    assert snapshot.range_total == 2
    assert snapshot.new_players == 1
    assert snapshot.returning_players == 1
  end

  test "excludes opted-out and deleted players", %{game: game} do
    ingest(game, "keep-me", %{"platform" => "android", "app_version" => "0.5.0"})
    ingest(game, "opt-out", %{"platform" => "android", "app_version" => "0.5.0"})
    ingest(game, "delete-me", %{"platform" => "ios", "app_version" => "0.4.2"})

    {:ok, _} = Players.set_opt_out(game.id, "opt-out", true)
    player = Players.get_player_by_install(game.id, "delete-me")
    {:ok, _} = Privacy.delete_player_data(game.id, player.id)

    snapshot = Insights.snapshot(game.id, range: "all")
    assert snapshot.all_time == 1
    assert snapshot.range_total == 1
    platforms = Enum.map(snapshot.breakdowns.platform, & &1.value)
    assert platforms == ["android"]
  end

  test "cross-filters breakdowns by latest player attributes", %{game: game} do
    ingest(game, "android-high", %{
      "platform" => "android",
      "device_tier" => "high",
      "device_model" => "Pixel 8",
      "os_name" => "Android",
      "os_version" => "14",
      "app_version" => "0.5.0",
      "content_version" => "c3"
    })

    ingest(game, "ios-mid", %{
      "platform" => "ios",
      "device_tier" => "mid",
      "device_model" => "iPhone 12",
      "os_name" => "iOS",
      "os_version" => "16.7",
      "app_version" => "0.4.2",
      "content_version" => "c2"
    })

    snapshot = Insights.snapshot(game.id, range: "7d", filters: %{"platform" => "android"})
    assert snapshot.range_total == 1
    assert Enum.map(snapshot.breakdowns.device, & &1.value) == ["Pixel 8"]
    assert Enum.map(snapshot.breakdowns.os, & &1.value) == ["Android 14"]
    assert Enum.map(snapshot.breakdowns.app_version, & &1.value) == ["0.5.0"]
    assert Enum.map(snapshot.breakdowns.content_version, & &1.value) == ["c3"]
    assert Enum.sort(Enum.map(snapshot.breakdowns.platform, & &1.value)) == ["android", "ios"]
  end

  test "older events do not overwrite newer player attributes", %{game: game} do
    now = DateTime.utc_now()

    ingest(game, "install-late", %{
      "timestamp" => DateTime.to_iso8601(now),
      "app_version" => "0.5.0",
      "content_version" => "c3",
      "device_model" => "Pixel 8"
    })

    ingest(game, "install-late", %{
      "timestamp" => now |> DateTime.add(-2, :day) |> DateTime.to_iso8601(),
      "app_version" => "0.4.1",
      "content_version" => "c1",
      "device_model" => "Pixel 6a"
    })

    player = Players.get_player_by_install(game.id, "install-late")
    assert player.app_version == "0.5.0"
    assert player.content_version == "c3"
    assert player.device_model == "Pixel 8"
  end

  test "fills device attributes from Sentry crash contexts", %{game: game} do
    ingest(game, "crash-install", %{"platform" => "android", "app_version" => "0.5.0"})

    {:ok, _} =
      Crashes.ingest_event(game, %{
        "event_id" => "dddddddddddddddddddddddddddddddd",
        "platform" => "android",
        "release" => "loupe@0.5.0",
        "user" => %{"id" => "crash-install"},
        "exception" => %{"values" => [%{"type" => "Error", "value" => "boom"}]},
        "contexts" => %{
          "device" => %{"model" => "Pixel 8", "family" => "phone"},
          "os" => %{"name" => "Android", "version" => "14"}
        }
      })

    player = Players.get_player_by_install(game.id, "crash-install")
    assert player.device_model == "Pixel 8"
    assert player.device_type == "phone"
    assert player.os_name == "Android"
    assert player.os_version == "14"
  end

  defp ingest(game, install_id, extra) do
    event =
      Map.merge(
        %{
          "event_id" => Ecto.UUID.generate(),
          "name" => "session_start",
          "install_id" => install_id,
          "session_id" => "#{install_id}-s1",
          "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
          "payload" => %{}
        },
        extra
      )

    {:ok, result} = Analytics.ingest_batch(game, %{"events" => [event]})
    assert result.accepted == 1
    result
  end
end
