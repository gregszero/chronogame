defmodule Chronogame.Replays.Feed do
  @moduledoc """
  Plain-English replay event feed for the session player.

  Timestamps are `m:ss`. Object ids such as `police_officer` become Title Case.
  """

  @near_radius 2.8

  def entries(frames, opts \\ []) when is_list(frames) do
    objects = Keyword.get(opts, :objects, [])
    events = Keyword.get(opts, :events, [])
    crashes = Keyword.get(opts, :crashes, [])
    warnings = Keyword.get(opts, :sdk_warnings, [])

    frame_entries =
      frames
      |> Enum.filter(&feed_frame?/1)
      |> Enum.map(&frame_entry(&1, objects, events))

    crash_entries = Enum.map(crashes, &crash_entry/1)
    warning_entries = Enum.map(warnings, &warning_entry/1)

    (frame_entries ++ crash_entries ++ warning_entries)
    |> Enum.sort_by(&{&1.t, kind_order(&1.kind)})
  end

  def format_clock(ms) when is_integer(ms) and ms >= 0 do
    total_seconds = div(ms, 1000)
    minutes = div(total_seconds, 60)
    seconds = rem(total_seconds, 60)
    "#{minutes}:#{String.pad_leading(Integer.to_string(seconds), 2, "0")}"
  end

  def format_clock(ms) when is_number(ms), do: format_clock(trunc(ms))
  def format_clock(_), do: "0:00"

  def humanize(nil), do: nil
  def humanize(""), do: nil

  def humanize(value) when is_atom(value), do: humanize(Atom.to_string(value))

  def humanize(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.replace(~r/[_-]+/, " ")
    |> String.split(~r/\s+/, trim: true)
    |> Enum.map(&title_word/1)
    |> Enum.join(" ")
    |> case do
      "" -> nil
      text -> text
    end
  end

  def humanize(_), do: nil

  def frame_text(frame, opts \\ []) when is_map(frame) do
    objects = Keyword.get(opts, :objects, [])
    events = Keyword.get(opts, :events, [])
    frame_entry(stringify(frame), objects, events).text
  end

  defp feed_frame?(frame) do
    kind = frame_kind(frame)
    kind in ["tap", "hint", "found", "ui", "state", "marker"]
  end

  defp frame_entry(frame, objects, events) do
    frame = stringify(frame)
    t = frame_t(frame)
    kind = frame_kind(frame)
    text = text_for(frame, objects, events)

    %{
      id: "feed-#{kind}-#{t}-#{:erlang.phash2(frame)}",
      t: t,
      clock: format_clock(t),
      kind: kind,
      icon: icon_for(frame),
      text: text,
      label: "#{format_clock(t)} #{text}"
    }
  end

  defp crash_entry(crash) do
    t = crash_t(crash)
    title = crash_title(crash)

    %{
      id: "feed-crash-#{crash_id(crash)}",
      t: t,
      clock: format_clock(t),
      kind: "crash",
      icon: "crash",
      text: "Crash: #{title}",
      label: "#{format_clock(t)} Crash: #{title}"
    }
  end

  defp warning_entry(warning) do
    t = crash_t(warning)
    title = crash_title(warning)

    %{
      id: "feed-sdk-#{crash_id(warning)}",
      t: t,
      clock: format_clock(t),
      kind: "sdk",
      icon: "sdk",
      text: "SDK warning: #{title}",
      label: "#{format_clock(t)} SDK warning: #{title}"
    }
  end

  defp text_for(%{"k" => "tap"} = frame, objects, _events) do
    result = frame["r"] || frame[:r]
    obj = humanize(frame["obj"] || frame[:obj])
    near = obj || nearby_name(frame, objects)

    cond do
      result == "found" and obj ->
        "Tapped #{obj}"

      result == "found" ->
        "Tapped a find"

      result == "ui" ->
        "Tapped the UI"

      near ->
        "Tapped near #{near} (miss)"

      true ->
        "Tapped (miss)"
    end
  end

  defp text_for(%{"k" => "hint"} = frame, _objects, events) do
    target = humanize(frame["target"] || frame[:target]) || "a target"
    hint = matching_hint(frame, events)
    source = hint && (hint_field(hint, "source") || hint_field(hint, :source))
    balance = hint && (hint_field(hint, "balance") || hint_field(hint, :balance))

    detail =
      [source, balance_text(balance)]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(", ")

    if detail == "" do
      "Used a hint on #{target}"
    else
      "Used a hint on #{target} (#{detail})"
    end
  end

  defp text_for(%{"k" => "found"} = frame, _objects, _events) do
    obj = humanize(frame["obj"] || frame[:obj]) || "an object"
    "Found #{obj}"
  end

  defp text_for(%{"k" => "ui"} = frame, _objects, _events) do
    ui_text(frame["id"] || frame[:id])
  end

  defp text_for(%{"k" => "state"} = frame, _objects, _events) do
    screen = frame["screen"] || frame[:screen] || "case"
    "Opened #{humanize(screen) |> String.downcase()}"
  end

  defp text_for(%{"k" => "marker"} = frame, _objects, _events) do
    frame["label"] || frame[:label] || "Marker"
  end

  defp text_for(frame, _objects, _events), do: frame_kind(frame) || "Event"

  defp ui_text(nil), do: "Used the UI"
  defp ui_text(""), do: "Used the UI"

  defp ui_text(id) when is_binary(id) do
    case id do
      "settings" -> "Opened settings"
      "settings_button" -> "Opened settings"
      "pause" -> "Paused"
      "pause_button" -> "Paused"
      "continue" -> "Continued"
      "play_button" -> "Tapped Play"
      "hint_button" -> "Tapped the hint button"
      other -> "Opened #{humanize(other) |> String.downcase()}"
    end
  end

  defp ui_text(id), do: ui_text(to_string(id))

  defp icon_for(%{"k" => "tap", "r" => "found"}), do: "find"
  defp icon_for(%{"k" => "tap"}), do: "miss"
  defp icon_for(%{"k" => "found"}), do: "find"
  defp icon_for(%{"k" => "hint"}), do: "hint"
  defp icon_for(%{"k" => "ui"}), do: "ui"
  defp icon_for(%{"k" => "state"}), do: "ui"
  defp icon_for(_), do: "ui"

  defp nearby_name(frame, objects) do
    x = number(frame["x"] || frame[:x])
    y = number(frame["y"] || frame[:y])

    if is_nil(x) or is_nil(y) or objects == [] do
      nil
    else
      objects
      |> Enum.map(fn object ->
        ox = number(object[:x] || object["x"])
        oy = number(object[:y] || object["y"])
        name = humanize(object[:obj] || object["obj"] || object[:name] || object["name"])

        if is_nil(ox) or is_nil(oy) or is_nil(name) do
          nil
        else
          dist = :math.sqrt((ox - x) * (ox - x) + (oy - y) * (oy - y))
          {dist, name}
        end
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.min_by(fn {dist, _name} -> dist end, fn -> nil end)
      |> case do
        {dist, name} when dist <= @near_radius -> name
        _ -> nil
      end
    end
  end

  defp matching_hint(frame, events) do
    target = frame["target"] || frame[:target]
    t = frame_t(frame)

    events
    |> Enum.filter(fn event -> event_name(event) == "hint_used" end)
    |> Enum.filter(fn event ->
      payload_target = hint_field(event, "target")
      is_nil(target) or is_nil(payload_target) or to_string(payload_target) == to_string(target)
    end)
    |> Enum.min_by(
      fn event -> abs((event_offset(event) || 0) - t) end,
      fn -> nil end
    )
    |> case do
      nil -> nil
      event -> if abs((event_offset(event) || 0) - t) <= 2_500, do: event, else: nil
    end
  end

  defp hint_field(event, key) do
    payload = event[:payload] || event["payload"] || %{}
    payload[key] || payload[to_string(key)] || event[key]
  end

  defp event_name(event), do: event[:name] || event["name"]
  defp event_offset(event), do: event[:offset_ms] || event["offset_ms"]

  defp balance_text(nil), do: nil
  defp balance_text(balance) when is_integer(balance), do: "#{balance} left"
  defp balance_text(balance) when is_float(balance), do: "#{trunc(balance)} left"

  defp balance_text(balance) when is_binary(balance) do
    case Integer.parse(balance) do
      {n, _} -> "#{n} left"
      :error -> nil
    end
  end

  defp balance_text(_), do: nil

  defp crash_t(crash), do: crash[:t_ms] || crash["t_ms"] || 0
  defp crash_id(crash), do: crash[:event_id] || crash["event_id"] || "unknown"
  defp crash_title(crash), do: crash[:title] || crash["title"] || crash_id(crash)

  defp frame_kind(frame), do: frame["k"] || frame[:k]
  defp frame_t(frame), do: trunc(frame["t"] || frame[:t] || 0)

  defp stringify(frame) when is_map(frame) do
    Map.new(frame, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp number(value) when is_number(value), do: value * 1.0

  defp number(value) when is_binary(value) do
    case Float.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp number(_), do: nil

  defp title_word(word) do
    case String.downcase(word) do
      "" -> ""
      down -> String.upcase(String.first(down)) <> String.slice(down, 1..-1//1)
    end
  end

  defp kind_order("state"), do: 0
  defp kind_order("ui"), do: 1
  defp kind_order("tap"), do: 2
  defp kind_order("hint"), do: 3
  defp kind_order("found"), do: 4
  defp kind_order("sdk"), do: 5
  defp kind_order("crash"), do: 6
  defp kind_order(_), do: 7
end
