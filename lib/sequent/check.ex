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

  @doc """
  Answers all claims of some modules. Options are those of `Sequent.Laws.run/3` and `Sequent.Sweep.run/3`, and `:around`: other
  modules whose functions these can reach. What those ensure is proved too, because it can help. There are no answers about
  them.
  """
  @spec run(Program.t(), [module()], keyword()) :: {:ok, [Answer.t()]} | {:error, term()}
  def run(program, modules, opts \\ []) do
    {around, opts} = Keyword.pop(opts, :around, [])
    functions = automatic(program, modules)
    asked = Laws.goals(program, modules)
    helping = for [%{claim: {:ensures, _}} | _] = claim <- Laws.goals(program, around), do: claim

    with {:ok, written} <- Laws.run(program, asked, [{:helping, helping} | opts]),
         opts = Keyword.put(opts, :ensured, written.ensured),
         {:ok, automatic} <- Sweep.run(program, functions, opts),
         do: {:ok, written.answers ++ automatic}
  end

  @doc """
  What there is to ask about some modules, without an answer. For modules that say `use Sequent` these are the claims that
  `run/3` answers, in the same order. For others they are those of `Sequent.Sweep.run/3`.
  """
  @spec claims(Program.t(), [module()]) :: [Answer.claim()]
  def claims(program, modules) do
    written = for [%{claim: claim} | _] <- Laws.goals(program, modules), do: claim

    automatic =
      for module <- modules,
          Contract.options(program, module)[:check] != :contracts,
          function <- Sweep.functions(program, [module]),
          claim <- Sweep.claims(program, function),
          do: {claim, mfa(function)}

    written ++ automatic
  end

  # The functions that are asked about although nothing was written for them.
  defp automatic(program, modules) do
    asked =
      for module <- modules,
          options = Contract.options(program, module),
          options[:check] != :contracts,
          do: module

    Sweep.functions(program, asked)
  end

  @doc """
  The calls that nobody looks at. Each is a public function that is not checked, and a function with `@requires` that it calls. A
  `@requires` helps only if every caller keeps it.
  """
  @spec unchecked(Program.t(), [module()]) :: [{mfa(), mfa()}]
  def unchecked(program, modules) do
    checked = automatic(program, modules)

    for module <- modules,
        {name, arity} <- program |> Program.exports(:new, module) |> Enum.sort(),
        function = {:new, module, name, arity},
        function not in checked,
        callee <- program |> inside(function) |> Enum.sort(),
        Contract.of(program, callee, :requires) != [],
        do: {mfa(function), mfa(callee)}
  end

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
