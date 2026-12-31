defmodule Mix.Tasks.Chronogame.CreateAdmin do
  @shortdoc "Create a dashboard admin"
  @moduledoc """
  Creates a confirmed admin with a password.

      mix chronogame.create_admin admin@example.com 'a-long-password'
  """
  use Mix.Task

  @impl true
  def run([email, password]) do
    Mix.Task.run("app.start")

    case Chronogame.Accounts.create_admin_with_password(email, password) do
      {:ok, admin} -> Mix.shell().info("Created admin #{admin.email}")
      {:error, reason} -> Mix.raise("Could not create admin: #{inspect(reason)}")
    end
  end

  def run(_) do
    Mix.raise("Usage: mix chronogame.create_admin EMAIL PASSWORD")
  end
end
