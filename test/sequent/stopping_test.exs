defmodule Sequent.StoppingTest do
  use ExUnit.Case, async: true

  # Research for SQ.11. The true rate and target are both 1/d. A failure
  # has weight 1 and a clean run has weight d-1.
  @mixture [{10, 2}, {4, 1}, {2, 1}]

  test "SQ11-R7 R9 clean runs to the first decision for each sampling plan" do
    for {d, expected} <- [{10, {29, 36, 43}}, {100, {299, 371, 453}}, {1000, {2995, 3724, 4547}}] do
      fixed = first(fn n -> 20 * Integer.pow(d - 1, n) <= Integer.pow(d, n) end)
      one = first(&crossed?(:lower, d, &1, 0, 20))
      either = first(&crossed?(:lower, d, &1, 0, 40))
      assert {fixed, one, either} == expected
    end
  end

  test "SQ11-R6 R8 repeated looks and two directions must share the error allowance" do
    n = 200
    total = Integer.pow(10, n)
    fixed = crossings(n, :fixed, 20)
    early = crossings(n, :repeated_fixed, 20)
    lower = crossings(n, :lower, 20)
    unsplit = crossings(n, :either, 20)
    split = crossings(n, :either, 40)
    four = crossings(n, :either, 160)

    assert fixed * 20 <= total and early * 20 > total
    assert unsplit * 20 > total
    assert lower * 20 <= total and split * 20 <= total and 4 * four * 20 <= total

    # R.28. Round the union bound up and all point values down.
    observed = for mass <- [fixed, early, lower, unsplit, split], do: div(1_000_000 * mass, total)
    assert observed == [32_046, 164_790, 41_917, 71_187, 35_216]
    assert div(4_000_000 * four + total - 1, total) == 31_759
  end

  # Binary search applies only to the clean path, where evidence grows.
  defp first(fun), do: first(fun, 0, 8192)

  defp first(fun, lo, hi) when hi == lo + 1 do
    false = fun.(lo)
    true = fun.(hi)
    hi
  end

  defp first(fun, lo, hi) do
    mid = div(lo + hi, 2)
    if fun.(mid), do: first(fun, lo, mid), else: first(fun, mid, hi)
  end

  # Clear the three denominators before comparing with the threshold.
  defp crossed?(side, d, n, k, threshold) do
    parts =
      for {x, weight} <- @mixture do
        {fail, pass, den} =
          case side do
            :lower -> {d - 1, d * x - 1, x * (d - 1)}
            :upper -> {d * x, d, x + d - 1}
          end

        {weight * Integer.pow(fail, k) * Integer.pow(pass, n - k), Integer.pow(den, n)}
      end

    [{a, b}, {c, e}, {f, g}] = parts
    a * e * g + c * b * g + f * b * e >= 4 * threshold * b * e * g
  end

  # Condition only the surviving paths on earlier decisions. The lower
  # tail for a fixed test still needs the entire binomial distribution.
  defp crossings(limit, plan, threshold) do
    {all, live} =
      Enum.reduce(1..limit, {[1], [1]}, fn n, {all, live} ->
        all = advance(all)
        live = advance(live)
        tails = Enum.scan(all, &+/2)
        total = Integer.pow(10, n)

        keep =
          Enum.zip_with(live, tails, &{&1, &2})
          |> Enum.with_index(fn {mass, tail}, k ->
            if stop?(plan, n, k, threshold, threshold * tail <= total, n == limit),
              do: 0,
              else: mass
          end)

        ^total = Enum.sum(all)
        {all, keep}
      end)

    Enum.sum(all) - Enum.sum(live)
  end

  defp stop?(:fixed, _, _, _, crossed, last), do: last and crossed
  defp stop?(:repeated_fixed, _, _, _, crossed, _), do: crossed
  defp stop?(:lower, n, k, t, _, _), do: crossed?(:lower, 10, n, k, t)

  defp stop?(:either, n, k, t, _, _),
    do: crossed?(:lower, 10, n, k, t) or crossed?(:upper, 10, n, k, t)

  defp advance(row) do
    [0 | row]
    |> Enum.chunk_every(2, 1, [0])
    |> Enum.map(fn [failed, clean] -> failed + 9 * clean end)
  end
end
