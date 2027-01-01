defmodule Chronogame.Repo.Migrations.CreateMcpTokens do
  use Ecto.Migration

  def change do
    create table(:mcp_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :admin_id, references(:admins, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :token_prefix, :string, null: false
      add :token_hash, :string, null: false
      add :game_ids, {:array, :string}, null: false, default: []
      add :revoked_at, :utc_datetime
      add :last_used_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:mcp_tokens, [:token_hash])
    create index(:mcp_tokens, [:admin_id])
  end
end
