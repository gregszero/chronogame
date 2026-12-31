defmodule Chronogame.Repo.Migrations.CreateGamesPlayersAndActivity do
  use Ecto.Migration

  def change do
    create table(:games, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :slug, :string, null: false
      add :platforms, {:array, :string}, null: false, default: []
      add :sentry_project_id, :integer, null: false
      add :sentry_public_key, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:games, [:slug])
    create unique_index(:games, [:sentry_project_id])
    create unique_index(:games, [:sentry_public_key])

    execute(
      "CREATE SEQUENCE IF NOT EXISTS games_sentry_project_id_seq START WITH 1",
      "DROP SEQUENCE IF EXISTS games_sentry_project_id_seq"
    )

    create table(:game_api_keys, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :key_prefix, :string, null: false
      add :key_hash, :string, null: false
      add :last_used_at, :utc_datetime
      add :revoked_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:game_api_keys, [:key_hash])
    create index(:game_api_keys, [:game_id])

    create table(:players, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :install_id, :string, null: false
      add :external_player_id, :string
      add :platform, :string
      add :app_version, :string
      add :device_tier, :string
      add :locale, :string
      add :analytics_opt_out, :boolean, null: false, default: false
      add :first_seen_at, :utc_datetime_usec, null: false
      add :last_seen_at, :utc_datetime_usec, null: false
      add :anonymized_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:players, [:game_id, :install_id])
    create index(:players, [:game_id, :last_seen_at])

    create table(:player_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :delete_all)
      add :session_id, :string, null: false
      add :platform, :string
      add :app_version, :string
      add :started_at, :utc_datetime_usec, null: false
      add :last_event_at, :utc_datetime_usec, null: false
      add :event_count, :integer, null: false, default: 0

      timestamps(type: :utc_datetime)
    end

    create unique_index(:player_sessions, [:game_id, :session_id])
    create index(:player_sessions, [:player_id, :started_at])
    create index(:player_sessions, [:game_id, :last_event_at])

    create table(:ingested_event_ids, primary_key: false) do
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :event_id, :uuid, null: false
      add :received_at, :utc_datetime_usec, null: false
    end

    create unique_index(:ingested_event_ids, [:game_id, :event_id])
    create index(:ingested_event_ids, [:received_at])
  end
end
