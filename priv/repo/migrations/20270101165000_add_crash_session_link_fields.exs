defmodule Chronogame.Repo.Migrations.AddCrashSessionLinkFields do
  use Ecto.Migration

  def change do
    alter table(:crash_events) do
      add :attempt_id, :string
      add :session_link_source, :string
    end

    create index(:crash_events, [:game_id, :session_id])
    create index(:crash_events, [:game_id, :player_id, :occurred_at])
    create index(:crash_events, [:issue_id, :session_id])
  end
end
