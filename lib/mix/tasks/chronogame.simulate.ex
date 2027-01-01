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

    Process.sleep(interval)
    loop(keys, base, interval, count, sent + 1)
  end

  defp send_event(base, game, api_key) do
    install = "#{game.slug}-live-#{Enum.random(1..8)}"

    body = %{
      events: [
        %{
          event_id: Ecto.UUID.generate(),
          name:
            Enum.random(["session_start", "heartbeat", "map_open", "clue_found", "match_join"]),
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
          payload: %{source: "simulator"}
        }
      ]
    }

    Req.post!("#{base}/api/v1/events",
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
