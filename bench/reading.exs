defmodule Sequent.Bench.Reading do
  @moduledoc """
  Compares how the functions of the standard library are read with what they do, see `Sequent.Test.Reading`.

      MIX_ENV=test mix run bench/reading.exs [--count 20] [--seed 1] [--jobs 4] [--only String]

      MIX_ENV=test mix run bench/reading.exs --sweep [--count 1000] [--seed 1] [--jobs 4]

  The second form reads every public function of `elixir`, `ex_unit` and `mix`, and says how many could be read to their end. The others
  are longer than the steps that one question has, and count as an unknown part. Then it
  sweeps the modules of `elixir`, and runs whatever was proved again with other arguments.

  Ends with 1 if something that was read, or proved, is not so.
  """

  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Reading

  @options [count: :integer, seed: :integer, jobs: :integer, only: :string, sweep: :boolean]

  def main(arguments) do
    {opts, []} = OptionParser.parse!(arguments, strict: @options)
    if opts[:sweep], do: sweep(opts), else: compare(opts)
  end

  defp sweep(opts) do
    public =
      for app <- [:elixir, :ex_unit, :mix] do
        Application.load(app)
        modules = written_in_elixir(app)
        program = Program.new(own: modules)

        results =
          for module <- modules,
              {name, arity} <- Program.exports(program, :new, module),
              name not in [:__info__, :module_info, :behaviour_info],
              not String.starts_with?("#{name}", "MACRO-"),
              do: {module, name, arity}

        found =
          each(results, opts, fn {module, name, arity} ->
            Reading.readable(program, {:new, module, name, arity})
          end)

        IO.puts(
          "#{app}: #{length(found)} functions, #{share(found, &(&1 == :ok))} read. #{inspect(Enum.frequencies(found))}"
        )

        found
      end

    all = Enum.concat(public)

    IO.puts(
      "together: #{length(all)} functions, #{Float.round(100 * Enum.count(all, &(&1 == :ok)) / length(all), 1)}% read"
    )

    modules = written_in_elixir(:elixir)
    program = Program.new(own: modules)
    {:ok, peer} = Peer.start([])

    {:ok, answers} =
      Sweep.run(program, Sweep.functions(program, modules), jobs: opts[:jobs] || 4, peer: peer)

    Peer.stop(peer)
    IO.puts("sweep of elixir: #{inspect(Enum.frequencies_by(answers, & &1.verdict))}")

    wrong =
      answers
      |> each(opts, &Reading.contradicted(program, [&1], opts[:count] || 1_000, opts[:seed] || 1))
      |> Enum.concat()

    for {claim, arguments, outcome} <- Enum.take(wrong, 20),
        do: IO.puts("wrong: #{inspect(claim)} for #{inspect(arguments)}: #{inspect(outcome)}")

    IO.puts("#{length(wrong)} calls contradict an answer")
    if wrong != [], do: System.halt(1)
  end

  # A part of Elixir is written in Erlang.
  defp written_in_elixir(app),
    do:
      for(
        module <- Application.spec(app, :modules),
        match?("Elixir." <> _, Atom.to_string(module)),
        do: module
      )

  defp each(items, opts, fun) do
    items
    |> Task.async_stream(fun, max_concurrency: opts[:jobs] || 4, timeout: 600_000)
    |> Enum.map(fn {:ok, found} -> found end)
  end

  defp compare(opts) do
    program = Program.new()

    functions =
      if opts[:only],
        do: Reading.functions(program, [Module.concat([opts[:only]])]),
        else: Reading.functions(program)

    results =
      functions
      |> Task.async_stream(&Reading.compare(program, &1, opts[:count] || 20, opts[:seed] || 1),
        max_concurrency: opts[:jobs] || 4,
        timeout: 300_000,
        on_timeout: :kill_task
      )
      |> Enum.zip_with(functions, fn result, function -> {function, result} end)

    late = for {function, {:exit, _}} <- results, do: function

    compared =
      for {function, {:ok, found}} <- results, one <- found, do: Map.put(one, :function, function)

    wrong = for %{verdict: {:wrong, problems}} = one <- compared, do: {one, problems}

    for {one, problems} <- Enum.take(wrong, 40) do
      IO.puts("wrong, #{by(one.how)}: #{words(one.function)} for #{inspect(one.arguments)}")
      IO.puts("  #{inspect(problems, limit: 20)}")
    end

    for function <- late, do: IO.puts("took too long: #{words(function)}")

    for how <- [:model, :code, :known] do
      own = for %{how: ^how} = one <- compared, do: one
      returned = for %{noticed?: noticed?} when noticed? != nil <- own, do: noticed?

      IO.puts(
        "#{by(how)}: #{length(own)} calls, #{share(own, &(&1.verdict == :exact))} known exactly. " <>
          "Another result would be noticed in #{share(returned, & &1)} of those that return."
      )
    end

    IO.puts("#{length(functions)} functions, #{length(wrong)} calls read wrongly")
    if wrong != [] or late != [], do: System.halt(1)
  end

  defp by(:known), do: "by its code with known arguments"
  defp by(how), do: "by its #{how}"

  defp words({_, module, name, arity}), do: "#{inspect(module)}.#{name}/#{arity}"

  defp share([], _), do: "none"
  defp share(all, fun), do: "#{round(100 * Enum.count(all, fun) / length(all))}%"
end

Sequent.Bench.Reading.main(System.argv())
