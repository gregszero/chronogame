defmodule Chronogame.ReplaySettingsTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Games, Replays}
  alias Chronogame.AccountsFixtures

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "replay-settings", platforms: ["android"]})

    key = hd(game.api_keys).raw_key
    %{conn: conn, game: game, key: key}
  end

  test "new games enable replays at sample rate 1.0", %{game: game} do
    assert game.replays_enabled == true
    assert game.replays_sample_rate == 1.0
  end

  test "GET /api/v1/config includes replay recording flags", %{
    conn: conn,
    key: key,
    game: game
  } do
    body =
      conn
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/config")
      |> json_response(200)

    assert body["replays_enabled"] == true
    assert body["replays_sample_rate"] == 1.0

    {:ok, _} = Games.update_game(game, %{replays_enabled: false, replays_sample_rate: 0.25})

    updated =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/config")
      |> json_response(200)

    assert updated["replays_enabled"] == false
    assert updated["replays_sample_rate"] == 0.25
  end

  test "dashboard game settings save replay flags", %{conn: conn, game: game} do
    conn = log_in_admin(conn, AccountsFixtures.admin_fixture())
    {:ok, view, html} = live(conn, ~p"/dashboard/games/#{game.slug}/settings")

    assert html =~ "Replay recording"
    assert has_element?(view, "#replay-settings-form")
    assert has_element?(view, "#game_replays_enabled")
    assert has_element?(view, "#game_replays_sample_rate")

    view
    |> form("#replay-settings-form", %{
      "game" => %{
        "replays_enabled" => "false",
        "replays_sample_rate" => "0.4"
      }
    })
    |> render_submit()

    updated = Games.get_game!(game.id)
    assert updated.replays_enabled == false
    assert updated.replays_sample_rate == 0.4
  end

  test "dashboard rejects a sample rate outside 0-1", %{conn: conn, game: game} do
    conn = log_in_admin(conn, AccountsFixtures.admin_fixture())
    {:ok, view, _html} = live(conn, ~p"/dashboard/games/#{game.slug}/settings")

    html =
      view
      |> form("#replay-settings-form", %{
        "game" => %{
          "replays_enabled" => "true",
          "replays_sample_rate" => "1.5"
        }
      })
      |> render_submit()

    assert html =~ "must be less than or equal to 1"
    assert Games.get_game!(game.id).replays_sample_rate == 1.0
  end

  test "disabled games drop replay chunks with status disabled", %{
    conn: conn,
    key: key,
    game: game
  } do
    {:ok, _} = Games.update_game(game, %{replays_enabled: false})

    body =
      conn
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", sample_chunk(0))
      |> json_response(202)

    assert body["status"] == "disabled"
    assert body["session_id"] == "sess-replay"
    assert body["seq"] == 0
    assert Replays.list_chunks(game.id, "sess-replay") == []
  end

  test "disabled games drop oversized chunks instead of returning 413", %{
    conn: conn,
    key: key,
    game: game
  } do
    {:ok, _} = Games.update_game(game, %{replays_enabled: false})
    body = Jason.encode!(Map.put(sample_chunk(1), "pad", String.duplicate("a", 530_000)))

    response =
      conn
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", body)
      |> json_response(202)

    assert response["status"] == "disabled"
    assert Replays.list_chunks(game.id, "sess-replay") == []
  end

  test "enabled games still ingest replay chunks", %{conn: conn, key: key, game: game} do
    body =
      conn
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", sample_chunk(2))
      |> json_response(202)

    assert body["status"] == "accepted"
    assert length(Replays.list_chunks(game.id, "sess-replay")) == 1
  end

  test "sample rate must stay between 0 and 1", %{game: game} do
    assert {:ok, updated} = Games.update_game(game, %{replays_sample_rate: 0.0})
    assert updated.replays_sample_rate == 0.0

    assert {:error, changeset} = Games.update_game(game, %{replays_sample_rate: -0.1})
    assert changeset.errors[:replays_sample_rate]

    assert {:error, changeset} = Games.update_game(game, %{replays_sample_rate: 1.01})
    assert changeset.errors[:replays_sample_rate]
  end

  test "docs require clients to stop recording and describe the session coin flip" do
    docs = File.read!("docs/replays.md")

    assert docs =~ "replays_enabled"
    assert docs =~ "replays_sample_rate"
    assert docs =~ "must stop recording entirely"
    assert docs =~ "do not poll"
    assert docs =~ "deterministic per-session coin flip"
    assert docs =~ "`disabled`"
  end

  defp sample_chunk(seq) do
    %{
      "session_id" => "sess-replay",
      "player_id" => "replay-install",
      "attempt_id" => "att-1",
      "map" => "harbor",
      "map_version" => "c3",
      "seq" => seq,
      "started_at" => "2027-01-01T12:00:55Z",
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => %{"min_x" => -10, "min_y" => 2, "max_x" => 12, "max_y" => 20},
      "frames" => [
        %{"t" => 0, "k" => "state", "screen" => "case"}
      ]
    }
  end
end
