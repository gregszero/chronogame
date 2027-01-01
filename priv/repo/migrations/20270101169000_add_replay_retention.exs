defmodule Chronogame.Repo.Migrations.AddReplayRetention do
  use Ecto.Migration

  def change do
    create table(:replay_session_pins, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :session_id, :string, null: false
      add :pinned, :boolean, null: false, default: true

      timestamps(type: :utc_datetime)
    end

    create unique_index(:replay_session_pins, [:game_id, :session_id])

    create table(:heatmap_grid_daily, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :day, :date, null: false
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :map, :string, null: false
      add :map_version, :string, null: false, default: ""
      add :platform, :string, null: false, default: ""
      add :kind, :string, null: false
      add :qx, :integer, null: false
      add :qy, :integer, null: false
      add :weight, :float, null: false, default: 0.0
      add :point_count, :bigint, null: false, default: 0
    end

    create unique_index(
             :heatmap_grid_daily,
             [:game_id, :day, :map, :map_version, :platform, :kind, :qx, :qy],
             name: :heatmap_grid_daily_unique_cell
           )

    create index(:heatmap_grid_daily, [:game_id, :map, :day])
    create index(:replay_chunks, [:started_at])
  end
end
