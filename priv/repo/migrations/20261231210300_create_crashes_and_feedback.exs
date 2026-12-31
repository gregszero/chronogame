defmodule Chronogame.Repo.Migrations.CreateCrashesAndFeedback do
  use Ecto.Migration

  def change do
    create table(:crash_issues, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :fingerprint, :string, null: false
      add :title, :string, null: false
      add :exception_type, :string
      add :culprit, :string
      add :status, :string, null: false, default: "unresolved"
      add :event_count, :integer, null: false, default: 0
      add :user_count, :integer, null: false, default: 0
      add :first_seen_at, :utc_datetime_usec, null: false
      add :last_seen_at, :utc_datetime_usec, null: false
      add :last_release, :string
      add :last_platform, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:crash_issues, [:game_id, :fingerprint])
    create index(:crash_issues, [:game_id, :status, :last_seen_at])

    create table(:crash_issue_users, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :issue_id, references(:crash_issues, type: :binary_id, on_delete: :delete_all),
        null: false

      add :user_key, :string, null: false
    end

    create unique_index(:crash_issue_users, [:issue_id, :user_key])

    create table(:crash_events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false

      add :issue_id, references(:crash_issues, type: :binary_id, on_delete: :delete_all),
        null: false

      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :event_id, :string, null: false
      add :session_id, :string
      add :release, :string
      add :platform, :string
      add :level, :string
      add :message, :text
      add :payload, :map, null: false, default: %{}
      add :attachments, {:array, :map}, null: false, default: []
      add :occurred_at, :utc_datetime_usec, null: false
      add :received_at, :utc_datetime_usec, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:crash_events, [:game_id, :event_id])
    create index(:crash_events, [:issue_id, :occurred_at])
    create index(:crash_events, [:player_id])

    create table(:feedback_entries, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :install_id, :string
      add :rating, :integer
      add :body, :text
      add :screenshot_key, :string
      add :app_version, :string
      add :build, :string
      add :context, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create index(:feedback_entries, [:game_id, :inserted_at])
    create index(:feedback_entries, [:player_id])
  end
end
