defmodule Chronogame.ReleaseTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.Accounts
  alias Chronogame.Accounts.Admin
  alias Chronogame.Repo

  test "ensure_admin creates the first admin from env and is idempotent" do
    Repo.delete_all(Admin)

    System.put_env("ADMIN_EMAIL", "prod-admin@example.com")
    System.put_env("ADMIN_PASSWORD", "a-long-enough-password")

    assert :ok = Chronogame.Release.ensure_admin()
    assert Accounts.get_admin_by_email("prod-admin@example.com")

    assert :ok = Chronogame.Release.ensure_admin()
    assert Repo.aggregate(Admin, :count, :id) == 1
  after
    System.delete_env("ADMIN_EMAIL")
    System.delete_env("ADMIN_PASSWORD")
  end

  test "ensure_admin does nothing when credentials are missing" do
    Repo.delete_all(Admin)
    System.delete_env("ADMIN_EMAIL")
    System.delete_env("ADMIN_PASSWORD")

    assert :ok = Chronogame.Release.ensure_admin()
    assert Repo.aggregate(Admin, :count, :id) == 0
  end
end
