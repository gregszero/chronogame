defmodule Mix.Tasks.Chronogame.SimulateRetention do
  @shortdoc "Insert historical cohort events for the retention dashboard"
  @moduledoc """
  Writes deterministic historical install cohorts directly to the database.
  Event ingest rejects timestamps more than 7 days from server time, so this
  task bypasses the API and records first-seen plus daily activity.

      mix chronogame.simulate_retention
      mix chronogame.simulate_retention --game loupe --days 45
  """
  use Mix.Task

  @impl true
  def run(args) do
    if Mix.env() == :prod do
      Mix.raise("mix chronogame.simulate_retention is for development only")
    end

    Mix.Task.run("app.start")

    {opts, _, _} =
      OptionParser.parse(args, strict: [game: :string, days: :integer])

    slug = opts[:game] || "loupe"
    days = opts[:days] || 45
    game = Chronogame.Games.get_game_by_slug(slug) || Mix.raise("Unknown game #{slug}")

    Chronogame.Analytics.RetentionSimulator.simulate(game, days: days, as_of: Date.utc_today())
    Mix.shell().info("Simulated #{days} days of retention cohorts for #{game.slug}")
  end
end
