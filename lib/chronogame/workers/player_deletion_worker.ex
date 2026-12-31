defmodule Chronogame.Workers.PlayerDeletionWorker do
  use Oban.Worker, queue: :privacy, max_attempts: 5

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"game_id" => game_id, "player_id" => player_id}}) do
    case Chronogame.Privacy.delete_player_data(game_id, player_id) do
      {:ok, _} -> :ok
      {:error, :not_found} -> :ok
    end
  end
end
