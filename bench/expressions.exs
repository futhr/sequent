defmodule Bench.Expressions do
  @moduledoc """
  Looks for a regular expression that is called bounded and is not, see `Sequent.Primitives.Steps`.

      MIX_ENV=test mix run bench/expressions.exs [--minutes 1] [--seed 1] [--jobs 4]

  PCRE is told to give up after 100 steps for each character. Ends with 1 if it does so for a bounded expression.
  """
  alias Sequent.Primitives.Steps
  alias Sequent.Test.Expressions

  @options [minutes: :integer, seed: :integer, jobs: :integer]
  @batch 2_000

  def main(arguments) do
    {opts, []} = OptionParser.parse!(arguments, strict: @options)
    until = System.monotonic_time(:second) + 60 * (opts[:minutes] || 1)
    seed = opts[:seed] || 1

    found =
      Stream.iterate(1, &(&1 + 1))
      |> Stream.take_while(fn _ -> System.monotonic_time(:second) < until end)
      |> Task.async_stream(&batch({seed, &1, 0}),
        max_concurrency: opts[:jobs] || 4,
        timeout: :infinity
      )
      |> Enum.flat_map(fn {:ok, found} -> found end)

    all = Enum.frequencies_by(found, fn {bounded?, many?, _} -> {bounded?, many?} end)
    wrong = for {true, true, what} <- found, do: what
    bounded = Map.get(all, {true, false}, 0) + length(wrong)
    open = Map.get(all, {false, false}, 0) + Map.get(all, {false, true}, 0)

    IO.puts(
      "seed #{seed}: #{length(found)} expressions. #{bounded} are bounded, and #{length(wrong)} of them need too many steps."
    )

    IO.puts("Of the #{open} others, #{Map.get(all, {false, true}, 0)} do.")

    for {source, options, text} <- wrong,
        do: IO.puts("wrong: #{source} with #{inspect(options)} for #{inspect(text)}")

    if wrong != [], do: System.halt(1)
  end

  defp batch(seed) do
    :rand.seed(:exsss, seed)

    for _ <- 1..@batch,
        {source, writer} = Expressions.random(),
        options = Enum.random([[], [], [:caseless], [:multiline], [:dotall]]),
        match?({:ok, _}, :re.compile(source, options)) do
      text =
        writer |> Expressions.texts(20) |> Enum.find(&Expressions.too_many?(source, options, &1))

      {Steps.bounded?(source, options), text != nil, {source, options, text}}
    end
  end
end

Bench.Expressions.main(System.argv())
