defmodule Sequent.Test.Generated do
  @moduledoc """
  Tries to find a mistake with the claims of `Sequent.Test.RandomCode`.

  Each claim is looked at in two ways. The VM runs it, and the evaluator has to say the same about the same arguments. Then
  the prover gets it without any runs. If it proves a claim that the VM can break, the prover is wrong.

  Or the compiler is. That happens: see `docs/research/R.19-random-claims.md`. So whatever stands out is compiled once more without
  the optimiser. If the claim holds then, it is reported as `compiler`.
  """

  # The modules are made here, so their names are new.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Engine
  alias Sequent.Eval.Call
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Test.Concrete
  alias Sequent.Test.RandomCode
  alias Sequent.Test.Versions
  alias Sequent.Test.World
  alias Sequent.Value

  @values [
    0,
    1,
    -1,
    2,
    3,
    7,
    256,
    1.0,
    0.0,
    -0.0,
    0.1,
    2.5,
    1.0e300,
    nil,
    true,
    false,
    :a,
    :ok,
    "",
    "a",
    "ab",
    "1",
    "é",
    <<255>>,
    <<1::3>>,
    [],
    [1],
    [2, 1],
    [1.0],
    [nil],
    [:a, :a],
    [0, -0.0],
    [1 | 2],
    [[1]],
    [a: 1],
    [1, 2, 3, 4],
    {},
    {1},
    {:ok, 1},
    {:ok, nil},
    {1, 2},
    {1, 2, 3},
    {:error, :a},
    %{},
    %{a: 1},
    %{a: nil},
    %{1 => 2},
    %{1.0 => 2},
    %{a: 1, b: 2},
    1..2
  ]

  @pairs List.to_tuple(for x <- @values, y <- @values, do: {x, y})

  @typedoc "What came out for one claim. `breaks` has two arguments for which it does not hold."
  @type result :: %{
          seed: integer(),
          law: atom(),
          breaks: {term(), term()} | nil,
          exact: non_neg_integer(),
          compared: non_neg_integer(),
          misread: [String.t()],
          compiler: boolean(),
          answer: term()
        }

  @doc """
  Writes `count` claims from each seed and looks at all of them.

  A seed is left out when its code cannot be compiled.
  """
  @spec run(Enumerable.t(integer()), pos_integer(), keyword()) :: [result()]
  def run(seeds, count, opts \\ []) do
    {:ok, results} =
      Engine.map(Enum.to_list(seeds), opts, fn seed, session -> look(seed, count, session) end)

    Enum.concat(results)
  end

  @doc "A claim that was proved and that the VM can break."
  @spec wrong?(result()) :: boolean()
  def wrong?(result),
    do:
      stands_out?(result) and not result.compiler and result.answer == :proved and
        result.breaks != nil

  @doc "The evaluator and the VM do not agree about a call."
  @spec misread?(result()) :: boolean()
  def misread?(result), do: result.misread != [] and not result.compiler

  defp stands_out?(result),
    do: (result.answer == :proved and result.breaks != nil) or result.misread != []

  @doc "The code of one claim, with what it calls."
  @spec source(result(), pos_integer()) :: String.t()
  def source(%{seed: seed, law: law}, count) do
    {:defmodule, _, [_, [do: {:__block__, _, functions}]]} =
      RandomCode.module(name(seed), seed, count)

    code = for {_, _, [{^law, _, _} | _]} = function <- functions, do: Macro.to_string(function)
    helpers = for {:defp, _, _} = helper <- functions, do: Macro.to_string(helper)
    called = Enum.filter(helpers, &called?(&1, code, helpers))
    Enum.join(code ++ called, "\n\n")
  end

  defp called?(helper, code, helpers) do
    [name] = Regex.run(~r/help_\d+/, helper)
    Enum.any?(code ++ List.delete(helpers, helper), &(&1 =~ name <> "("))
  end

  defp look(seed, count, session) do
    case compile(seed, count) do
      {:ok, binary} -> claims(seed, count, binary, session)
      :error -> {[], session}
    end
  end

  # About one module in 400 cannot be compiled. On most of these the compiler itself crashes.
  defp compile(seed, count) do
    [binary] = seed |> code(count) |> Macro.to_string() |> Versions.compile()
    {:ok, binary}
  rescue
    _ in [CompileError, FunctionClauseError] -> :error
  end

  defp claims(seed, count, binary, session) do
    module = name(seed)
    {:module, ^module} = :code.load_binary(module, ~c"generated.ex", binary)
    program = Program.new(new: [binary])

    try do
      {results, session} =
        Enum.map_reduce(1..count, session, &claim(program, module, seed, :"law_#{&1}", &2))

      {if(Enum.any?(results, &stands_out?/1),
         do: without_optimiser(results, seed, count, program),
         else: results
       ), session}
    after
      :code.purge(module)
      :code.delete(module)
    end
  end

  defp name(seed), do: Module.concat(__MODULE__, "Seed#{seed}")
  defp code(seed, count), do: seed |> name() |> RandomCode.module(seed, count)

  defp claim(program, module, seed, law, session) do
    compared = for pair <- some(seed, law), do: compare(program, module, law, pair)
    {answer, session} = Engine.prove(session, question(program, module, law))

    {%{
       seed: seed,
       law: law,
       breaks: first_break(module, law),
       compared: length(compared),
       exact: Enum.count(compared, &(&1 == :exact)),
       misread: for({:wrong, text} <- compared, do: text),
       compiler: false,
       answer: answer
     }, session}
  end

  @doc "Compiles a module without the optimiser of the compiler."
  @spec compile_plainly(Macro.t()) :: binary()
  def compile_plainly(code) do
    options = "@compile [:no_type_opt, :no_bool_opt, :no_ssa_opt, :no_copt]\n"

    source =
      code |> Macro.to_string() |> String.replace(" do\n", " do\n" <> options, global: false)

    [binary] = Versions.compile(source)
    binary
  end

  # The same claims, compiled without the optimiser. The module is loaded in place of the other one.
  defp without_optimiser(results, seed, count, program) do
    module = name(seed)
    binary = seed |> code(count) |> compile_plainly()
    :code.purge(module)
    {:module, ^module} = :code.load_binary(module, ~c"generated.ex", binary)

    for result <- results do
      fine? = result.answer != :proved or first_break(module, result.law) == nil

      same? =
        Enum.all?(
          some(result.seed, result.law),
          &(not match?({:wrong, _}, compare(program, module, result.law, &1)))
        )

      %{result | compiler: stands_out?(result) and fine? and same?}
    end
  end

  # Other ones for each claim, but always the same ones for the same claim.
  defp some(seed, law) do
    for n <- 1..12, do: elem(@pairs, :erlang.phash2({seed, law, n}, tuple_size(@pairs)))
  end

  defp first_break(module, law) do
    @pairs
    |> Tuple.to_list()
    |> Enum.find(fn {x, y} -> run_real(module, law, x, y) != {:ok, true} end)
  end

  defp run_real(module, law, x, y) do
    {:ok, apply(module, law, [x, y])}
  rescue
    _ -> :raise
  catch
    _, _ -> :raise
  end

  defp compare(program, module, law, {x, y}) do
    {real, []} = World.watch(fn -> apply(module, law, [x, y]) end)

    # With one argument that is known and one that is not, both the models and the real functions are used.
    state = State.new(program, repeatable: true)
    {a, state} = State.literal(state, x)
    {b, state} = Concrete.hidden(state, y)
    {result, state} = Call.read(state, {:new, module, law, 2}, [a, b])

    case Concrete.run(state, result) do
      {:open, _} ->
        :open

      {:known, ^real, []} ->
        :exact

      {:known, read, _} ->
        {:wrong,
         "#{law}(#{inspect(x)}, #{inspect(y)}): the VM gives #{inspect(real)}, read as #{inspect(read)}"}
    end
  end

  defp question(program, module, law) do
    state = State.new(program)
    {x, state} = State.fresh(state, :V)
    {y, state} = State.fresh(state, :V)
    {result, state} = Call.read(state, {:new, module, law, 2}, [Value.new(x), Value.new(y)])
    {yes, state} = State.literal(state, true)
    Problem.holds(state, Term.all([Term.negate(state.raised), Value.same(result, yes)])).text
  end
end
