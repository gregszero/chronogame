defmodule Chronogame.Repo.Migrations.AddReplayRecordingSettings do
  use Ecto.Migration

  def change do
    alter table(:games) do
      add :replays_enabled, :boolean, null: false, default: true
      add :replays_sample_rate, :float, null: false, default: 1.0
    end
  end
end
