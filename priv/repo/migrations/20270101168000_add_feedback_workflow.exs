defmodule Chronogame.Repo.Migrations.AddFeedbackWorkflow do
  use Ecto.Migration

  def change do
    alter table(:feedback_entries) do
      add :kind, :string, null: false, default: "feedback"
      add :status, :string, null: false, default: "new"
      add :tags, {:array, :string}, null: false, default: []
      add :admin_note, :text
      add :read_at, :utc_datetime
      add :session_id, :string
      add :attempt_id, :string
      add :platform, :string
      add :severity, :string
      add :steps, :text
      add :expected, :text
      add :actual, :text
      add :crash_issue_id, references(:crash_issues, type: :binary_id, on_delete: :nilify_all)
      add :merged_into_id, references(:feedback_entries, type: :binary_id, on_delete: :nilify_all)
      add :plus_one_count, :integer, null: false, default: 0
    end

    create index(:feedback_entries, [:game_id, :kind, :status, :inserted_at])
    create index(:feedback_entries, [:game_id, :read_at])
    create index(:feedback_entries, [:game_id, :session_id])
    create index(:feedback_entries, [:game_id, :attempt_id])
    create index(:feedback_entries, [:game_id, :platform])
    create index(:feedback_entries, [:game_id, :app_version])
    create index(:feedback_entries, [:crash_issue_id])
    create index(:feedback_entries, [:merged_into_id])
  end
end
