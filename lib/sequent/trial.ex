defmodule Sequent.Trial do
  @moduledoc """
  Runs functions, laws and contracts on random arguments that fit their types, and looks for a call that goes wrong.

  Only code that can do no harm is run. The arguments depend on nothing but the function and its code, so a failure that was
  found once is found again.

  Arguments that do not pass `@requires` are left out. A private function, a contract and a law are run in the twin of their
  module, see `Sequent.Twin`. A public function is always run itself.
  """

  alias Sequent.Calls
  alias Sequent.Contract
  alias Sequent.Generate
  alias Sequent.Goal
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Purity.Passed
  alias Sequent.Reader
  alias Sequent.Reads
  alias Sequent.Runner
  alias Sequent.Twin
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @enforce_keys [:types, :result, :call, :outcomes]
  defstruct [:types, :result, :call, :outcomes, first: [], few?: false]

  @typedoc """
  What happened to a call. `:not_allowed` means that the arguments did not pass `@requires`. With an `@ensures`, `:judged`
  has the result and what the condition gave for it.
  """
  @type outcome ::
          Runner.outcome()
          | :not_allowed
          | {:judged, result :: term(), {:returned, term()} | {:raised, String.t()}}

  @type t :: %__MODULE__{
          types: [Form.typed()],
          result: Form.typed() | nil,
          call: ([[term()]] -> [outcome()]),
          outcomes: [{[term()], outcome()}],
          first: [{[term()], outcome()}],
          few?: boolean()
        }

  # Smaller inputs are tried this many at a time.
  @together 20
  # With `@requires`, this many times as many arguments are made, because some will not pass.
  @spare 5
  # When fewer than this pass, more are asked for.
  @few 20
  @runs 400

  @doc "How often a function is run when nothing else is asked for."
  @spec default_runs() :: pos_integer()
  def default_runs, do: @runs

  @doc """
  Runs a function `count` times. Gives `nil` when it cannot be run: it has effects, it is private and its module has no
  twin, a module that it needs is missing where it would run, or its `@spec` has a part for which no values can be made.

  With a `Sequent.Peer` it runs in that VM, and otherwise in this one.
  """
  @spec run(
          Program.t(),
          Program.function_id(),
          Reader.signature(),
          non_neg_integer(),
          Peer.t() | nil
        ) :: t() | nil
  def run(_, _, _, 0, _), do: nil

  def run(program, {side, module, name, arity} = function, {types, result, bounds}, count, peer) do
    scope = Form.scope(side, module, bounds)
    requires = conditions(program, function)
    twin = if side == :new and in_twin?(program, function, requires), do: Twin.of(program, module)

    call =
      if Purity.touches_nothing?(program, function) and
           there?(program, [function | requires], peer),
         do: call(program, function, {twin, requires}, peer)

    if call do
      types = Enum.map(types, &{&1, scope})

      about = %{
        seed: {module, name, arity},
        code: [function | requires],
        filter: requires != [],
        function: function,
        peer: peer
      }

      trial(
        program,
        {types, {result, scope}},
        about,
        count,
        {call, passing(twin, requires, peer)}
      )
    end
  end

  # A condition is only there. A private function is run there as well, but no twin is made just for that.
  defp in_twin?(_, _, [_ | _]), do: true
  defp in_twin?(%{versions: %{old: [_ | _]}}, _, []), do: false

  defp in_twin?(program, {_, module, _, _} = function, []),
    do: Contract.options(program, module) != nil and not Program.public?(program, function)

  @doc """
  Does running this function take the twin of its module? Then `Sequent.Twin.prepare/3` has to make it first.
  """
  @spec needs_twin?(Program.t(), Program.function_id()) :: boolean()
  def needs_twin?(program, function) do
    Contract.of(program, function, :example) != [] or
      in_twin?(program, function, Contract.of(program, function, :requires))
  end

  @doc """
  The arguments that the `@example`s of a function give, and the lines of those that the function does not accept.

  They have to fit its `@spec` and to pass its `@requires`. One that raises gives no arguments, so it is not accepted either.
  """
  @spec examples(Program.t(), Program.function_id(), Peer.t() | nil) :: %{
          inputs: [[term()]],
          refused: [non_neg_integer()]
        }
  def examples(program, {side, module, _, _} = function, peer) do
    contracts = if side == :new, do: Contract.of(program, function, :example), else: []
    twin = if contracts != [], do: Twin.of(program, module)

    if twin == nil do
      %{inputs: [], refused: []}
    else
      Program.remember(program, {:examples, function}, fn ->
        read = Enum.map(contracts, &{&1.line, input(program, function, twin, &1, peer)})

        %{
          inputs: for({_, {:ok, input}} <- read, do: input),
          refused: for({line, :error} <- read, do: line)
        }
      end)
    end
  end

  defp input(program, {side, module, _, _} = function, twin, contract, peer) do
    kept = elem(contract.function, 2)
    passing = passing(twin, conditions(program, function), peer)

    fits? = fn input ->
      Enum.any?(Program.signatures(program, function), fn {types, _, bounds} ->
        fits?(program, input, Enum.map(types, &{&1, Form.scope(side, module, bounds)}))
      end)
    end

    with true <- Purity.touches_nothing?(program, contract.function),
         [{:returned, input}] <- calls({twin, kept, 0}, peer).([[]]),
         true <- fits?.(input),
         [_] <- passing.([input]) do
      {:ok, input}
    else
      _ -> :error
    end
  end

  defp fits?(program, input, types) do
    input
    |> Enum.zip(types)
    |> Enum.all?(fn {value, type} -> Member.of?(program, value, type) == true end)
  end

  # How to call the function, or `nil`.
  defp call(program, {_, module, name, arity} = function, {twin, requires}, peer) do
    public? = Program.public?(program, function)

    cond do
      public? and requires == [] -> calls({module, name, arity}, peer)
      twin == nil -> nil
      true -> planned(plan(twin, requires, {if(public?, do: module, else: twin), name}), peer)
    end
  end

  @doc """
  Runs a law or an `@ensures` `count` times, as `run/5` does for a function.
  """
  @spec goal(Program.t(), Goal.t(), non_neg_integer(), Peer.t() | nil) :: t() | nil
  def goal(_, _, 0, _), do: nil

  def goal(program, %Goal{} = goal, count, peer) do
    twin = Twin.of(program, goal.module)
    code = Enum.reject([goal.function, goal.body | goal.requires], &is_nil/1)

    if twin && Enum.all?(code, &runnable?(program, &1)) && there?(program, code, peer) do
      about = %{
        seed: goal.claim,
        code: code,
        filter: goal.requires != [],
        function: goal.function,
        peer: peer
      }

      calls = {planned(goal_plan(program, twin, goal), peer), passing(twin, goal.requires, peer)}
      trial(program, {goal.types, nil}, about, count, calls)
    end
  end

  defp goal_plan(_, twin, %{function: nil} = goal),
    do: plan(twin, goal.requires, {twin, elem(goal.body, 2)})

  defp goal_plan(program, twin, %{function: {_, module, name, _}} = goal) do
    owner = if Program.public?(program, goal.function), do: module, else: twin
    plan = plan(twin, goal.requires, {owner, name})
    %{plan | ensures: elem(goal.body, 2)}
  end

  # A function that is not there raises too. That says something about where it was run, and nothing about the code. So
  # everything of the project that can be reached has to be there. Private functions are in the twin or in their module.
  defp there?(program, functions, peer) do
    needed =
      for function <- functions,
          {_, module, name, arity} = callee <- Calls.reachable(program, function),
          Program.own?(program, module),
          Program.public?(program, callee),
          uniq: true,
          do: {module, name, arity}

    if peer,
      do: Peer.call(peer, {__MODULE__, :exported?, [needed]}, false),
      else: exported?(needed)
  end

  @doc false
  @spec exported?([mfa()]) :: boolean()
  def exported?(functions) do
    Enum.all?(functions, fn {module, name, arity} ->
      Code.ensure_loaded?(module) and function_exported?(module, name, arity)
    end)
  end

  # The functions that are passed in are made by `Sequent.Generate`, and are pure.
  defp runnable?(program, function),
    do: Purity.touches_nothing?(program, function) or Passed.positions(program, function) != nil

  defp conditions(program, function),
    do: for(contract <- Contract.of(program, function, :requires), do: contract.function)

  defp plan(twin, requires, call),
    do: %{twin: twin, requires: Enum.map(requires, &elem(&1, 2)), call: call, ensures: nil}

  defp trial(program, {types, result}, about, count, {call, passing}) do
    # Without arguments every call is the same one.
    count = if types == [], do: min(count, 1), else: count
    many = if about.filter, do: count * @spare, else: count
    {written, more} = written(program, about, types)
    literals = Generate.all_literals(program, about.code ++ more)

    made =
      case Generate.values(program, types, seed: about.seed, count: many, literals: literals) do
        {:ok, inputs} -> if about.filter, do: passing.(inputs), else: inputs
        # Without a generator, only what was written can be tried.
        _ when written == [] -> nil
        _ -> []
      end

    if made do
      inputs = Enum.take(written ++ made, count)
      outcomes = Enum.zip(inputs, call.(inputs))
      few? = about.filter and length(inputs) < min(@few, count)
      %__MODULE__{types: types, result: result, call: call, outcomes: outcomes, few?: few?}
    end
  end

  # What the `@example`s give for these types, and the code of the examples. The numbers and names in it are used in other inputs too.
  defp written(_, %{function: nil}, _), do: {[], []}

  defp written(program, %{function: function, peer: peer}, types) do
    %{inputs: inputs} = examples(program, function, peer)

    {Enum.filter(inputs, &fits?(program, &1, types)),
     for(contract <- Contract.of(program, function, :example), do: contract.function)}
  end

  defp passing(twin, requires, peer) do
    call = planned(plan(twin, requires, nil), peer)

    fn inputs ->
      for {input, {:returned, _}} <- Enum.zip(inputs, call.(inputs)), do: input
    end
  end

  # -- Making the calls --------------------------------------------------------------------------

  defp planned(plan, peer) do
    call = calls({Twin, :perform, 2}, peer)

    fn inputs ->
      for outcome <- call.(Enum.map(inputs, &[plan, &1])) do
        case outcome do
          {:returned, {:called, value}} -> {:returned, value}
          {:returned, {:called, value, judged}} -> {:judged, value, judged}
          {:returned, :not_allowed} -> :not_allowed
          other -> other
        end
      end
    end
  end

  defp calls({module, name, _} = function, peer) do
    fn inputs ->
      Reads.note(:ran)

      if peer,
        do: peer |> Peer.run([{function, inputs}]) |> hd(),
        else: Runner.each(inputs, &apply(module, name, &1))
    end
  end

  @doc """
  The same trial with other arguments. Those that do not certainly fit the types are left out, and those that do not pass
  `@requires`. A failure with them would say nothing about the function.
  """
  @spec again(Program.t(), t(), [[term()]]) :: t()
  def again(program, trial, inputs) do
    inputs = Enum.filter(inputs, &fits?(program, &1, trial.types))

    outcomes =
      for {_, outcome} = tried when outcome != :not_allowed <-
            Enum.zip(inputs, trial.call.(inputs)),
          do: tried

    %{trial | first: [], outcomes: outcomes}
  end

  @doc """
  The same trial with some arguments that are looked at before the others, see `again/3`. They are not counted. They come from an
  earlier run, and the report should not depend on whether there was one.
  """
  @spec first(Program.t(), t(), [[term()]]) :: t()
  def first(_, trial, []), do: trial
  def first(program, trial, inputs), do: %{trial | first: again(program, trial, inputs).outcomes}

  @doc """
  The same trial with another public function beside the first. Each outcome is then a pair. `nil` when the other one cannot be run.
  """
  @spec beside(Program.t(), t(), Program.function_id(), Peer.t() | nil) :: t() | nil
  def beside(program, trial, {_, module, name, arity} = function, peer) do
    if Purity.touches_nothing?(program, function) and there?(program, [function], peer) do
      other = calls({module, name, arity}, peer)
      call = fn inputs -> Enum.zip(trial.call.(inputs), other.(inputs)) end
      {inputs, outcomes} = Enum.unzip(trial.outcomes)
      pairs = Enum.zip(outcomes, other.(inputs))
      %{trial | call: call, outcomes: Enum.zip(inputs, pairs)}
    end
  end

  @doc """
  The same trial with more arguments, when few random ones passed `@requires`. `find` gets the number that is missing, and gives
  arguments that may pass. Whatever else it gives is handed on.
  """
  @spec enough(Program.t(), t(), acc, (pos_integer(), acc -> {[[term()]], acc})) :: {t(), acc}
        when acc: term()
  def enough(program, %{few?: true} = trial, acc, find) do
    {inputs, acc} = find.(@few - length(trial.outcomes), acc)
    more = again(program, trial, inputs)
    {%{trial | outcomes: trial.outcomes ++ more.outcomes}, acc}
  end

  def enough(_, trial, acc, _), do: {trial, acc}

  @doc """
  Tries arguments of which the engine thinks that a claim could fail with them. Gives the failure, or else the first arguments with
  which nothing went wrong, or `nil` when none of them could be used.
  """
  @spec confirm(Program.t(), t(), [[term()]], (outcome() -> boolean())) ::
          {:failed, Sequent.Answer.example()} | {:passed, [term()]} | nil
  def confirm(program, trial, inputs, wrong?) do
    trial = again(program, trial, inputs)

    cond do
      example = example(program, trial, wrong?) ->
        {:failed, example}

      passed = Enum.find(trial.outcomes, fn {_, outcome} -> returned?(outcome) end) ->
        {:passed, elem(passed, 0)}

      true ->
        nil
    end
  end

  # -- What came out -----------------------------------------------------------------------------

  @doc "A call for which `wrong?` holds, made as small as possible, or `nil`."
  @spec example(Program.t(), t(), (outcome() -> boolean())) :: Sequent.Answer.example() | nil
  def example(program, trial, wrong?) do
    all = trial.first ++ trial.outcomes

    with {arguments, _} <- Enum.find(all, fn {_, outcome} -> wrong?.(outcome) end) do
      first_wrong = fn candidates -> candidates |> trial.call.() |> Enum.find_index(wrong?) end
      search = &Generate.first_of(&1, @together, first_wrong)
      smaller = Generate.shrink_with(program, trial.types, arguments, search)

      case hd(trial.call.([smaller])) do
        {:judged, value, judged} ->
          %{arguments: smaller, outcome: {:returned, value}, judged: judged}

        outcome ->
          %{arguments: smaller, outcome: outcome}
      end
    end
  end

  @doc "Does this outcome show that a law or an `@ensures` does not hold? Only exactly `true` will do."
  @spec broken?(outcome(), Goal.t()) :: boolean()
  def broken?({:judged, _, judged}, _), do: judged != {:returned, true}
  def broken?({:returned, value}, %{function: nil}), do: value !== true
  def broken?({:raised, _, _}, %{function: nil}), do: true
  def broken?(_, _), do: false

  @doc "How many calls were made, and what became of them."
  @spec counts(t()) :: Sequent.Answer.runs()
  def counts(trial) do
    returned = Enum.count(trial.outcomes, &returned?(elem(&1, 1)))
    stopped = Enum.count(trial.outcomes, &match?({_, :limit}, &1))
    %{tried: length(trial.outcomes), returned: returned, stopped: stopped}
  end

  defp returned?({:returned, _}), do: true
  defp returned?({:judged, _, _}), do: true
  defp returned?(_), do: false
end
