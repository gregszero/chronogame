defmodule Chronogame.Repo.Migrations.CreateExperiments do
  use Ecto.Migration

  def change do
    create table(:experiments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :key, :string, null: false
      add :name, :string, null: false
      add :description, :string
      add :status, :string, null: false, default: "draft"
      add :assignment_version, :integer, null: false, default: 1
      add :targeting_platforms, {:array, :string}, null: false, default: []
      add :targeting_min_app_version, :string
      add :targeting_max_app_version, :string
      add :primary_metrics, {:array, :string}, null: false, default: []
      add :started_at, :utc_datetime_usec
      add :stopped_at, :utc_datetime_usec

      timestamps(type: :utc_datetime)
    end

    create unique_index(:experiments, [:game_id, :key])
    create index(:experiments, [:game_id, :status])

    create table(:experiment_variants, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :experiment_id, references(:experiments, type: :binary_id, on_delete: :delete_all),
        null: false

      add :key, :string, null: false
      add :name, :string, null: false
      add :weight, :integer, null: false, default: 1
      add :params, :map, null: false, default: %{}
      add :is_control, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:experiment_variants, [:experiment_id, :key])
    create index(:experiment_variants, [:experiment_id])

    create table(:experiment_assignments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false

      add :experiment_id, references(:experiments, type: :binary_id, on_delete: :delete_all),
        null: false

      add :player_key, :string, null: false
      add :variant_key, :string, null: false
      add :assignment_version, :integer, null: false
      add :platform, :string
      add :app_version, :string
      add :assigned_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:experiment_assignments, [:experiment_id, :player_key])
    create index(:experiment_assignments, [:game_id, :player_key])

    create table(:experiment_exposures, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false

      add :experiment_id, references(:experiments, type: :binary_id, on_delete: :delete_all),
        null: false

      add :player_key, :string, null: false
      add :variant_key, :string, null: false
      add :assignment_version, :integer, null: false
      add :event_id, :uuid
      add :exposed_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:experiment_exposures, [:experiment_id, :player_key])
    create index(:experiment_exposures, [:game_id, :player_key])
  end
end
