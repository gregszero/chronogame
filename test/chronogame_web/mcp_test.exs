defmodule ChronogameWeb.MCPTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.{Analytics, Games, MCP, Players}

  setup %{conn: conn} do
    admin = Chronogame.AccountsFixtures.admin_fixture()
    {:ok, game} = Games.create_game(%{name: "Demo", slug: "mcp-demo", platforms: ["android"]})
    {:ok, other} = Games.create_game(%{name: "Other", slug: "mcp-other", platforms: ["ios"]})

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          event("session_started", "mcp-player", "mcp-sess", %{}),
          event("hint_used", "mcp-player", "mcp-sess", %{"map" => "harbor", "target" => "lantern"}),
          event("case_completed", "mcp-player", "mcp-sess", %{"map" => "harbor"})
        ]
      })

    {:ok, token} = MCP.create_token(admin, "reader", [game.id])

    %{
      conn: conn,
      admin: admin,
      game: game,
      other: other,
      token: token.raw_token,
      token_row: token
    }
  end

  test "rejects missing and revoked tokens", %{conn: conn, token_row: token_row} do
    conn = post(conn, "/mcp", rpc("tools/list"))
    assert json_response(conn, 401)["error"] == "unauthorized"

    {:ok, _} = MCP.revoke_token(token_row)

    denied =
      build_conn()
      |> put_req_header("authorization", "Bearer #{token_row.raw_token}")
      |> post("/mcp", rpc("tools/list"))

    assert json_response(denied, 401)["error"] == "unauthorized"
  end

  test "enforces game scope", %{token: token, other: other} do
    body =
      mcp(token, "tools/call", %{
        "name" => "get_overview",
        "arguments" => %{"game" => other.slug}
      })

    assert body["error"]["message"] =~ "scope"
  end

  test "lists only read-only tools", %{token: token} do
    body = mcp(token, "tools/list", %{})
    names = Enum.map(body["result"]["tools"], & &1["name"])

    assert "list_games" in names
    assert "query_events" in names
    refute Enum.any?(names, &String.match?(&1, ~r/create|update|delete|write|insert|drop/i))
    assert names == Chronogame.MCP.Tools.names()
  end

  test "tool happy paths", %{token: token, game: game} do
    assert mcp_tool(token, "list_games")["games"] != []

    overview = mcp_tool(token, "get_overview", %{"game" => game.slug, "days" => 7})
    assert overview["events"] >= 3

    events =
      mcp_tool(token, "query_events", %{"game" => game.slug, "name" => "hint_used", "limit" => 10})

    assert hd(events["events"])["name"] == "hint_used"
    assert hd(events["events"])["player_id"]

    breakdown =
      mcp_tool(token, "event_breakdown", %{
        "game" => game.slug,
        "name" => "hint_used",
        "property" => "map"
      })

    assert Enum.any?(breakdown["rows"], &(&1["value"] == "harbor"))

    sessions = mcp_tool(token, "list_sessions", %{"game" => game.slug})
    assert Enum.any?(sessions["sessions"], &(&1["session_id"] == "mcp-sess"))

    session = mcp_tool(token, "get_session", %{"game" => game.slug, "session_id" => "mcp-sess"})
    assert session["summary"]["event_count"] >= 3

    replay =
      mcp_tool(token, "get_replay_summary", %{"game" => game.slug, "session_id" => "mcp-sess"})

    assert is_list(replay["cases"])
    refute Map.has_key?(replay, "frames")

    heatmap = mcp_tool(token, "get_heatmap_summary", %{"game" => game.slug, "map_id" => "harbor"})
    assert is_map(heatmap["totals"])

    assert is_list(mcp_tool(token, "list_issues", %{"game" => game.slug})["issues"])
    assert is_list(mcp_tool(token, "list_feedback", %{"game" => game.slug})["feedback"])

    funnel =
      mcp_tool(token, "funnel", %{
        "game" => game.slug,
        "steps" => ["session_started", "case_completed"]
      })

    assert length(funnel["steps"]) == 2

    retention = mcp_tool(token, "retention", %{"game" => game.slug})
    assert Map.has_key?(retention, "d1")
    assert Map.has_key?(retention, "d30")

    players = mcp_tool(token, "players", %{"game" => game.slug})
    assert players["total"] >= 1
    refute inspect(players) =~ "mcp-player"

    performance = mcp_tool(token, "performance", %{"game" => game.slug, "days" => 7})
    assert is_map(performance["kpis"])
    assert Map.has_key?(performance["kpis"], "median_fps")
  end

  test "caps query limits and hides opted-out players", %{token: token, game: game} do
    {:ok, _} = Players.set_opt_out(game.id, "mcp-player", true)

    events = mcp_tool(token, "query_events", %{"game" => game.slug, "limit" => 500})
    assert events["limit"] == 100
    assert events["events"] == []

    players = mcp_tool(token, "players", %{"game" => game.slug})
    assert players["total"] == 0
  end

  defp mcp(token, method, params) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> post("/mcp", rpc(method, params))
    |> json_response(200)
  end

  defp mcp_tool(token, name, args \\ %{}) do
    body = mcp(token, "tools/call", %{"name" => name, "arguments" => args})
    body["result"]["structuredContent"]
  end

  defp rpc(method, params \\ %{}) do
    %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params}
  end

  defp event(name, install, session, payload) do
    %{
      "event_id" => Ecto.UUID.generate(),
      "name" => name,
      "install_id" => install,
      "session_id" => session,
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "platform" => "android",
      "payload" => payload
    }
  end
end
