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

  test "accepts an uncompressed envelope", %{conn: conn, game: game} do
    {event_id, envelope} = sample_envelope()

    conn =
      conn
      |> put_req_header("content-type", "application/x-sentry-envelope")
      |> put_req_header(
        "x-sentry-auth",
        "Sentry sentry_version=7, sentry_key=#{game.sentry_public_key}"
      )
      |> post("/api/#{game.sentry_project_id}/envelope/", envelope)

    assert json_response(conn, 200)["id"] == event_id
  end

  test "accepts a deflate envelope", %{conn: conn, game: game} do
    {event_id, envelope} = sample_envelope()

    conn =
      conn
      |> put_req_header("content-encoding", "deflate")
      |> put_req_header("content-type", "application/x-sentry-envelope")
      |> put_req_header(
        "x-sentry-auth",
        "Sentry sentry_version=7, sentry_key=#{game.sentry_public_key}"
      )
      |> post("/api/#{game.sentry_project_id}/envelope/", zlib_deflate(envelope))

    assert json_response(conn, 200)["id"] == event_id
  end

  test "rejects an empty envelope without a 500", %{conn: conn, game: game} do
    conn =
      conn
      |> put_req_header("content-type", "application/x-sentry-envelope")
      |> put_req_header(
        "x-sentry-auth",
        "Sentry sentry_version=7, sentry_key=#{game.sentry_public_key}"
      )
      |> post("/api/#{game.sentry_project_id}/envelope/", "")

    assert json_response(conn, 400)["error"] == "empty envelope"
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

  defp sample_envelope do
    event_id = Ecto.UUID.generate() |> String.replace("-", "")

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

    {event_id, envelope}
  end

  defp zlib_deflate(body) do
    z = :zlib.open()

    try do
      :zlib.deflateInit(z)
      compressed = z |> :zlib.deflate(body, :finish) |> IO.iodata_to_binary()
      :zlib.deflateEnd(z)
      compressed
    after
      :zlib.close(z)
    end
  end
end
