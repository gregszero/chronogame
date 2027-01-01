defmodule Chronogame.Maps do
  @moduledoc """
  Versioned map images for replay playback.

  Loupe uploads an orthographic top-down WebP fitted to `bounds`, north up,
  longest side at most 2048px. `version` is the game `content_version`.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Maps.GameMap
  alias Chronogame.Repo
  alias Chronogame.Storage

  @max_bytes 8_388_608
  @max_side 2048
  @allowed_types ~w(image/webp image/png image/jpeg)

  def max_bytes, do: @max_bytes

  def put_map(game, map_id, image, content_type, meta) when is_binary(image) do
    with :ok <- validate_map_id(map_id),
         {:ok, bounds} <- parse_bounds(meta),
         {:ok, version} <- parse_version(meta),
         {:ok, type} <- normalize_type(content_type, image),
         :ok <- validate_size(image),
         {:ok, width, height} <- image_size(image, type),
         :ok <- validate_dimensions(width, height) do
      key = "maps/#{game.slug}/#{map_id}/#{version}#{ext_for(type)}"

      with {:ok, _} <- Storage.put(key, image, type, max_bytes: @max_bytes) do
        attrs = %{
          game_id: game.id,
          map_id: map_id,
          version: version,
          name: meta["name"] || meta[:name],
          min_x: bounds.min_x,
          min_y: bounds.min_y,
          max_x: bounds.max_x,
          max_y: bounds.max_y,
          content_type: type,
          byte_size: byte_size(image),
          storage_key: key,
          width: width,
          height: height
        }

        case Repo.get_by(GameMap, game_id: game.id, map_id: map_id, version: version) do
          nil -> %GameMap{} |> GameMap.changeset(attrs) |> Repo.insert()
          existing -> existing |> GameMap.changeset(attrs) |> Repo.update()
        end
      end
    end
  end

  def list_maps(game_id) do
    Repo.all(
      from m in GameMap, where: m.game_id == ^game_id, order_by: [asc: m.map_id, desc: m.version]
    )
  end

  def get_map(game_id, map_id, version) do
    Repo.get_by(GameMap, game_id: game_id, map_id: map_id, version: version)
  end

  def latest_map(game_id, map_id) do
    Repo.one(
      from m in GameMap,
        where: m.game_id == ^game_id and m.map_id == ^map_id,
        order_by: [desc: m.inserted_at],
        limit: 1
    )
  end

  def map_for_replay(game_id, map_id, version) when is_binary(map_id) do
    cond do
      is_binary(version) and version != "" ->
        get_map(game_id, map_id, version) || latest_map(game_id, map_id)

      true ->
        latest_map(game_id, map_id)
    end
  end

  def map_for_replay(_, _, _), do: nil

  def missing_maps(game_id) do
    uploaded =
      from(m in GameMap, where: m.game_id == ^game_id, select: m.map_id)
      |> Repo.all()
      |> MapSet.new()

    seen =
      Repo.query!(
        """
        SELECT DISTINCT payload->>'map'
        FROM events
        WHERE game_id = $1::uuid
          AND payload->>'map' IS NOT NULL
          AND payload->>'map' <> ''
        """,
        [dump_uuid(game_id)]
      )
      |> Map.get(:rows)
      |> Enum.map(&hd/1)

    seen
    |> Enum.reject(&MapSet.member?(uploaded, &1))
    |> Enum.sort()
  end

  def image_url(%GameMap{} = map) do
    "/dashboard/maps/#{map.id}"
  end

  def get_image(%GameMap{} = map), do: Storage.get(map.storage_key)

  defp validate_map_id(map_id) when is_binary(map_id) do
    if map_id =~ ~r/^[A-Za-z0-9_-]+$/, do: :ok, else: {:error, :invalid_map_id}
  end

  defp validate_map_id(_), do: {:error, :invalid_map_id}

  defp parse_version(meta) do
    version = meta["version"] || meta[:version]

    if is_binary(version) and String.trim(version) != "" do
      {:ok, String.trim(version)}
    else
      {:error, :missing_version}
    end
  end

  defp parse_bounds(meta) do
    bounds = meta["bounds"] || meta[:bounds] || %{}
    world = meta["world"] || meta[:world]

    bounds =
      if bounds == %{} and is_map(world) do
        w = num(world["w"] || world[:w])
        h = num(world["h"] || world[:h])
        if w && h, do: %{"min_x" => 0, "min_y" => 0, "max_x" => w, "max_y" => h}, else: %{}
      else
        stringify(bounds)
      end

    min_x = num(bounds["min_x"])
    min_y = num(bounds["min_y"])
    max_x = num(bounds["max_x"])
    max_y = num(bounds["max_y"])

    if Enum.all?([min_x, min_y, max_x, max_y], &is_number/1) and max_x > min_x and max_y > min_y do
      {:ok, %{min_x: min_x, min_y: min_y, max_x: max_x, max_y: max_y}}
    else
      {:error, :invalid_bounds}
    end
  end

  defp normalize_type(content_type, image) do
    type =
      cond do
        content_type in @allowed_types -> content_type
        match?(<<0x89, 0x50, 0x4E, 0x47, _::binary>>, image) -> "image/png"
        match?(<<0xFF, 0xD8, _::binary>>, image) -> "image/jpeg"
        webp?(image) -> "image/webp"
        true -> content_type
      end

    if type in @allowed_types, do: {:ok, type}, else: {:error, :unsupported_image}
  end

  defp validate_size(image) do
    if byte_size(image) <= @max_bytes, do: :ok, else: {:error, :too_large}
  end

  defp validate_dimensions(width, height) do
    if max(width, height) <= @max_side, do: :ok, else: {:error, :image_too_large}
  end

  defp image_size(
         <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, _len::32, "IHDR", w::32, h::32,
           _::binary>>,
         "image/png"
       ) do
    {:ok, w, h}
  end

  defp image_size(image, "image/jpeg"), do: jpeg_size(image)
  defp image_size(image, "image/webp"), do: webp_size(image)
  defp image_size(_, _), do: {:error, :unsupported_image}

  defp jpeg_size(<<0xFF, 0xD8, rest::binary>>), do: jpeg_scan(rest)
  defp jpeg_size(_), do: {:error, :unsupported_image}

  defp jpeg_scan(<<0xFF, marker, rest::binary>>) when marker in [0xC0, 0xC1, 0xC2] do
    <<_len::16, _prec, h::16, w::16, _::binary>> = rest
    {:ok, w, h}
  end

  defp jpeg_scan(<<0xFF, _marker, len::16, rest::binary>>) when len >= 2 do
    skip = len - 2
    <<_::binary-size(^skip), tail::binary>> = rest
    jpeg_scan(tail)
  end

  defp jpeg_scan(_), do: {:error, :unsupported_image}

  defp webp?(<<"RIFF", _::binary-size(4), "WEBP", _::binary>>), do: true
  defp webp?(_), do: false

  defp webp_size(
         <<"RIFF", _::binary-size(4), "WEBPVP8X", _::binary-size(8), _flags::32, w::24-little,
           h::24-little, _::binary>>
       ) do
    {:ok, w + 1, h + 1}
  end

  defp webp_size(
         <<"RIFF", _::binary-size(4), "WEBPVP8 ", _::binary-size(8), _::binary-size(6), 0x9D,
           0x01, 0x2A, w::16-little, h::16-little, _::binary>>
       ) do
    {:ok, Bitwise.band(w, 0x3FFF), Bitwise.band(h, 0x3FFF)}
  end

  defp webp_size(_), do: {:ok, 1, 1}

  defp ext_for("image/webp"), do: ".webp"
  defp ext_for("image/png"), do: ".png"
  defp ext_for("image/jpeg"), do: ".jpg"

  defp stringify(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify(_), do: %{}

  defp num(value) when is_integer(value), do: value * 1.0
  defp num(value) when is_float(value), do: value

  defp num(value) when is_binary(value) do
    case Float.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp num(_), do: nil

  defp dump_uuid(id) do
    {:ok, dumped} = Ecto.UUID.dump(id)
    dumped
  end
end
