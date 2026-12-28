defmodule Sequent.Goal do
  @moduledoc """
  Represents a claim over typed variables and its preconditions.

  A law is one: its arguments are the variables, and its body has to return exactly `true`. An `@ensures` is another: the
  variables are the arguments of the function, and the expression has to be `true` for them and for what the function
  returns.

  The same claim is read for its variables, and in a proof by induction also for smaller values.
  """

  alias Sequent.Calls
  alias Sequent.Contract
  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Value

  @enforce_keys [:claim, :module, :types, :requires, :body, :clauses]
  defstruct [
    :claim,
    :module,
    :types,
    :requires,
    :body,
    :clauses,
    :function,
    :file,
    :line,
    :text,
    :versions,
    names: [],
    uses: [],
    tactics: []
  ]

  @typedoc """
  `requires` and `body` are the functions that hold the expressions, and `clauses` is the code of the body. `function` is
  the one that an `@ensures` belongs to. `text` is the expression as source, and `names` are those of the variables. `uses` are the names of
  other laws of the module that may be used in a proof.

  With `versions`, the claim is that these two functions do the same: both return the same value, or neither returns. Then `body` and
  `clauses` say nothing. A version can have clauses of its own, when it is only a piece of a function.
  """
  @type t :: %__MODULE__{
          claim: Sequent.Answer.claim(),
          module: module(),
          types: [Form.typed()],
          requires: [Program.function_id()],
          body: Program.function_id(),
          clauses: [Sequent.Reader.clause()],
          function: Program.function_id() | nil,
          file: String.t() | nil,
          line: non_neg_integer() | nil,
          text: String.t() | nil,
          versions: {version(), version()} | nil,
          names: [String.t()],
          tactics: Sequent.Tactic.plan(),
          uses: [atom()]
        }

  @typedoc "One of two functions that are compared, with its code when that is not the code of the program."
  @type version ::
          Program.function_id() | {Program.function_id(), [Sequent.Reader.clause()]}

  @typedoc """
  What the claim says for some values: `given` is the condition under which it says anything, `returns` that everything in
  it returns, and `holds` that it is true.
  """
  @type reading :: %{given: Term.t(), returns: Term.t(), holds: Term.t()}

  @doc "The claims that a contract makes. There is one for each clause of the `@spec`."
  @spec all(Program.t(), Contract.t()) :: [t()]
  def all(program, %Contract{kind: kind} = contract) when kind in [:law, :ensures] do
    own = {:new, contract.module, contract.name, contract.arity}
    {function, conditions} = if kind == :law, do: {nil, :law_requires}, else: {own, :requires}

    for {types, _, bounds} <- Program.signatures(program, function || contract.function) do
      scope = Form.scope(:new, contract.module, bounds)

      %__MODULE__{
        claim: {kind, {contract.module, contract.name, contract.arity}},
        module: contract.module,
        types: Enum.map(types, &{&1, scope}),
        requires:
          for(%{function: function} <- Contract.of(program, own, conditions), do: function),
        body: contract.function,
        clauses: Program.clauses(program, contract.function),
        function: function,
        file: Program.file(program, :new, contract.module),
        line: contract.line,
        text: contract.text,
        tactics: if(kind == :law, do: Contract.tactics(program, contract), else: []),
        uses: if(kind == :law, do: Contract.uses(program, contract), else: []),
        names: names(program, contract)
      }
    end
  end

  defp names(program, contract) do
    [{_, variables, _, _} | _] = Program.clauses(program, contract.function)
    for {name, _, _} <- variables, do: Atom.to_string(name)
  end

  @doc """
  The same claim with `===` in place of `==`, or `nil` when that makes no difference.

  Values that are identical are equal too, so this claim is at least as strong. It is also much easier to use: when two
  values are identical, everything that is computed from them is. This is done only where the result of the comparison is
  the result of the claim, or one of several that all have to hold, or one that is enough.
  """
  @spec strict(t()) :: t() | nil
  def strict(goal) do
    clauses =
      for {meta, patterns, guards, body} <- goal.clauses,
          do: {meta, patterns, guards, identical(body)}

    if clauses != goal.clauses, do: %{goal | clauses: clauses}
  end

  defp identical({{:., dot, [:erlang, :==]}, meta, arguments}),
    do: {{:., dot, [:erlang, :"=:="]}, meta, arguments}

  defp identical({{:., _, [:erlang, name]} = function, meta, arguments})
       when name in [:andalso, :orelse],
       do: {function, meta, Enum.map(arguments, &identical/1)}

  defp identical({:__block__, meta, [_ | _] = expressions}),
    do: {:__block__, meta, List.update_at(expressions, -1, &identical/1)}

  defp identical({:case, meta, [value, [do: clauses]]}) do
    clauses = for {:->, meta, [head, body]} <- clauses, do: {:->, meta, [head, identical(body)]}
    {:case, meta, [value, [do: clauses]]}
  end

  defp identical(code), do: code

  @doc """
  New variables of the right types.

  In a law, a variable that is a function stands for every pure function that returns for all arguments of its type.

  `lists` says by position which variables are lists of a known length, as the type of their elements and how many there are.
  """
  @spec variables(State.t(), t(), %{non_neg_integer() => {Form.typed(), non_neg_integer()}}) ::
          {[Value.t()], State.t()}
  def variables(state, goal, lists \\ %{}) do
    goal.types
    |> Enum.with_index()
    |> Enum.map_reduce(%{state | side: :new, module: goal.module}, fn {type, at}, state ->
      case lists do
        %{^at => {element, length}} ->
          {elements, state} =
            Enum.map_reduce(1..length//1, state, fn _, state -> Types.input(state, element) end)

          State.list(state, elements)

        _ ->
          {value, state} = Types.input(state, type)
          {if(law?(goal), do: Types.given(value, type), else: value), state}
      end
    end)
  end

  defp law?(goal), do: goal.function == nil and goal.versions == nil

  @doc """
  Reads the claim for the variables that a question is about. The question is only about those that pass `requires`, so from
  here on that is a fact.
  """
  @spec question(State.t(), t(), [Value.t()]) :: {reading(), State.t()}
  def question(state, goal, variables) do
    {given, state} = Call.all_true(state, goal.requires, variables, :requires)
    {reading, state} = state |> State.fact(given) |> read(goal, variables, true)
    {%{reading | given: given}, state}
  end

  @doc """
  Reads the claim for any values. Nothing that it does is part of what the state goes through. The reading is used only under
  a condition, such as that the values have their types, and where they pass `requires`. Both are known while it is read.
  """
  @spec read(State.t(), t(), [Value.t()], Term.t()) :: {reading(), State.t()}
  def read(state, goal, values, condition) do
    {given, state} = Call.all_true(state, goal.requires, values, :requires)
    known = Term.all([condition, given])
    {value, raised, state} = State.apart(state, &body(&1, goal, values), known)
    {yes, state} = State.literal(state, true)
    {%{given: given, returns: Term.negate(raised), holds: Value.same(value, yes)}, state}
  end

  defp body(state, %{versions: {new, old}}, values) do
    {one, first, state} = State.apart(state, &version(&1, new, values))
    {two, second, state} = State.apart(state, &version(&1, old, values))
    same = Term.all([Term.equal(first, second), Term.any([first, Value.same(one, two)])])
    State.boolean(state, same)
  end

  defp body(state, %{function: nil} = goal, values),
    do: Call.read(state, goal.body, values, goal.clauses)

  defp body(state, goal, values) do
    {result, state} = Call.named(state, goal.function, values)

    if state.raised == true do
      {result, state}
    else
      {result, state} = Call.with_spec(state, goal.function, values, result)
      Call.read(state, goal.body, Enum.concat(values, [result]), goal.clauses)
    end
  end

  defp version(state, {{side, module, _, _} = function, clauses}, values),
    do: Call.read(%{state | side: side, module: module}, function, values, clauses)

  # A loop is followed by its equation. Any other function is read, so that nobody has to believe its `@spec`.
  defp version(state, {side, module, _, _} = function, values) do
    state = %{state | side: side, module: module}

    if Calls.recursive?(state.program, function),
      do: Call.named(state, function, values),
      else: Call.read(state, function, values)
  end

  @doc """
  The condition that these values can stand in for the variables. It can be false for some that can.

  In a law, a variable that is a function is one that is pure and always returns, so the value has to be such a function too.
  """
  @spec fits(State.t(), t(), [Value.t()]) :: {Term.t(), State.t()}
  def fits(state, %{function: nil, versions: nil} = goal, values) do
    {conditions, state} =
      goal.types
      |> Enum.zip(values)
      |> Enum.map_reduce(state, fn {type, value}, state ->
        Types.stands_for?(state, type, value)
      end)

    {Term.all(conditions), state}
  end

  def fits(state, goal, values), do: Call.fits(state, goal.types, values)
end
