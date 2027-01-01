defmodule Chronogame.Experiments.Assigner do
  @moduledoc """
  Deterministic variant assignment.

  Hash input is `player_id <> ":" <> experiment_key`. SHA-256's first 8 bytes
  become an unsigned integer modulo 10_000. Variants are walked in key order
  and consume contiguous buckets proportional to weight.
  """

  @bucket_count 10_000

  def bucket_count, do: @bucket_count

  def bucket(player_id, experiment_key)
      when is_binary(player_id) and is_binary(experiment_key) do
    <<n::unsigned-64, _::binary>> = :crypto.hash(:sha256, player_id <> ":" <> experiment_key)
    rem(n, @bucket_count)
  end

  def choose_variant(player_id, experiment_key, variants) when is_list(variants) do
    variants = Enum.sort_by(variants, &variant_key/1)
    total = Enum.reduce(variants, 0, fn variant, acc -> acc + variant_weight(variant) end)

    if variants == [] or total <= 0 do
      nil
    else
      target = bucket(player_id, experiment_key)
      last_index = length(variants) - 1

      {chosen, _} =
        variants
        |> Enum.with_index()
        |> Enum.reduce_while({List.last(variants), 0}, fn {variant, index}, {_prev, acc} ->
          next =
            if index == last_index do
              @bucket_count
            else
              acc + div(variant_weight(variant) * @bucket_count, total)
            end

          if target < next do
            {:halt, {variant, next}}
          else
            {:cont, {variant, next}}
          end
        end)

      chosen
    end
  end

  def matches_targeting?(experiment, opts) do
    platform = blank_to_nil(opt_value(opts, :platform, "platform"))
    app_version = blank_to_nil(opt_value(opts, :app_version, "app_version"))
    platforms = experiment.targeting_platforms || []

    platform_ok? = platforms == [] or (is_binary(platform) and platform in platforms)

    min_ok? =
      is_nil(experiment.targeting_min_app_version) or
        (is_binary(app_version) and
           compare_versions(app_version, experiment.targeting_min_app_version) != :lt)

    max_ok? =
      is_nil(experiment.targeting_max_app_version) or
        (is_binary(app_version) and
           compare_versions(app_version, experiment.targeting_max_app_version) != :gt)

    platform_ok? and min_ok? and max_ok?
  end

  def compare_versions(left, right) when is_binary(left) and is_binary(right) do
    left_parts = version_parts(left)
    right_parts = version_parts(right)
    len = max(length(left_parts), length(right_parts))
    left_parts = pad_parts(left_parts, len)
    right_parts = pad_parts(right_parts, len)

    cond do
      left_parts == right_parts -> :eq
      left_parts < right_parts -> :lt
      true -> :gt
    end
  end

  def compare_versions(_, _), do: :lt

  defp version_parts(version) do
    version
    |> String.split(~r/[^0-9]+/, trim: true)
    |> Enum.map(&String.to_integer/1)
  end

  defp pad_parts(parts, len) do
    parts ++ List.duplicate(0, max(len - length(parts), 0))
  end

  defp variant_key(%{key: key}), do: key
  defp variant_key(%{"key" => key}), do: key

  defp variant_weight(%{weight: weight}) when is_integer(weight), do: weight
  defp variant_weight(%{"weight" => weight}) when is_integer(weight), do: weight
  defp variant_weight(_), do: 0

  defp opt_value(opts, atom_key, _string_key) when is_list(opts) do
    Keyword.get(opts, atom_key)
  end

  defp opt_value(opts, atom_key, string_key) when is_map(opts) do
    Map.get(opts, atom_key) || Map.get(opts, string_key)
  end

  defp opt_value(_, _, _), do: nil

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: to_string(value)
end
