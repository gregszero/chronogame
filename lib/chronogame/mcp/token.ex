defmodule Chronogame.MCP.Token do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "mcp_tokens" do
    field :name, :string
    field :token_prefix, :string
    field :token_hash, :string
    field :game_ids, {:array, :string}, default: []
    field :revoked_at, :utc_datetime
    field :last_used_at, :utc_datetime
    field :raw_token, :string, virtual: true, redact: true

    belongs_to :admin, Chronogame.Accounts.Admin

    timestamps(type: :utc_datetime)
  end

  def changeset(token, attrs) do
    token
    |> cast(attrs, [
      :admin_id,
      :name,
      :token_prefix,
      :token_hash,
      :game_ids,
      :revoked_at,
      :last_used_at
    ])
    |> validate_required([:admin_id, :name, :token_prefix, :token_hash])
    |> unique_constraint(:token_hash)
  end
end
