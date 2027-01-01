defmodule Chronogame.Workers.ReplayRetentionWorker do
  use Oban.Worker, queue: :default, max_attempts: 3

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    {:ok, _result} = Chronogame.Replays.Retention.run()
    :ok
  end
end
