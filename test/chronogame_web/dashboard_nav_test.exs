defmodule ChronogameWeb.DashboardNavTest do
  use ExUnit.Case, async: true

  alias ChronogameWeb.DashboardNav

  @game %{slug: "loupe", name: "Loupe"}

  test "game-scoped groups include previously missing destinations" do
    labels =
      @game
      |> DashboardNav.groups()
      |> Enum.flat_map(& &1.items)
      |> Enum.map(& &1.label)

    for label <- [
          "Overview",
          "Directory",
          "Retention",
          "Sessions",
          "Maps/Heatmaps",
          "Events",
          "Explorer",
          "Issues/Crashes",
          "Performance",
          "Feedback",
          "Experiments",
          "Game settings",
          "MCP tokens",
          "Admin"
        ] do
      assert label in labels
    end
  end

  test "all-games groups keep overview, events, and settings without game-only pages" do
    groups = DashboardNav.groups(nil)
    labels = groups |> Enum.flat_map(& &1.items) |> Enum.map(& &1.label)

    assert "Overview" in labels
    assert "Events" in labels
    assert Enum.any?(groups, &(&1.id == "gameplay"))
    assert "Games" in labels
    refute "Directory" in labels
    refute "Game settings" in labels
  end

  test "active matching covers nested player, session, and issue routes" do
    groups = DashboardNav.groups(@game)
    items = Map.new(Enum.flat_map(groups, & &1.items), &{&1.id, &1})

    assert DashboardNav.active?("/dashboard/games/loupe", items["overview"])
    refute DashboardNav.active?("/dashboard/games/loupe/players", items["overview"])

    assert DashboardNav.active?("/dashboard/games/loupe/players", items["players-overview"])

    refute DashboardNav.active?(
             "/dashboard/games/loupe/players/directory",
             items["players-overview"]
           )

    assert DashboardNav.active?(
             "/dashboard/games/loupe/players/directory",
             items["players-directory"]
           )

    assert DashboardNav.active?("/dashboard/games/loupe/players/abc", items["players-directory"])
    refute DashboardNav.active?("/dashboard/games/loupe/players", items["players-directory"])

    assert DashboardNav.active?("/dashboard/games/loupe/sessions/sess-1", items["sessions"])
    assert DashboardNav.active?("/dashboard/games/loupe/issues/42", items["issues"])
    assert DashboardNav.active?("/dashboard/games/loupe/feedback/insights", items["feedback"])
    assert DashboardNav.active?("/admins/settings", items["admin"])
    refute DashboardNav.active?("/admins/settings/mcp", items["admin"])
    assert DashboardNav.active?("/admins/settings/mcp", items["mcp-tokens"])
  end

  test "breadcrumbs follow menu labels for nested pages" do
    crumbs =
      DashboardNav.breadcrumbs("/dashboard/games/loupe/players/directory", @game, "Directory")

    assert Enum.map(crumbs, & &1.label) == ["Players", "Directory"]
    assert List.last(crumbs).current?

    crumbs = DashboardNav.breadcrumbs("/dashboard/games/loupe/players/abc", @game, "Player abc")
    assert Enum.map(crumbs, & &1.label) == ["Players", "Directory", "Player abc"]
  end

  test "game switcher keeps the current section when possible" do
    assert DashboardNav.switch_href(
             "/dashboard/games/loupe/players/directory",
             @game,
             "supercreep"
           ) ==
             "/dashboard/games/supercreep/players/directory"

    assert DashboardNav.switch_href("/dashboard/games/loupe/players/abc", @game, "supercreep") ==
             "/dashboard/games/supercreep/players"

    assert DashboardNav.switch_href("/dashboard/games/loupe/events", @game, "all") ==
             "/dashboard/events"
  end
end
