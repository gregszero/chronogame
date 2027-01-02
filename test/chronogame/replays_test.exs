defmodule Chronogame.ReplaysTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.{Games, Maps, Players, Privacy, Replays}

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
       )

  setup %{conn: conn} do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "replay-game", platforms: ["android"]})
    key = hd(game.api_keys).raw_key
    %{conn: conn, game: game, key: key}
  end

  test "ingests a chunk and treats a duplicate seq as a no-op", %{
    conn: conn,
    key: key,
    game: game
  } do
    chunk = sample_chunk(0)

    first =
      conn
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", chunk)
      |> json_response(202)

    assert first["status"] == "accepted"

    second =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", chunk)
      |> json_response(202)

    assert second["status"] == "duplicate"
    assert length(Replays.list_chunks(game.id, "sess-replay")) == 1
  end

  test "rejects chunks over 512 KB", %{conn: conn, key: key} do
    body = Jason.encode!(Map.put(sample_chunk(1), "pad", String.duplicate("a", 530_000)))

    conn =
      conn
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", body)

    assert json_response(conn, 413)["max_bytes"] == 524_288
  end

  test "honors analytics opt-out", %{conn: conn, key: key, game: game} do
    {:ok, _} = Players.set_opt_out(game.id, "replay-install", true)

    body =
      conn
      |> put_req_header("x-api-key", key)
      |> put_req_header("content-type", "application/json")
      |> post(~p"/api/v1/replays/chunks", sample_chunk(2))
      |> json_response(202)

    assert body["status"] == "opted_out"
    assert Replays.list_chunks(game.id, "sess-replay") == []
  end

  test "privacy delete removes replay chunks", %{conn: conn, key: key, game: game} do
    conn
    |> put_req_header("x-api-key", key)
    |> put_req_header("content-type", "application/json")
    |> post(~p"/api/v1/replays/chunks", sample_chunk(3))
    |> json_response(202)

    player = Players.get_player_by_install(game.id, "replay-install")
    assert {:ok, :deleted} = Privacy.delete_player_data(game.id, player.id)
    assert Replays.list_chunks(game.id, "sess-replay") == []
  end

  test "uploads a versioned map image", %{conn: conn, key: key, game: game} do
    meta =
      Jason.encode!(%{
        "version" => "c3",
        "name" => "Harbor",
        "bounds" => %{"min_x" => -10, "min_y" => 2, "max_x" => 12, "max_y" => 20}
      })

    image = %Plug.Upload{path: write_png(), filename: "harbor.png", content_type: "image/png"}

    body =
      conn
      |> put_req_header("x-api-key", key)
      |> put(~p"/api/v1/maps/harbor", %{"image" => image, "meta" => meta})
      |> json_response(200)

    assert body["version"] == "c3"
    map = Maps.get_map(game.id, "harbor", "c3")
    assert map.min_x == -10.0
    assert {:ok, _} = Maps.get_image(map)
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
        %{"t" => 0, "k" => "state", "screen" => "case"},
        %{
          "t" => 100,
          "k" => "cam",
          "x" => 1.0,
          "y" => 8.0,
          "zoom" => 1.2,
          "yaw" => 15,
          "fp" => [[-2, 12], [4, 12], [4, 4], [-2, 4]]
        },
        %{
          "t" => 400,
          "k" => "tap",
          "x" => 1.2,
          "y" => 8.1,
          "sx" => 640,
          "sy" => 360,
          "r" => "found",
          "obj" => "grandma"
        }
      ]
    }
  end

  test "replay player draws map images north-up" do
    js = File.read!("assets/js/replay_player.js")
    docs = File.read!("docs/replays.md")

    assert js =~ "(wy - view.min_y)"
    assert js =~ "(wx - view.min_x)"
    assert js =~ "image top = min_y"
    refute js =~ "scale(1, -1)"
    refute js =~ "scale(scale, -scale)"
    assert docs =~ "Image top = `min_y` (north), left = `min_x`"
    assert docs =~ "image y = `(y - min_y) / (max_y - min_y) * height`"
  end

  defp write_png do
    path =
      Path.join(System.tmp_dir!(), "chronogame-map-#{System.unique_integer([:positive])}.png")

    File.write!(path, @png)
    path
  end
end
