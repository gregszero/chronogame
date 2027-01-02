defmodule Chronogame.ReplayFeedTest do
  use ExUnit.Case, async: true

  alias Chronogame.Replays.Feed

  test "formats playback clocks as m:ss" do
    assert Feed.format_clock(0) == "0:00"
    assert Feed.format_clock(12_000) == "0:12"
    assert Feed.format_clock(31_400) == "0:31"
    assert Feed.format_clock(111_000) == "1:51"
    assert Feed.format_clock(170_106) == "2:50"
  end

  test "humanizes snake_case object ids to Title Case" do
    assert Feed.humanize("police_officer") == "Police Officer"
    assert Feed.humanize("hydrant") == "Hydrant"
    assert Feed.humanize("hint_button") == "Hint Button"
    assert Feed.humanize("grandma") == "Grandma"
  end

  test "writes plain English feed lines" do
    objects = [%{obj: "fountain", x: 4.0, y: 7.0}]

    events = [
      %{
        name: "hint_used",
        offset_ms: 31_000,
        payload: %{"target" => "grandma", "source" => "wallet", "balance" => 2}
      }
    ]

    assert Feed.frame_text(
             %{"k" => "tap", "t" => 12_000, "x" => 4.1, "y" => 7.2, "r" => "none"},
             objects: objects
           ) == "Tapped near Fountain (miss)"

    assert Feed.frame_text(
             %{"k" => "hint", "t" => 31_000, "target" => "grandma"},
             events: events
           ) == "Used a hint on Grandma (wallet, 2 left)"

    assert Feed.frame_text(%{"k" => "found", "t" => 40_000, "obj" => "grandma"}) ==
             "Found Grandma"

    assert Feed.frame_text(%{"k" => "ui", "t" => 8_000, "id" => "settings"}) == "Opened settings"

    assert Feed.frame_text(%{"k" => "found", "t" => 111_000, "obj" => "police_officer"}) ==
             "Found Police Officer"

    assert Feed.frame_text(%{"k" => "hint", "t" => 170_000, "target" => "hydrant"}) ==
             "Used a hint on Hydrant"
  end

  test "builds labeled entries with crash and SDK warning rows" do
    entries =
      Feed.entries(
        [
          %{"k" => "ui", "t" => 7_054, "id" => "play_button"},
          %{"k" => "found", "t" => 66_710, "obj" => "police_officer"},
          %{"k" => "hint", "t" => 170_106, "target" => "hydrant"}
        ],
        crashes: [%{event_id: "crash-1", t_ms: 90_000, title: "MapLoadError"}],
        sdk_warnings: [%{event_id: "sdk-1", t_ms: 0, title: "Sentry: File Logging"}]
      )

    labels = Enum.map(entries, & &1.label)

    assert "0:00 SDK warning: Sentry: File Logging" in labels
    assert "0:07 Tapped Play" in labels
    assert "1:06 Found Police Officer" in labels
    assert "1:30 Crash: MapLoadError" in labels
    assert "2:50 Used a hint on Hydrant" in labels
  end
end
