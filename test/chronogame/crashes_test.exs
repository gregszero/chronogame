defmodule Chronogame.CrashesTest do
  use Chronogame.DataCase, async: false

  alias Chronogame.{Crashes, Games}
  alias Chronogame.Crashes.{Envelope, Fingerprint}

  setup do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "crash-game", platforms: ["android"]})
    %{game: game}
  end

  test "parses a sentry envelope with length-prefixed items" do
    event = %{"event_id" => "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "message" => "hi"}
    payload = Jason.encode!(event)

    body =
      [
        Jason.encode!(%{event_id: event["event_id"]}),
        Jason.encode!(%{type: "event", length: byte_size(payload)}),
        payload
      ]
      |> Enum.join("\n")

    assert {:ok, envelope} = Envelope.parse(body)
    assert envelope.headers["event_id"] == event["event_id"]
    assert hd(envelope.items).type == "event"
    assert Jason.decode!(hd(envelope.items).payload)["message"] == "hi"
  end

  test "groups by exception type and top in-app frames", %{game: game} do
    event1 = crash("NullBoom", "open_case", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa1")
    event2 = crash("NullBoom", "open_case", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa2")
    event3 = crash("NullBoom", "load_map", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa3")

    {:ok, r1} = Crashes.ingest_event(game, event1)
    {:ok, r2} = Crashes.ingest_event(game, event2)
    {:ok, r3} = Crashes.ingest_event(game, event3)

    assert r1.issue_id == r2.issue_id
    refute r1.issue_id == r3.issue_id

    {fp1, _} = Fingerprint.compute(event1)
    {fp2, _} = Fingerprint.compute(event2)
    assert fp1 == fp2
  end

  test "uses sdk fingerprint when provided" do
    event =
      crash("X", "fn", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa4")
      |> Map.put("fingerprint", ["custom-group"])

    {fp, material} = Fingerprint.compute(event)
    assert material =~ "custom-group"
    assert is_binary(fp)
  end

  defp crash(type, function, event_id) do
    %{
      "event_id" => event_id,
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "platform" => "android",
      "user" => %{"id" => "install-crash"},
      "exception" => %{
        "values" => [
          %{
            "type" => type,
            "value" => "boom",
            "stacktrace" => %{
              "frames" => [
                %{
                  "filename" => "scene.gd",
                  "function" => function,
                  "lineno" => 10,
                  "in_app" => true
                }
              ]
            }
          }
        ]
      }
    }
  end
end
