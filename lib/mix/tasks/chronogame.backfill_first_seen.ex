defmodule Mix.Tasks.Chronogame.BackfillFirstSeen do
  @shortdoc "Rebuild player first-seen rows and daily activity from events"
  @moduledoc """
  Rebuilds `player_first_seen` and `player_daily_activity` from stored events.

      mix chronogame.backfill_first_seen
  """
  use Mix.Task

  @impl true
  def run(_args) do
    Mix.Task.run("app.start")
    Chronogame.Analytics.FirstSeen.backfill!()
    Mix.shell().info("Backfilled player first-seen and daily activity")
  end
end
