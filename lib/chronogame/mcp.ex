defmodule Chronogame.MCP do
  @moduledoc """
  Read-only MCP tokens and tool dispatch.
  """

  import Ecto.Query, warn: false

  alias Chronogame.MCP.{Token, Tools}
  alias Chronogame.Repo

  def list_tokens do
    Repo.all(from t in Token, order_by: [desc: t.inserted_at], preload: [:admin])
  end

  def create_token(admin, name, game_ids) when is_list(game_ids) do
    raw = "mcp_" <> Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

    %Token{}
    |> Token.changeset(%{
      admin_id: admin.id,
      name: name,
      token_prefix: String.slice(raw, 0, 12),
      token_hash: hash(raw),
      game_ids: Enum.map(game_ids, &to_string/1)
    })
    |> Repo.insert()
    |> case do
      {:ok, token} -> {:ok, %{token | raw_token: raw}}
      other -> other
    end
  end

  def revoke_token(%Token{} = token) do
    token
    |> Token.changeset(%{revoked_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end

  def authenticate(raw) when is_binary(raw) do
    token = Repo.get_by(Token, token_hash: hash(raw))

    cond do
      is_nil(token) ->
        {:error, :unauthorized}

      token.revoked_at ->
        {:error, :unauthorized}

      true ->
        token
        |> Token.changeset(%{last_used_at: DateTime.utc_now(:second)})
        |> Repo.update()

        {:ok, token}
    end
  end

  def authenticate(_), do: {:error, :unauthorized}

  def tools, do: Tools.definitions()

  def call_tool(token, name, args), do: Tools.call(token, name, args || %{})

  defp hash(raw), do: :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
end
