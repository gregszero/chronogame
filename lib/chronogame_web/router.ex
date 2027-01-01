defmodule ChronogameWeb.Router do
  use ChronogameWeb, :router

  import ChronogameWeb.AdminAuth
  import Phoenix.LiveDashboard.Router
  import Oban.Web.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ChronogameWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_admin
    plug ChronogameWeb.Plugs.LoginRateLimit
  end

  pipeline :api do
    plug ChronogameWeb.Plugs.Cors
    plug :accepts, ["json"]
  end

  pipeline :api_preflight do
    plug ChronogameWeb.Plugs.Cors, enforce: true
  end

  pipeline :api_game do
    plug ChronogameWeb.Plugs.Cors, enforce: true
    plug :accepts, ["json"]
    plug ChronogameWeb.Plugs.ApiKeyAuth
  end

  pipeline :sentry do
    plug ChronogameWeb.Plugs.Cors, enforce: true
  end

  pipeline :uploads do
    plug ChronogameWeb.Plugs.Cors, enforce: true
  end

  scope "/", ChronogameWeb do
    pipe_through :browser
    get "/", PageController, :home
  end

  scope "/", ChronogameWeb do
    pipe_through :api
    get "/health", HealthController, :show
    get "/up", HealthController, :show
    post "/mcp", MCPController, :handle
  end

  scope "/api/v1", ChronogameWeb.Api do
    pipe_through :api_preflight

    options "/config", OptionsController, :ok
    options "/events", OptionsController, :ok
    options "/feedback", OptionsController, :ok
    options "/feedback/uploads", OptionsController, :ok
    options "/privacy/opt-out", OptionsController, :ok
    options "/privacy/delete", OptionsController, :ok
    options "/experiments", OptionsController, :ok
    options "/perf", OptionsController, :ok
    options "/replays/chunks", OptionsController, :ok
    options "/maps/:map_id", OptionsController, :ok
    options "/uploads/:token", OptionsController, :ok
  end

  scope "/api/v1", ChronogameWeb.Api do
    pipe_through :api_game

    get "/config", ConfigController, :show
    get "/experiments", ExperimentController, :index
    post "/events", EventController, :create
    post "/feedback", FeedbackController, :create
    post "/feedback/uploads", FeedbackController, :upload
    post "/privacy/opt-out", PrivacyController, :opt_out
    post "/privacy/delete", PrivacyController, :delete_player
    post "/perf", PerfController, :create
    post "/replays/chunks", ReplayController, :create
    put "/maps/:map_id", MapController, :upload
  end

  scope "/api/v1", ChronogameWeb.Api do
    pipe_through :uploads
    put "/uploads/:token", UploadController, :put
  end

  scope "/", ChronogameWeb do
    pipe_through :uploads
    get "/uploads/:token", Api.UploadController, :get
  end

  scope "/api", ChronogameWeb do
    pipe_through :sentry

    post "/:project_id/envelope", SentryController, :envelope
    post "/:project_id/store", SentryController, :store
    options "/:project_id/envelope", SentryController, :options
    options "/:project_id/store", SentryController, :options
  end

  scope "/", ChronogameWeb do
    pipe_through [:browser, :require_authenticated_admin]

    live_session :require_authenticated_admin,
      on_mount: [
        {ChronogameWeb.AdminAuth, :require_authenticated},
        {ChronogameWeb.DashboardHooks, :default}
      ] do
      live "/dashboard", DashboardLive.Overview, :all
      live "/dashboard/events", DashboardLive.Events, :all
      live "/dashboard/games", DashboardLive.Games, :index
      live "/dashboard/games/:game_slug", DashboardLive.Overview, :game
      live "/dashboard/games/:game_slug/events", DashboardLive.Events, :game
      live "/dashboard/games/:game_slug/explorer", DashboardLive.Explorer, :game
      live "/dashboard/games/:game_slug/retention", DashboardLive.Retention, :game
      live "/dashboard/games/:game_slug/sessions", DashboardLive.Sessions, :index
      live "/dashboard/games/:game_slug/sessions/:id", DashboardLive.Session, :show
      live "/dashboard/games/:game_slug/performance", DashboardLive.Performance, :index
      live "/dashboard/games/:game_slug/players", DashboardLive.Players, :index
      live "/dashboard/games/:game_slug/players/directory", DashboardLive.PlayersDirectory, :index
      live "/dashboard/games/:game_slug/players/:id", DashboardLive.Player, :show
      live "/dashboard/games/:game_slug/issues", DashboardLive.Issues, :index
      live "/dashboard/games/:game_slug/issues/:id", DashboardLive.Issue, :show

      live "/dashboard/games/:game_slug/issues/:issue_id/events/:event_id",
           DashboardLive.IssueEvent,
           :show

      live "/dashboard/games/:game_slug/feedback", DashboardLive.Feedback, :index
      live "/dashboard/games/:game_slug/feedback/insights", DashboardLive.Feedback, :insights
      live "/dashboard/games/:game_slug/feedback/:id", DashboardLive.FeedbackEntry, :show
      live "/dashboard/games/:game_slug/maps", DashboardLive.Maps, :index
      live "/dashboard/games/:game_slug/maps/:map_id", DashboardLive.MapShow, :show
      live "/dashboard/games/:game_slug/experiments", DashboardLive.Experiments, :index
      live "/dashboard/games/:game_slug/experiments/:id", DashboardLive.Experiment, :show
      live "/dashboard/games/:game_slug/settings", DashboardLive.GameSettings, :show

      live "/admins/settings", AdminLive.Settings, :edit
      live "/admins/settings/mcp", AdminLive.MCPTokens, :index
      live "/admins/settings/confirm-email/:token", AdminLive.Settings, :confirm_email
    end

    live_dashboard "/admin/dashboard",
      metrics: ChronogameWeb.Telemetry,
      on_mount: [{ChronogameWeb.AdminAuth, :require_authenticated}]

    oban_dashboard("/admin/oban",
      on_mount: [{ChronogameWeb.AdminAuth, :require_authenticated}]
    )

    get "/dashboard/files/*path", DashboardFileController, :show
    get "/dashboard/maps/:id", DashboardMapController, :show

    post "/admins/update-password", AdminSessionController, :update_password
  end

  scope "/", ChronogameWeb do
    pipe_through [:browser]

    live_session :current_admin,
      on_mount: [{ChronogameWeb.AdminAuth, :mount_current_scope}] do
      live "/admins/log-in", AdminLive.Login, :new
      live "/admins/log-in/:token", AdminLive.Confirmation, :new
    end

    post "/admins/log-in", AdminSessionController, :create
    delete "/admins/log-out", AdminSessionController, :delete
  end

  if Application.compile_env(:chronogame, :dev_routes) do
    scope "/dev" do
      pipe_through [:browser, :require_authenticated_admin]
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
