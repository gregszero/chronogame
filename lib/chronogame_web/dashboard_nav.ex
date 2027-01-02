defmodule ChronogameWeb.DashboardNav do
  @moduledoc """
  Sidebar structure, active-state matching, breadcrumbs, and game-switch targets.
  """

  def groups(current_game, badges \\ %{}) do
    if current_game do
      game_groups(current_game, badges)
    else
      all_games_groups()
    end
  end

  def active?(nil, _item), do: false

  def active?(path, %{match: {:exact, href}}) when is_binary(path) do
    normalize(path) == href
  end

  def active?(path, %{match: {:prefix, href}}) when is_binary(path) do
    path = normalize(path)
    path == href or String.starts_with?(path, href <> "/")
  end

  def active?(path, %{match: {:player_show, slug}}) when is_binary(path) do
    path = normalize(path)
    prefix = "/dashboard/games/#{slug}/players/"
    directory = "/dashboard/games/#{slug}/players/directory"

    String.starts_with?(path, prefix) and path != directory and
      not String.starts_with?(path, directory <> "/")
  end

  def active?(path, %{match: {:player_show_or_directory, slug}}) when is_binary(path) do
    path = normalize(path)
    directory = "/dashboard/games/#{slug}/players/directory"
    path == directory or active?(path, %{match: {:player_show, slug}})
  end

  def active?(path, %{match: {:admin_settings, true}}) when is_binary(path) do
    path = normalize(path)
    path == "/admins/settings" or String.starts_with?(path, "/admins/settings/confirm-email/")
  end

  def active?(_path, _item), do: false

  def breadcrumbs(path, current_game, page_title) do
    path = normalize(path || "")
    groups = groups(current_game)
    item = Enum.find_value(groups, fn group -> Enum.find(group.items, &active?(path, &1)) end)

    base =
      cond do
        item && current_game ->
          group = Enum.find(groups, fn g -> Enum.any?(g.items, &(&1.id == item.id)) end)
          group_crumb(group) ++ [%{label: item.label, href: item.href}]

        item ->
          [%{label: item.label, href: item.href}]

        true ->
          [%{label: page_title || "Dashboard", href: path}]
      end

    extra = extra_crumbs(path, current_game, page_title, item)
    crumbs = base ++ extra

    crumbs
    |> Enum.with_index()
    |> Enum.map(fn {crumb, index} ->
      Map.put(crumb, :current?, index == length(crumbs) - 1)
    end)
  end

  def switch_href(current_path, current_game, "all") do
    path = normalize(current_path || "")

    cond do
      path == "/dashboard/events" -> "/dashboard/events"
      current_game && String.ends_with?(path, "/events") -> "/dashboard/events"
      true -> "/dashboard"
    end
  end

  def switch_href(current_path, current_game, slug) when is_binary(slug) do
    suffix = preserved_suffix(current_path, current_game)
    "/dashboard/games/#{slug}#{suffix}"
  end

  defp all_games_groups do
    [
      %{
        id: "overview",
        label: "Overview",
        items: [
          item("overview", "Overview", "/dashboard", {:exact, "/dashboard"})
        ]
      },
      %{
        id: "gameplay",
        label: "Gameplay",
        items: [
          item("events", "Events", "/dashboard/events", {:exact, "/dashboard/events"})
        ]
      },
      settings_group(nil)
    ]
  end

  defp game_groups(game, badges) do
    slug = game.slug
    base = "/dashboard/games/#{slug}"

    [
      %{
        id: "overview",
        label: "Overview",
        items: [
          item("overview", "Overview", base, {:exact, base})
        ]
      },
      %{
        id: "players",
        label: "Players",
        items: [
          item("players-overview", "Overview", "#{base}/players", {:exact, "#{base}/players"}),
          item(
            "players-directory",
            "Directory",
            "#{base}/players/directory",
            {:player_show_or_directory, slug}
          ),
          item("retention", "Retention", "#{base}/retention", {:exact, "#{base}/retention"})
        ]
      },
      %{
        id: "sessions",
        label: "Sessions & Replays",
        items: [
          item("sessions", "Sessions", "#{base}/sessions", {:prefix, "#{base}/sessions"})
        ]
      },
      %{
        id: "gameplay",
        label: "Gameplay",
        items: [
          item("maps", "Maps/Heatmaps", "#{base}/maps", {:prefix, "#{base}/maps"}),
          item("events", "Events", "#{base}/events", {:exact, "#{base}/events"}),
          item("explorer", "Explorer", "#{base}/explorer", {:exact, "#{base}/explorer"})
        ]
      },
      %{
        id: "quality",
        label: "Quality",
        items: [
          item("issues", "Issues/Crashes", "#{base}/issues", {:prefix, "#{base}/issues"})
          |> Map.put(:badge, Map.get(badges, :issues_open, 0))
          |> Map.put(:badge_id, "issues-open-count"),
          item(
            "performance",
            "Performance",
            "#{base}/performance",
            {:exact, "#{base}/performance"}
          ),
          item("feedback", "Feedback", "#{base}/feedback", {:prefix, "#{base}/feedback"})
          |> Map.put(:badge, Map.get(badges, :feedback_unread, 0))
          |> Map.put(:badge_id, "feedback-unread-count")
        ]
      },
      %{
        id: "growth",
        label: "Growth",
        items: [
          item(
            "experiments",
            "Experiments",
            "#{base}/experiments",
            {:prefix, "#{base}/experiments"}
          )
        ]
      },
      settings_group(game)
    ]
  end

  defp settings_group(game) do
    items =
      [
        game &&
          item(
            "game-settings",
            "Game settings",
            "/dashboard/games/#{game.slug}/settings",
            {:exact, "/dashboard/games/#{game.slug}/settings"}
          ),
        item("games", "Games", "/dashboard/games", {:exact, "/dashboard/games"}),
        item(
          "mcp-tokens",
          "MCP tokens",
          "/admins/settings/mcp",
          {:exact, "/admins/settings/mcp"}
        ),
        item("admin", "Admin", "/admins/settings", {:admin_settings, true}),
        item(
          "live-dashboard",
          "LiveDashboard",
          "/admin/dashboard",
          {:prefix, "/admin/dashboard"}
        ),
        item("oban", "Oban", "/admin/oban", {:prefix, "/admin/oban"})
      ]
      |> Enum.filter(& &1)

    %{id: "settings", label: "Settings", items: items}
  end

  defp item(id, label, href, match) do
    %{id: id, label: label, href: href, match: match, badge: 0, badge_id: nil}
  end

  defp group_crumb(%{label: nil}), do: []
  defp group_crumb(%{label: "Overview"}), do: []
  defp group_crumb(%{label: label}), do: [%{label: label, href: nil}]

  defp extra_crumbs(path, current_game, page_title, item) do
    slug = current_game && current_game.slug

    cond do
      is_nil(slug) or is_nil(item) ->
        []

      item.id == "players-directory" and active?(path, %{match: {:player_show, slug}}) ->
        [%{label: page_title || "Player", href: path}]

      item.id == "sessions" and path != "/dashboard/games/#{slug}/sessions" ->
        [%{label: page_title || "Session", href: path}]

      item.id == "issues" and path != "/dashboard/games/#{slug}/issues" ->
        [%{label: page_title || "Issue", href: path}]

      item.id == "feedback" and path == "/dashboard/games/#{slug}/feedback/insights" ->
        [%{label: "Insights", href: path}]

      item.id == "feedback" and path != "/dashboard/games/#{slug}/feedback" ->
        [%{label: page_title || "Feedback", href: path}]

      item.id == "maps" and path != "/dashboard/games/#{slug}/maps" ->
        [%{label: page_title || "Map", href: path}]

      item.id == "experiments" and path != "/dashboard/games/#{slug}/experiments" ->
        [%{label: page_title || "Experiment", href: path}]

      item.id == "admin" and path != "/admins/settings" ->
        [%{label: page_title || "Confirm email", href: path}]

      true ->
        []
    end
  end

  defp preserved_suffix(current_path, current_game) do
    path = normalize(current_path || "")

    cond do
      is_nil(current_game) and path == "/dashboard/events" ->
        "/events"

      is_nil(current_game) ->
        ""

      true ->
        prefix = "/dashboard/games/#{current_game.slug}"

        if path == prefix do
          ""
        else
          suffix = String.replace_prefix(path, prefix, "")
          section_suffix(suffix)
        end
    end
  end

  defp section_suffix(""), do: ""

  defp section_suffix(suffix) do
    parts = String.split(suffix, "/", trim: true)

    case parts do
      ["players", "directory" | _] ->
        "/players/directory"

      ["players" | _] ->
        "/players"

      ["sessions" | _] ->
        "/sessions"

      ["issues" | _] ->
        "/issues"

      ["feedback", "insights" | _] ->
        "/feedback/insights"

      ["feedback" | _] ->
        "/feedback"

      ["maps" | _] ->
        "/maps"

      ["experiments" | _] ->
        "/experiments"

      [section] when section in ~w(events explorer retention performance settings) ->
        "/#{section}"

      _ ->
        ""
    end
  end

  defp normalize(path) when is_binary(path) do
    path
    |> String.split("?", parts: 2)
    |> hd()
    |> String.trim_trailing("/")
    |> case do
      "" -> "/"
      other -> other
    end
  end

  defp normalize(_), do: ""
end
