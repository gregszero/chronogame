defmodule Chronogame.Repo.Migrations.AddClientApiGaps do
  use Ecto.Migration

  def change do
    alter table(:games) do
      add :cors_origins, {:array, :string}, null: false, default: []
      add :strict_event_schema, :boolean, null: false, default: false
    end

    alter table(:feedback_entries) do
      add :map_id, :string
    end

    create index(:feedback_entries, [:game_id, :map_id])

    create table(:event_schemas, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :required_props, {:array, :string}, null: false, default: []

      timestamps(type: :utc_datetime)
    end

    create unique_index(:event_schemas, [:game_id, :name])
  end
end
