defmodule Chronogame.PrivacyTest do
  use Chronogame.DataCase, async: false
  use Oban.Testing, repo: Chronogame.Repo

  alias Chronogame.{Analytics, Games, Players, Privacy, Repo}

  test "deletes player events and anonymizes the player row" do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "privacy-game", platforms: ["ios"]})
    install = "privacy-install"

    event = %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "session_start",
      "install_id" => install,
      "session_id" => "s1",
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "platform" => "ios"
    }

    {:ok, _} = Analytics.ingest_batch(game, %{"events" => [event]})
    player = Players.get_player_by_install(game.id, install)
    assert player

    {:ok, job} = Privacy.request_deletion(game, install)
    assert_enqueued(worker: Chronogame.Workers.PlayerDeletionWorker)
    assert :ok = perform_job(Chronogame.Workers.PlayerDeletionWorker, job.args)

    %{rows: [[count]]} =
      Repo.query!("SELECT COUNT(*) FROM events WHERE player_id = $1", [uuid(player.id)])

    assert count == 0
    reloaded = Repo.get!(Chronogame.Players.Player, player.id)
    assert reloaded.anonymized_at
    refute reloaded.install_id == install
  end

  defp uuid(id) do
    {:ok, dumped} = Ecto.UUID.dump(id)
    dumped
  end
end
