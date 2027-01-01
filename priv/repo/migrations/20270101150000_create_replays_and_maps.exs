defmodule Chronogame.Repo.Migrations.CreateReplaysAndMaps do
  use Ecto.Migration

  def change do
    create table(:replay_chunks, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :install_id, :string
      add :session_id, :string, null: false
      add :attempt_id, :string
      add :map, :string
      add :map_version, :string
      add :seq, :integer, null: false
      add :started_at, :utc_datetime_usec, null: false
      add :t_min, :integer, null: false, default: 0
      add :t_max, :integer, null: false, default: 0
      add :byte_size, :integer, null: false
      add :storage_key, :string, null: false
      add :viewport, :map, null: false, default: %{}
      add :bounds, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create unique_index(:replay_chunks, [:game_id, :session_id, :seq])
    create index(:replay_chunks, [:game_id, :session_id, :t_min])
    create index(:replay_chunks, [:game_id, :map])
    create index(:replay_chunks, [:player_id])

    create table(:game_maps, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :map_id, :string, null: false
      add :version, :string, null: false
      add :name, :string
      add :min_x, :float, null: false
      add :min_y, :float, null: false
      add :max_x, :float, null: false
      add :max_y, :float, null: false
      add :content_type, :string, null: false
      add :byte_size, :integer, null: false
      add :storage_key, :string, null: false
      add :width, :integer
      add :height, :integer

      timestamps(type: :utc_datetime)
    end

    create unique_index(:game_maps, [:game_id, :map_id, :version])
    create index(:game_maps, [:game_id, :map_id])
  end
end
