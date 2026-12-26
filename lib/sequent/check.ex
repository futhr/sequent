defmodule Sequent.Check do
  @moduledoc """
  Checks everything that is written in some modules: contracts, laws, and the claims that come without being written.

  Contracts and laws come first. Functions that turn out to keep their `@ensures` then help with the other claims, such as
  "never raises".
  """

  alias Sequent.Answer
  alias Sequent.Calls
  alias Sequent.Contract
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Sweep

  @typedoc """
  The answers, and the calls that nobody looked at: a function that is not checked, and one with `@requires` that it calls.
  """
  @type result :: %{answers: [Answer.t()], unchecked: [{mfa(), mfa()}]}

  @doc "The modules that say `use Sequent`."
  @spec modules(Program.t(), [module()]) :: [module()]
  def modules(program, modules), do: Enum.filter(modules, &(Contract.options(program, &1) != nil))

  @doc """
  Answers all claims of some modules. Options are those of `Sequent.Laws.run/3` and `Sequent.Sweep.run/3`.
  """
  @spec run(Program.t(), [module()], keyword()) :: {:ok, result()} | {:error, term()}
  def run(program, modules, opts \\ []) do
    automatic =
      for module <- modules, Contract.options(program, module)[:check] != :contracts, do: module

    functions = Sweep.functions(program, automatic)

    with {:ok, written} <- Laws.run(program, Laws.goals(program, modules), opts),
         opts = Keyword.put(opts, :ensured, written.ensured),
         {:ok, automatic} <- Sweep.run(program, functions, opts) do
      {:ok, %{answers: written.answers ++ automatic, unchecked: unchecked(program, functions)}}
    end
  end

  # A `@requires` helps only if every caller keeps it. These are the callers that are not asked about.
  defp unchecked(program, checked) do
    all = Program.modules(program, :new)

    if Enum.any?(all, &requires?(program, &1)) do
      for module <- all,
          {name, arity} <- program |> Program.exports(:new, module) |> Enum.sort(),
          function = {:new, module, name, arity},
          function not in checked,
          callee <- program |> inside(function) |> Enum.sort(),
          Contract.of(program, callee, :requires) != [],
          do: {mfa(function), mfa(callee)}
    else
      []
    end
  end

  defp requires?(program, module),
    do: program |> Contract.all(module) |> Enum.any?(&(&1.kind == :requires))

  # What a public function calls, also through private functions of its module.
  defp inside(program, {_, module, _, _} = function) do
    public = Program.exports(program, :new, module)

    inside(program, [function], public, %{function => true})
    |> Map.keys()
    |> List.delete(function)
  end

  defp inside(_, [], _, seen), do: seen

  defp inside(program, [function | rest], public, seen) do
    {_, own, _, _} = function

    next =
      for {module, name, arity} <- Calls.of(program, function) || [],
          callee = {:new, module, name, arity},
          not is_map_key(seen, callee),
          do: callee

    private =
      for {_, module, name, arity} = callee <- next,
          module == own and not MapSet.member?(public, {name, arity}),
          do: callee

    inside(program, private ++ rest, public, Map.merge(seen, Map.new(next, &{&1, true})))
  end

  defp mfa({_, module, name, arity}), do: {module, name, arity}
end
