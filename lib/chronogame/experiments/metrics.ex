defmodule Chronogame.Experiments.Metrics do
  @moduledoc """
  Built-in experiment metrics. Loupe hint-difficulty defaults are find rate,
  hints used per find, time to find, and completion rate.
  """

  alias Chronogame.Analytics.Payload

  @catalog %{
    "find_rate" => %{
      key: "find_rate",
      name: "Find rate",
      kind: :mean,
      unit: "ratio",
      description: "Objects found divided by objects available on started cases"
    },
    "hints_used_per_find" => %{
      key: "hints_used_per_find",
      name: "Hints used per find",
      kind: :mean,
      unit: "count",
      description: "hint_used events divided by objects found"
    },
    "time_to_find" => %{
      key: "time_to_find",
      name: "Time to find",
      kind: :mean,
      unit: "seconds",
      description: "Seconds from case start (or payload seconds) until each find"
    },
    "completion_rate" => %{
      key: "completion_rate",
      name: "Completion rate",
      kind: :rate,
      unit: "ratio",
      description: "Players who completed at least one case"
    }
  }

  def catalog, do: @catalog

  def list do
    @catalog
    |> Map.values()
    |> Enum.sort_by(& &1.key)
  end

  def get(key) when is_binary(key), do: Map.get(@catalog, key)
  def get(_), do: nil

  def default_keys, do: ~w(find_rate hints_used_per_find time_to_find completion_rate)

  def player_values(metric_key, events) when is_list(events) do
    case metric_key do
      "find_rate" -> find_rate(events)
      "hints_used_per_find" -> hints_used_per_find(events)
      "time_to_find" -> time_to_find(events)
      "completion_rate" -> completion_rate(events)
      _ -> :skip
    end
  end

  defp find_rate(events) do
    finds = count_finds(events)
    available = objects_available(events)

    cond do
      available > 0 -> {:value, finds / available}
      finds > 0 -> {:value, 1.0}
      started_case?(events) -> {:value, 0.0}
      true -> :skip
    end
  end

  defp hints_used_per_find(events) do
    finds = count_finds(events)

    if finds > 0 do
      hints = Enum.count(events, &(&1.name == "hint_used"))
      {:value, hints / finds}
    else
      :skip
    end
  end

  defp time_to_find(events) do
    times = find_times(events)

    if times == [] do
      :skip
    else
      {:value, Enum.sum(times) / length(times)}
    end
  end

  defp completion_rate(events) do
    if started_case?(events) or Enum.any?(events, &(&1.name == "case_complete")) do
      {:conversion, Enum.any?(events, &(&1.name == "case_complete"))}
    else
      :skip
    end
  end

  defp count_finds(events) do
    Enum.reduce(events, 0, fn event, acc ->
      acc + find_count(event)
    end)
  end

  defp find_count(%{name: "object_found"} = event) do
    case Payload.get(event.payload || %{}, "finds") do
      finds when is_list(finds) and finds != [] -> length(finds)
      _ -> 1
    end
  end

  defp find_count(%{name: "clue_found"}), do: 1
  defp find_count(_), do: 0

  defp objects_available(events) do
    events
    |> Enum.filter(&(&1.name == "case_started"))
    |> Enum.reduce(0, fn event, acc ->
      acc + parse_number(Payload.get(event.payload || %{}, "total"), 0)
    end)
    |> trunc()
  end

  defp started_case?(events), do: Enum.any?(events, &(&1.name == "case_started"))

  defp find_times(events) do
    starts =
      events
      |> Enum.filter(&(&1.name == "case_started"))
      |> Map.new(fn event ->
        {Payload.get(event.payload || %{}, "attempt_id"), event.time}
      end)

    events
    |> Enum.filter(&(&1.name in ["object_found", "clue_found"]))
    |> Enum.flat_map(fn event ->
      payload = event.payload || %{}

      cond do
        seconds = parse_optional_number(Payload.get(payload, "seconds")) ->
          [seconds]

        seconds = parse_optional_number(Payload.get(payload, "time_to_find")) ->
          [seconds]

        true ->
          attempt_id = Payload.get(payload, "attempt_id")
          started = starts[attempt_id]

          if started && event.time do
            [max(DateTime.diff(event.time, started, :millisecond) / 1000, 0)]
          else
            []
          end
      end
    end)
  end

  defp parse_number(value, default) do
    parse_optional_number(value) || default
  end

  defp parse_optional_number(value) when is_integer(value), do: value * 1.0
  defp parse_optional_number(value) when is_float(value), do: value

  defp parse_optional_number(value) when is_binary(value) do
    case Float.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp parse_optional_number(_), do: nil
end
