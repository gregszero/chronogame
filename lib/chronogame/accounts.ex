defmodule Chronogame.Accounts do
  @moduledoc """
  The Accounts context. Admins are created by seed or mix task; there is no public sign-up.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo

  alias Chronogame.Accounts.{Admin, AdminToken, AdminNotifier}

  ## Database getters

  def get_admin_by_email(email) when is_binary(email) do
    Repo.get_by(Admin, email: email)
  end

  def get_admin_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    admin = Repo.get_by(Admin, email: email)
    if Admin.valid_password?(admin, password), do: admin
  end

  def get_admin!(id), do: Repo.get!(Admin, id)

  ## Admin registration (internal only)

  def register_admin(attrs) do
    %Admin{}
    |> Admin.email_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Creates a confirmed admin with a password. Used by seeds and the mix task.
  """
  def create_admin_with_password(email, password) do
    Repo.transact(fn ->
      with {:ok, admin} <- register_admin(%{email: email}),
           {:ok, {admin, _tokens}} <- update_admin_password(admin, %{password: password}),
           {:ok, admin} <- admin |> Admin.confirm_changeset() |> Repo.update() do
        {:ok, admin}
      end
    end)
  end

  ## Settings

  def sudo_mode?(admin, minutes \\ -20)

  def sudo_mode?(%Admin{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_admin, _minutes), do: false

  def change_admin_email(admin, attrs \\ %{}, opts \\ []) do
    Admin.email_changeset(admin, attrs, opts)
  end

  def update_admin_email(admin, token) do
    context = "change:#{admin.email}"

    Repo.transact(fn ->
      with {:ok, query} <- AdminToken.verify_change_email_token_query(token, context),
           %AdminToken{sent_to: email} <- Repo.one(query),
           {:ok, admin} <- Repo.update(Admin.email_changeset(admin, %{email: email})),
           {_count, _result} <-
             Repo.delete_all(from(AdminToken, where: [admin_id: ^admin.id, context: ^context])) do
        {:ok, admin}
      else
        _ -> {:error, :transaction_aborted}
      end
    end)
  end

  def change_admin_password(admin, attrs \\ %{}, opts \\ []) do
    Admin.password_changeset(admin, attrs, opts)
  end

  def update_admin_password(admin, attrs) do
    admin
    |> Admin.password_changeset(attrs)
    |> update_admin_and_delete_all_tokens()
  end

  ## Session

  def generate_admin_session_token(admin) do
    {token, admin_token} = AdminToken.build_session_token(admin)
    Repo.insert!(admin_token)
    token
  end

  def get_admin_by_session_token(token) do
    {:ok, query} = AdminToken.verify_session_token_query(token)
    Repo.one(query)
  end

  def get_admin_by_magic_link_token(token) do
    with {:ok, query} <- AdminToken.verify_magic_link_token_query(token),
         {admin, _token} <- Repo.one(query) do
      admin
    else
      _ -> nil
    end
  end

  def login_admin_by_magic_link(token) do
    {:ok, query} = AdminToken.verify_magic_link_token_query(token)

    case Repo.one(query) do
      {%Admin{confirmed_at: nil, hashed_password: hash}, _token} when not is_nil(hash) ->
        raise """
        magic link log in is not allowed for unconfirmed users with a password set!

        This cannot happen with the default implementation, which indicates that you
        might have adapted the code to a different use case. Please make sure to read the
        "Mixing magic link and password registration" section of `mix help phx.gen.auth`.
        """

      {%Admin{confirmed_at: nil} = admin, _token} ->
        admin
        |> Admin.confirm_changeset()
        |> update_admin_and_delete_all_tokens()

      {admin, token} ->
        Repo.delete!(token)
        {:ok, {admin, []}}

      nil ->
        {:error, :not_found}
    end
  end

  def deliver_admin_update_email_instructions(
        %Admin{} = admin,
        current_email,
        update_email_url_fun
      )
      when is_function(update_email_url_fun, 1) do
    {encoded_token, admin_token} = AdminToken.build_email_token(admin, "change:#{current_email}")

    Repo.insert!(admin_token)
    AdminNotifier.deliver_update_email_instructions(admin, update_email_url_fun.(encoded_token))
  end

  def deliver_login_instructions(%Admin{} = admin, magic_link_url_fun)
      when is_function(magic_link_url_fun, 1) do
    {encoded_token, admin_token} = AdminToken.build_email_token(admin, "login")
    Repo.insert!(admin_token)
    AdminNotifier.deliver_login_instructions(admin, magic_link_url_fun.(encoded_token))
  end

  def delete_admin_session_token(token) do
    Repo.delete_all(from(AdminToken, where: [token: ^token, context: "session"]))
    :ok
  end

  defp update_admin_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, admin} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(AdminToken, admin_id: admin.id)

        Repo.delete_all(
          from(t in AdminToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id))
        )

        {:ok, {admin, tokens_to_expire}}
      end
    end)
  end
end
