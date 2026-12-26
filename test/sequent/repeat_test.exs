defmodule Sequent.RepeatTest do
  @moduledoc """
  The same code gives the same questions and the same report in every VM.

  A map with atoms as keys has another order in each VM, because that depends on which atom was made first. When a question is
  built by going through such a map, nobody notices: the answers are nearly always the same. So the VMs here make their atoms
  in different orders, and every question is compared.
  """
  use ExUnit.Case, async: true

  @moduletag :engine
  @moduletag :tmp_dir
  @moduletag timeout: 120_000

  # This has to be a file of its own. A script is compiled as a whole, which loads the modules that it names, and then all
  # of their atoms are there before its first line runs.
  @atoms ~S"""
  seed = System.argv() |> hd() |> String.to_integer()
  :rand.seed(:exsss, {seed, seed, seed})

  words =
    for file <- Path.wildcard("lib/**/*.ex") ++ Path.wildcard("test/support/**/*.ex"),
        [word] <- Regex.scan(~r/[A-Za-z_][A-Za-z0-9_]+\??/, File.read!(file)),
        uniq: true,
        do: word

  for word <- Enum.shuffle(words), do: String.to_atom(word)
  for word <- Enum.shuffle(words), do: String.to_atom("Elixir." <> word)
  """

  @check ~S"""
  [_, answers, report] = System.argv()
  alias Sequent.{Check, Program, Report, Store}
  store = Store.open(answers)
  order = Map.keys(%{law: 1, ensures: 1, never_raises: 1, keeps_spec: 1, proved: 1, refuted: 1})

  text =
    for module <- [Sequent.Test.Claims.Money, Sequent.Test.Promises, Sequent.Test.Everyday] do
      program = Program.new(own: [module])
      {:ok, answers} = Check.run(program, [module], store: store, jobs: 3)
      [Enum.map(answers, &Report.claim(program, &1)), Report.summary(answers)]
    end

  File.write!(report, text)
  Store.save(store)
  IO.write(inspect(order))
  """

  test "three VMs ask the same questions and say the same", %{tmp_dir: folder} do
    paths = Enum.flat_map(Path.wildcard("_build/test/lib/*/ebin"), &["-pa", &1])
    [atoms, check] = for name <- ["atoms.exs", "check.exs"], do: Path.join(folder, name)
    File.write!(atoms, @atoms)
    File.write!(check, @check)

    results =
      1..3
      |> Task.async_stream(
        fn seed ->
          [answers, report] =
            for name <- ["answers", "report"], do: Path.join(folder, "#{name}#{seed}")

          arguments = paths ++ ["-r", atoms, check, Integer.to_string(seed), answers, report]
          assert {order, 0} = System.cmd("elixir", arguments)
          {_, _, _, kept} = answers |> File.read!() |> :erlang.binary_to_term()

          # That there was no proof is only kept when it was found out quickly. So on a busy machine it can be missing.
          questions = for {question, answer, _} <- kept, answer != false, do: question
          {order, File.read!(report), Enum.sort(questions)}
        end,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, result} -> result end)

    # Without this, nothing would have been tested.
    assert results |> Enum.uniq_by(&elem(&1, 0)) |> length() == 3

    assert [{report, questions}] = results |> Enum.map(&Tuple.delete_at(&1, 0)) |> Enum.uniq()
    assert report =~ "keeps its @ensures"
    assert length(questions) > 100
  end
end
