defmodule ChronogameWeb.SentryIngestTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.Games

  setup do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "sentry-game", platforms: ["android"]})
    %{game: game}
  end

  test "accepts a gzip envelope with dsn key auth", %{conn: conn, game: game} do
    event_id = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

    event = %{
      "event_id" => event_id,
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "platform" => "android",
      "exception" => %{"values" => [%{"type" => "Error", "value" => "nope"}]}
    }

    payload = Jason.encode!(event)

    envelope =
      [
        Jason.encode!(%{event_id: event_id}),
        Jason.encode!(%{type: "event", length: byte_size(payload)}),
        payload
      ]
      |> Enum.join("\n")

    conn =
      conn
      |> put_req_header("content-encoding", "gzip")
      |> put_req_header("content-type", "application/x-sentry-envelope")
      |> put_req_header(
        "x-sentry-auth",
        "Sentry sentry_version=7, sentry_key=#{game.sentry_public_key}"
      )
      |> post("/api/#{game.sentry_project_id}/envelope/", :zlib.gzip(envelope))

    assert json_response(conn, 200)["id"] == event_id
  end

  test "legacy store endpoint works", %{conn: conn, game: game} do
    event = %{
      "event_id" => "cccccccccccccccccccccccccccccccc",
      "platform" => "android",
      "message" => "legacy"
    }

    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> post(
        "/api/#{game.sentry_project_id}/store/?sentry_key=#{game.sentry_public_key}&sentry_version=7",
        event
      )

    assert json_response(conn, 200)["id"]
  end
end
