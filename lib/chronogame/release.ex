defmodule Chronogame.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  import Ecto.Query, warn: false

  @app :chronogame

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  @doc """
  Creates the first admin from ADMIN_EMAIL and ADMIN_PASSWORD when the admins
  table is empty. Safe to run on every boot. Never logs the password.
  """
  def ensure_admin do
    load_app()

    if Process.whereis(Chronogame.Repo) do
      do_ensure_admin()
    else
      {:ok, result, _} =
        Ecto.Migrator.with_repo(Chronogame.Repo, fn _repo -> do_ensure_admin() end)

      result
    end
  end

  defp do_ensure_admin do
    alias Chronogame.Accounts
    alias Chronogame.Accounts.Admin
    alias Chronogame.Repo

    admin_count = Repo.aggregate(Admin, :count, :id)

    cond do
      admin_count > 0 ->
        IO.puts("Admin already present; skipping bootstrap")
        :ok

      true ->
        email = present_env("ADMIN_EMAIL")
        password = present_env("ADMIN_PASSWORD")

        if is_nil(email) or is_nil(password) do
          IO.puts("No admin exists and ADMIN_EMAIL/ADMIN_PASSWORD are unset; skipping bootstrap")
          :ok
        else
          case Accounts.create_admin_with_password(email, password) do
            {:ok, admin} ->
              IO.puts("Created first admin #{admin.email}")
              :ok

            {:error, reason} ->
              IO.puts("Could not create first admin: #{inspect(sanitize_error(reason))}")
              {:error, reason}
          end
        end
    end
  end

  defp present_env(name) do
    case System.get_env(name) do
      value when is_binary(value) ->
        trimmed = String.trim(value)
        if trimmed == "", do: nil, else: trimmed

      _ ->
        nil
    end
  end

  defp sanitize_error(%Ecto.Changeset{} = changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, _opts} -> msg end)
  end

  defp sanitize_error(reason), do: reason

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
