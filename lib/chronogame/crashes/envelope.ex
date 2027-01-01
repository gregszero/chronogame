defmodule Chronogame.Crashes.Envelope do
  @moduledoc """
  Parser for Sentry envelope and legacy store payloads.

  Envelope grammar: https://develop.sentry.dev/sdk/foundations/transport/envelopes/
  """

  def parse(body) when is_binary(body) do
    case split_line(body) do
      :error ->
        {:error, :malformed_envelope}

      {header_line, rest} ->
        with {:ok, headers} <- decode_json(header_line),
             {:ok, items} <- parse_items(rest, []) do
          {:ok, %{headers: headers, items: items}}
        end
    end
  end

  def parse_store(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, event} when is_map(event) -> {:ok, event}
      _ -> {:error, :malformed_event}
    end
  end

  def gunzip_if_needed(body, encoding) when encoding in ["gzip", "x-gzip"] do
    try do
      {:ok, :zlib.gunzip(body)}
    rescue
      _ -> {:error, :invalid_gzip}
    end
  end

  def gunzip_if_needed(body, _encoding), do: {:ok, body}

  def inflate_if_needed(body) when is_binary(body) do
    try do
      {:ok, :zlib.uncompress(body)}
    rescue
      _ ->
        try do
          z = :zlib.open()

          try do
            :zlib.inflateInit(z, -15)
            inflated = z |> :zlib.inflate(body) |> IO.iodata_to_binary()
            :zlib.inflateEnd(z)
            {:ok, inflated}
          after
            :zlib.close(z)
          end
        rescue
          _ -> {:error, :invalid_encoding}
        end
    end
  end

  defp parse_items("", items), do: {:ok, Enum.reverse(items)}
  defp parse_items("\n", items), do: {:ok, Enum.reverse(items)}

  defp parse_items(rest, items) do
    case split_line(rest) do
      :error ->
        {:error, :malformed_envelope}

      {header_line, after_header} ->
        with {:ok, headers} <- decode_json(header_line),
             {:ok, payload, remaining} <- take_payload(after_header, headers) do
          item = %{
            type: headers["type"] || "unknown",
            headers: headers,
            payload: payload
          }

          parse_items(remaining, [item | items])
        end
    end
  end

  defp take_payload(data, %{"length" => length}) when is_integer(length) and length >= 0 do
    if byte_size(data) < length do
      {:error, :malformed_envelope}
    else
      payload = binary_part(data, 0, length)
      rest = binary_part(data, length, byte_size(data) - length)

      rest =
        case rest do
          <<"\n", tail::binary>> -> tail
          other -> other
        end

      {:ok, payload, rest}
    end
  end

  defp take_payload(data, _headers) do
    case split_line(data) do
      :error -> {:ok, data, ""}
      {line, rest} -> {:ok, line, rest}
    end
  end

  defp split_line(data) do
    case :binary.split(data, "\n") do
      [line, rest] -> {line, rest}
      [line] -> {line, ""}
      _ -> :error
    end
  end

  defp decode_json(""), do: {:ok, %{}}

  defp decode_json(line) do
    case Jason.decode(line) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> {:error, :malformed_envelope}
    end
  end
end
