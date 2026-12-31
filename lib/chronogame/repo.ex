defmodule Chronogame.Repo do
  use Ecto.Repo,
    otp_app: :chronogame,
    adapter: Ecto.Adapters.Postgres
end
