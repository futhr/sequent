defmodule Sequent.Modelled do
  @moduledoc """
  Functions for which a project has written a model, and whether the two agree.

  Some functions cannot be read: they are written in C, or they do something that Sequent does not know. `.sequent.exs` can name
  another function that says what such a one gives:

      [
        models: [
          {&Geo.distance/2, &GeoModel.distance/2}
        ]
      ]

  A proof then reads the model wherever the function is called, and its answer says so: it is `proved_if` the function behaves
  like its model. A model can do a part of the work and call the real function for the rest. There the call is an unknown, as it
  would be without a model. One that calls itself needs a `@spec`, as every other function that does.

  Nobody proves that a model is right. But it is tried: both run on the same random arguments, and one difference is enough to
  take back everything that leans on the model. Only pure functions are run. That a function has a model does not make it
  harmless.
  """

  alias Sequent.Answer
  alias Sequent.Kept
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Trial

  @typedoc "An entry of `.sequent.exs`."
  @type entry :: %{function: mfa(), model: mfa(), line: pos_integer()}

  @typedoc """
  What came of the comparison. `:not_run` has what stands in the way: something with an effect, or `nil` when no arguments
  could be made or the code is not there.
  """
  @type found ::
          {:differ, Answer.example()} | {:agree, pos_integer()} | {:not_run, term()}

  @doc "The entries by function, as `Sequent.Program.new/1` takes them."
  @spec by_function([entry()]) :: %{mfa() => mfa()}
  def by_function(entries), do: Map.new(entries, &{&1.function, &1.model})

  @doc "The first entry that names a function that does not exist, and that function."
  @spec missing(Program.t(), [entry()]) :: {entry(), mfa()} | nil
  def missing(program, entries) do
    Enum.find_value(entries, fn entry ->
      function = Enum.find([entry.function, entry.model], &(not public?(program, &1)))
      function && {entry, function}
    end)
  end

  # The compiled file says it without loading the module. A few modules are part of the VM and have none.
  defp public?(program, {module, name, arity}) do
    with binary when binary != nil <- Program.beam(program, module),
         {:ok, {_, [exports: exports]}} <- :beam_lib.chunks(binary, [:exports]) do
      {name, arity} in exports
    else
      _ -> function_exported?(module, name, arity)
    end
  end

  @doc """
  Runs each function and its model on the same arguments. The results are in the order of the entries.

  Options: `:runs`, how often; `:peer`, the `Sequent.Peer` in which that is done; and those of `Sequent.Engine.map/3`.
  """
  @spec compare(Program.t(), [entry()], keyword()) :: {:ok, [found()]} | {:error, term()}
  def compare(program, entries, opts) do
    pairs = for entry <- entries, do: {entry.function, entry.model}

    work = %{
      before: fn _ -> :ok end,
      known: & &1,
      ask: fn {function, model}, session ->
        {compare_one(program, id(function), id(model), opts), session}
      end
    }

    Kept.each(program, {{:modelled, opts[:runs]}, pairs}, opts, work)
  end

  defp id({module, name, arity}), do: {:new, module, name, arity}

  defp compare_one(program, function, model, opts) do
    case Enum.find([function, model], &(not Purity.pure?(program, &1))) do
      nil ->
        program
        |> signatures(function, model)
        |> Enum.map(&tried(program, &1, opts[:runs] || Trial.default_runs(), opts[:peer]))
        |> together()

      impure ->
        {:not_run, Purity.blame(program, impure)}
    end
  end

  # The arguments are those that the function takes. If it does not say which these are, the model may.
  defp signatures(program, {_, _, _, arity} = function, model) do
    any = {:type, 0, :term, []}

    case {Program.signatures(program, function), Program.signatures(program, model)} do
      {[_ | _] = own, _} -> for signature <- own, do: {:function, function, model, signature}
      {[], [_ | _] = its} -> for signature <- its, do: {:model, model, function, signature}
      {[], []} -> [{:function, function, model, {List.duplicate(any, arity), any, %{}}}]
    end
  end

  defp tried(program, {first, one, other, signature}, runs, peer) do
    with trial when trial != nil <- Trial.run(program, one, signature, runs, peer),
         %{outcomes: [_ | _]} = trial <- Trial.beside(program, trial, other, peer) do
      case Trial.example(program, trial, &Peer.differ?/1) do
        nil ->
          {:agree, length(trial.outcomes)}

        %{arguments: arguments, outcome: {a, b}} ->
          {real, modelled} = if first == :function, do: {a, b}, else: {b, a}
          {:differ, %{arguments: arguments, outcome: real, before: modelled}}
      end
    else
      _ -> {:not_run, nil}
    end
  end

  defp together(results) do
    Enum.find(results, &match?({:differ, _}, &1)) ||
      Enum.find(results, &match?({:not_run, _}, &1)) ||
      {:agree, Enum.sum(for {:agree, runs} <- results, do: runs)}
  end
end
