defmodule Chronogame.Analytics.Payload do
  @moduledoc """
  Compact summaries and safe access for analytics event payloads.

  Loupe `hint_used` always carries `target` (object id), `attempt_id`, `map`,
  `source` (`wallet` | `ad` | `unlimited`) and `balance`. `hint_denied` and
  `hint_empty` have no target. `object_found.finds[].hint_used` marks finds
  that had been hinted.
  """

  @priority ~w(map target item source reason step fps memory_mb frame_ms found total balance seconds attempt_id)
  @hint_used_priority ~w(map target source balance attempt_id)
  @key_re ~r/^[A-Za-z_][A-Za-z0-9_]*$/

  def valid_key?(key) when is_binary(key), do: Regex.match?(@key_re, key)
  def valid_key?(_), do: false

  def summarize(event_or_payload, opts \\ [])

  def summarize(%{name: name, payload: payload}, opts) do
    summarize_named(name, payload, opts)
  end

  def summarize(payload, opts) when is_map(payload) do
    summarize_named(nil, payload, opts)
  end

  def summarize(_, _), do: "—"

  def pretty(payload) when is_map(payload) do
    Jason.encode!(payload, pretty: true)
  end

  def pretty(_), do: "{}"

  def get(payload, key) when is_map(payload) and is_binary(key) do
    Map.get(payload, key) || Map.get(payload, String.to_atom(key))
  rescue
    ArgumentError -> Map.get(payload, key)
  end

  def get(_, _), do: nil

  def matches?(payload, key, value)
      when is_binary(key) and key != "" and is_binary(value) and value != "" do
    case get(payload || %{}, key) do
      nil -> false
      found -> format_value(found) == value
    end
  end

  def matches?(_payload, _key, _value), do: true

  defp summarize_named(name, payload, opts) when is_map(payload) do
    max_len = Keyword.get(opts, :max_len, 96)
    payload = stringify(payload)
    priority = priority_for(name)

    headline =
      priority
      |> Enum.filter(&present?(payload[&1]))
      |> Enum.map(fn key -> "#{key}=#{format_value(payload[key])}" end)

    extras = extra_parts(name, payload, priority)
    summary = Enum.join(headline ++ extras, " · ")

    cond do
      summary == "" -> "—"
      String.length(summary) <= max_len -> summary
      true -> String.slice(summary, 0, max_len - 1) <> "…"
    end
  end

  defp summarize_named(_, _, _), do: "—"

  defp priority_for("hint_used"), do: @hint_used_priority
  defp priority_for("hint_denied"), do: ~w(map source reason balance attempt_id)
  defp priority_for("hint_empty"), do: ~w(map source reason balance attempt_id)
  defp priority_for("object_found"), do: ~w(map attempt_id)
  defp priority_for("experiment_exposure"), do: ~w(experiment_key variant_key assignment_version)

  defp priority_for("experiment_error"),
    do: ~w(experiment_key variant_key assignment_version reason)

  defp priority_for(_), do: @priority

  defp extra_parts("object_found", payload, priority) do
    finds = payload["finds"]

    find_part =
      if is_list(finds) do
        hinted = Enum.count(finds, &hinted_find?/1)
        ["finds=#{length(finds)}", "hinted=#{hinted}"]
      else
        []
      end

    find_part ++ leftover_scalars(payload, priority ++ ["finds"])
  end

  defp extra_parts(_name, payload, priority) do
    leftover_scalars(payload, priority)
  end

  defp leftover_scalars(payload, priority) do
    payload
    |> Map.drop(priority)
    |> Enum.filter(fn {_key, value} -> present?(value) and scalar?(value) end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.take(3)
    |> Enum.map(fn {key, value} -> "#{key}=#{format_value(value)}" end)
  end

  defp hinted_find?(find) when is_map(find) do
    value = find["hint_used"] || find[:hint_used]
    value in [true, "true", 1, "1"]
  end

  defp hinted_find?(_), do: false

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), stringify_value(v)}
      {k, v} -> {to_string(k), stringify_value(v)}
    end)
  end

  defp stringify_value(list) when is_list(list), do: Enum.map(list, &stringify_value/1)
  defp stringify_value(map) when is_map(map), do: stringify(map)
  defp stringify_value(value), do: value

  defp present?(nil), do: false
  defp present?(""), do: false
  defp present?(_), do: true

  defp scalar?(value) when is_binary(value) or is_number(value) or is_boolean(value), do: true
  defp scalar?(_), do: false

  defp format_value(value) when is_binary(value), do: value
  defp format_value(value) when is_number(value) or is_boolean(value), do: to_string(value)
  defp format_value(value) when is_list(value), do: "[#{length(value)}]"
  defp format_value(value) when is_map(value), do: "{…}"
  defp format_value(value), do: inspect(value)
end
