defmodule Chronogame.Repo.Migrations.AddEventsSchemaFlag do
  use Ecto.Migration

  def change do
    alter table(:events) do
      add :schema_flag, :string
    end

    create index(:events, [:game_id, :schema_flag, :time])
  end
end
