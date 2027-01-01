defmodule Mix.Tasks.Chronogame.Simulate do
  @shortdoc "Send fake events and Sentry envelopes to a running server"
  @moduledoc """
  Continuously posts fake analytics events and Sentry envelopes.

      mix chronogame.simulate
      mix chronogame.simulate --interval 800 --url http://localhost:4000
  """
  use Mix.Task

  @impl true
  def run(args) do
    if Mix.env() == :prod do
      Mix.raise("mix chronogame.simulate is for development only")
    end

    Mix.Task.run("app.start")

    {opts, _, _} =
      OptionParser.parse(args,
        strict: [interval: :integer, url: :string, count: :integer]
      )

    interval = opts[:interval] || 1000
    base = opts[:url] || "http://localhost:4000"
    count = opts[:count] || 0

    games = Chronogame.Games.list_games()

    if games == [] do
      Mix.raise("No games found. Run mix ecto.seed first.")
    end

    keys =
      Enum.map(games, fn game ->
        {:ok, key} = Chronogame.Games.create_api_key(game, "simulator")
        {game, key.raw_key}
      end)

    Mix.shell().info("Simulating traffic to #{base}. Ctrl-C to stop.")
    loop(keys, base, interval, count, 0)
  end

  defp loop(_keys, _base, _interval, count, sent) when count > 0 and sent >= count, do: :ok

  defp loop(keys, base, interval, count, sent) do
    {game, api_key} = Enum.random(keys)
    send_event(base, game, api_key)

    if rem(sent, 5) == 0 do
      send_crash(base, game)
    end

    if game.slug == "loupe" and rem(sent, 3) == 0 do
      send_replay(base, api_key, sent)
    end

    Process.sleep(interval)
    loop(keys, base, interval, count, sent + 1)
  end

  defp send_event(base, game, api_key) do
    install = "#{game.slug}-live-#{Enum.random(1..8)}"

    body = %{
      events: [
        %{
          event_id: Ecto.UUID.generate(),
          name: simulator_event_name(game),
          schema_version: 1,
          install_id: install,
          session_id: "#{install}-live",
          timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
          app_version: "0.5.0",
          content_version: "live",
          platform: Enum.random(game.platforms),
          device_tier: "high",
          device_model: "Pixel 8",
          device_type: "phone",
          os_name: "Android",
          os_version: "14",
          locale: "en-US",
          entitlements: %{},
          payload: simulator_payload(game)
        }
      ]
    }

    Req.post!("#{base}/api/v1/events",
      json: body,
      headers: [{"authorization", "Bearer #{api_key}"}]
    )
  end

  defp simulator_event_name(%{slug: "loupe"}) do
    Enum.random([
      "session_start",
      "heartbeat",
      "map_open",
      "clue_found",
      "hint_used",
      "object_found"
    ])
  end

  defp simulator_event_name(_game) do
    Enum.random(["session_start", "heartbeat", "map_open", "clue_found", "match_join"])
  end

  defp simulator_payload(%{slug: "loupe"}) do
    map = Enum.random(["harbor", "manor", "observatory"])
    target = Enum.random(["lantern", "grandma", "ledger", "compass"])
    {x, y} = object_xy(target)

    if Enum.random([true, false]) do
      %{
        "map" => map,
        "target" => target,
        "attempt_id" => Ecto.UUID.generate(),
        "source" => "simulator",
        "x" => x,
        "y" => y
      }
    else
      %{"map" => map, "source" => "simulator"}
    end
  end

  defp simulator_payload(_game), do: %{source: "simulator"}

  defp object_xy("lantern"), do: {2.4, 10.2}
  defp object_xy("grandma"), do: {-4.1, 16.4}
  defp object_xy("ledger"), do: {8.0, 6.5}
  defp object_xy("compass"), do: {0.2, 18.1}

  defp send_replay(base, api_key, sent) do
    map = Enum.random(["harbor", "manor", "observatory"])
    install = "loupe-live-#{Enum.random(1..8)}"
    session = "#{install}-heatmap-#{div(sent, 3)}"
    {x, y} = object_xy(Enum.random(["lantern", "grandma", "ledger", "compass"]))

    bounds =
      case map do
        "harbor" -> %{"min_x" => -12.5, "min_y" => 4.0, "max_x" => 18.0, "max_y" => 22.5}
        "manor" -> %{"min_x" => -8.0, "min_y" => -6.0, "max_x" => 16.0, "max_y" => 14.0}
        _ -> %{"min_x" => -10.0, "min_y" => 0.0, "max_x" => 10.0, "max_y" => 20.0}
      end

    frames =
      for n <- 0..4 do
        %{
          "t" => n * 250,
          "k" => "tap",
          "x" => x + :rand.uniform() - 0.5,
          "y" => y + :rand.uniform() - 0.5,
          "sx" => 640,
          "sy" => 360,
          "r" => if(n == 4, do: "found", else: "wrong")
        }
      end

    body = %{
      "session_id" => session,
      "player_id" => install,
      "attempt_id" => "sim-#{session}",
      "map" => map,
      "map_version" => "c3",
      "seq" => 0,
      "started_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => bounds,
      "frames" => frames
    }

    Req.post!("#{base}/api/v1/replays/chunks",
      json: body,
      headers: [{"authorization", "Bearer #{api_key}"}]
    )
  end

  defp send_crash(base, game) do
    event_id = Ecto.UUID.generate() |> String.replace("-", "")

    event = %{
      event_id: event_id,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      platform: "other",
      level: "error",
      release: "#{game.slug}@0.5.0",
      user: %{id: "#{game.slug}-live-1"},
      exception: %{
        values: [
          %{
            type: "SimulatedError",
            value: "live simulator crash",
            stacktrace: %{
              frames: [
                %{filename: "sim.gd", function: "tick", lineno: 10, in_app: true}
              ]
            }
          }
        ]
      }
    }

    envelope =
      [
        Jason.encode!(%{event_id: event_id}),
        Jason.encode!(%{type: "event", content_type: "application/json"}),
        Jason.encode!(event)
      ]
      |> Enum.join("\n")

    Req.post!("#{base}/api/#{game.sentry_project_id}/envelope/",
      body: envelope,
      headers: [
        {"content-type", "application/x-sentry-envelope"},
        {"x-sentry-auth", "Sentry sentry_version=7, sentry_key=#{game.sentry_public_key}"}
      ]
    )
  end
end
