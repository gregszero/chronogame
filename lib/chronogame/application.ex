defmodule Chronogame.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      ChronogameWeb.Telemetry,
      Chronogame.Repo,
      {Oban, Application.fetch_env!(:chronogame, Oban)},
      {DNSCluster, query: Application.get_env(:chronogame, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Chronogame.PubSub},
      ChronogameWeb.Presence,
      Chronogame.LiveActivity,
      Chronogame.RateLimit,
      ChronogameWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: Chronogame.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    ChronogameWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
