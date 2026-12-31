defmodule Chronogame.Crashes.Fingerprint do
  @moduledoc """
  Groups Sentry events into issues.

  Uses the SDK fingerprint when present (unless it is only `{{ default }}`).
  Otherwise hashes exception type plus the top in-app frames.
  """

  def compute(event) when is_map(event) do
    sdk = List.wrap(event["fingerprint"]) |> Enum.map(&to_string/1)

    parts =
      if sdk != [] and sdk != ["{{ default }}"] do
        Enum.map(sdk, fn
          "{{ default }}" -> default_fingerprint(event)
          other -> other
        end)
        |> List.flatten()
      else
        default_fingerprint(event)
      end

    material = Enum.join(List.wrap(parts), "|")
    hash = :crypto.hash(:sha256, material) |> Base.encode16(case: :lower)
    {hash, material}
  end

  def title(event) when is_map(event) do
    {type, value} = exception_pair(event)

    cond do
      type && value ->
        "#{type}: #{String.slice(to_string(value), 0, 160)}"

      type ->
        type

      is_binary(event["message"]) ->
        String.slice(event["message"], 0, 180)

      is_map(event["message"]) ->
        String.slice(
          to_string(event["message"]["formatted"] || event["message"]["message"] || "Crash"),
          0,
          180
        )

      true ->
        "Crash"
    end
  end

  def culprit(event) when is_map(event) do
    frames = in_app_frames(event)

    case List.first(frames) do
      nil ->
        event["transaction"] || event["culprit"]

      frame ->
        frame["function"] || frame["filename"] || frame["module"]
    end
  end

  def exception_type(event), do: elem(exception_pair(event), 0)

  defp default_fingerprint(event) do
    {type, _value} = exception_pair(event)
    frames = in_app_frames(event) |> Enum.take(3)

    frame_parts =
      Enum.map(frames, fn frame ->
        Enum.join(
          [
            frame["module"] || "",
            frame["function"] || "",
            frame["filename"] || frame["abs_path"] || ""
          ],
          ":"
        )
      end)

    [type || event["message"] || event["transaction"] || "crash" | frame_parts]
  end

  defp exception_pair(event) do
    values =
      cond do
        is_map(event["exception"]) -> List.wrap(event["exception"]["values"])
        is_list(event["exception"]) -> event["exception"]
        true -> []
      end

    case List.last(values) do
      %{} = ex -> {ex["type"], ex["value"]}
      _ -> {nil, nil}
    end
  end

  defp in_app_frames(event) do
    frames = stack_frames(event)

    in_app = Enum.filter(frames, &(&1["in_app"] == true))
    chosen = if in_app == [], do: frames, else: in_app

    # Sentry stores frames oldest-first; the crash site is the last frame.
    Enum.reverse(chosen)
  end

  defp stack_frames(event) do
    values =
      cond do
        is_map(event["exception"]) -> List.wrap(event["exception"]["values"])
        true -> []
      end

    from_exception =
      values
      |> List.last()
      |> case do
        %{"stacktrace" => %{"frames" => frames}} when is_list(frames) -> frames
        _ -> []
      end

    cond do
      from_exception != [] -> from_exception
      is_map(event["stacktrace"]) -> List.wrap(event["stacktrace"]["frames"])
      true -> []
    end
  end
end
