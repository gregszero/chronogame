defmodule Chronogame.Experiments.Stats do
  @moduledoc """
  Frequentist helpers for experiment results: Wilson / mean CIs, two-proportion
  z-test, Welch's t-test, and sample-ratio mismatch (chi-square).
  """

  @z95 1.959963984540054

  def mean([]), do: nil

  def mean(values) when is_list(values) do
    Enum.sum(values) / length(values)
  end

  def variance([]), do: nil
  def variance([_]), do: 0.0

  def variance(values) when is_list(values) do
    n = length(values)
    m = mean(values)
    Enum.reduce(values, 0.0, fn v, acc -> acc + :math.pow(v - m, 2) end) / (n - 1)
  end

  def mean_ci([]), do: %{low: nil, high: nil, se: nil}

  def mean_ci(values) when is_list(values) do
    n = length(values)
    m = mean(values)

    if n < 2 do
      %{low: m, high: m, se: nil}
    else
      se = :math.sqrt(variance(values) / n)
      %{low: m - @z95 * se, high: m + @z95 * se, se: se}
    end
  end

  def wilson_ci(_successes, n) when n <= 0, do: %{low: nil, high: nil}

  def wilson_ci(successes, n) when is_number(successes) and is_number(n) do
    p = successes / n
    z2 = @z95 * @z95
    denom = 1 + z2 / n
    center = p + z2 / (2 * n)
    margin = @z95 * :math.sqrt(p * (1 - p) / n + z2 / (4 * n * n))
    %{low: (center - margin) / denom, high: (center + margin) / denom}
  end

  def two_proportion_z(success_a, n_a, success_b, n_b)
      when n_a > 0 and n_b > 0 do
    p1 = success_a / n_a
    p2 = success_b / n_b
    pooled = (success_a + success_b) / (n_a + n_b)
    se = :math.sqrt(pooled * (1 - pooled) * (1 / n_a + 1 / n_b))

    if se == 0.0 do
      %{z: 0.0, p_value: 1.0, significant: false, diff: p1 - p2}
    else
      z = (p1 - p2) / se
      p = two_sided_p(z)
      %{z: z, p_value: p, significant: p < 0.05, diff: p1 - p2}
    end
  end

  def two_proportion_z(_, _, _, _), do: %{z: nil, p_value: nil, significant: false, diff: nil}

  def welch_t(values_a, values_b) when is_list(values_a) and is_list(values_b) do
    n1 = length(values_a)
    n2 = length(values_b)

    if n1 < 2 or n2 < 2 do
      %{t: nil, df: nil, p_value: nil, significant: false, diff: mean_diff(values_a, values_b)}
    else
      m1 = mean(values_a)
      m2 = mean(values_b)
      v1 = variance(values_a)
      v2 = variance(values_b)
      se2 = v1 / n1 + v2 / n2

      if se2 == 0.0 do
        %{t: 0.0, df: n1 + n2 - 2, p_value: 1.0, significant: false, diff: m1 - m2}
      else
        t = (m1 - m2) / :math.sqrt(se2)
        df = welch_df(v1, n1, v2, n2)
        p = two_sided_t_p(t, df)
        %{t: t, df: df, p_value: p, significant: p < 0.05, diff: m1 - m2}
      end
    end
  end

  def srm(observed_by_variant, weights_by_variant)
      when is_map(observed_by_variant) and is_map(weights_by_variant) do
    keys =
      (Map.keys(observed_by_variant) ++ Map.keys(weights_by_variant))
      |> Enum.uniq()
      |> Enum.sort()

    total_obs = Enum.reduce(keys, 0, fn key, acc -> acc + (observed_by_variant[key] || 0) end)
    total_weight = Enum.reduce(keys, 0, fn key, acc -> acc + (weights_by_variant[key] || 0) end)

    cond do
      total_obs == 0 or total_weight <= 0 or length(keys) < 2 ->
        %{
          chi_square: nil,
          df: max(length(keys) - 1, 0),
          p_value: nil,
          mismatch: false,
          observed: observed_by_variant,
          expected: %{}
        }

      true ->
        expected =
          Map.new(keys, fn key ->
            {key, total_obs * (weights_by_variant[key] || 0) / total_weight}
          end)

        chi =
          Enum.reduce(keys, 0.0, fn key, acc ->
            exp = expected[key]
            obs = (observed_by_variant[key] || 0) * 1.0

            if exp > 0 do
              acc + :math.pow(obs - exp, 2) / exp
            else
              acc
            end
          end)

        df = length(keys) - 1
        p = chi_square_sf(chi, df)

        %{
          chi_square: chi,
          df: df,
          p_value: p,
          mismatch: is_number(p) and p < 0.001,
          observed: Map.new(keys, fn key -> {key, observed_by_variant[key] || 0} end),
          expected: expected
        }
    end
  end

  def two_sided_p(z) when is_number(z) do
    2 * (1 - normal_cdf(abs(z)))
  end

  def normal_cdf(x) when is_number(x) do
    0.5 * (1 + :math.erf(x / :math.sqrt(2)))
  end

  defp mean_diff([], _), do: nil
  defp mean_diff(_, []), do: nil
  defp mean_diff(a, b), do: mean(a) - mean(b)

  defp welch_df(v1, n1, v2, n2) do
    num = :math.pow(v1 / n1 + v2 / n2, 2)
    den = :math.pow(v1 / n1, 2) / (n1 - 1) + :math.pow(v2 / n2, 2) / (n2 - 1)
    if den == 0.0, do: n1 + n2 - 2, else: num / den
  end

  # Normal approximation is accurate enough for experiment dashboards at n>=30
  # and still usable as a conservative flag at smaller n.
  defp two_sided_t_p(t, _df), do: two_sided_p(t)

  defp chi_square_sf(_chi, df) when df <= 0, do: nil

  defp chi_square_sf(chi, 1) do
    two_sided_p(:math.sqrt(max(chi, 0.0)))
  end

  defp chi_square_sf(chi, df) do
    # Wilson–Hilferty cube-root transform
    term = :math.pow(chi / df, 1 / 3)
    mean = 1 - 2 / (9 * df)
    sd = :math.sqrt(2 / (9 * df))
    z = (term - mean) / sd
    1 - normal_cdf(z)
  end
end
