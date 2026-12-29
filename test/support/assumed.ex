defmodule Sequent.Test.Assumed do
  @moduledoc """
  Says whether an answer took something for granted that is wrong for the very call that breaks it.

  `{:returns, function, position}` says that a call gives a value: it ends, and it does not raise. That a claim fails for some arguments
  says nothing about this. So the function has to be seen raising, for these arguments and with something that it has to accept:

    * the call that breaks the claim is made once more, and each call of the function in it is watched. What became of the failure does
      not matter, because a `rescue` can turn it into any value;
    * the function gets the same arguments itself. The call that breaks the claim can end before it gets to the function, and the proof
      takes for granted that it returns there too.

  A function of the library is only looked for in the first way. There the name in the answer is not always the one that runs: `in` and
  `for` have functions of their own, and some calls of `:erlang` are instructions, which leave no trace but the error itself.

  Whether the function raises for other arguments is not looked at. That would excuse a proof that is wrong for another reason.
  """

  alias Sequent.Contract
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Twin
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @typedoc "A call: the function, and its arguments."
  @type call :: {module(), atom(), [term()]}

  # One of many calls of the same function is enough.
  @most 100

  # What the compiler writes for `in`, and for a `for` that is read as a call.
  @runs_as %{
    {Enum, :member?, 2} => [{Enum, :__in__, 2}],
    {Enum, :map, 2} => [{Enum, :reduce, 3}],
    {Enum, :flat_map, 2} => [{Enum, :reduce, 3}]
  }

  @doc """
  Does some call of `function` raise while `call` runs, although it had to return?

  `call` is what breaks the claim. It runs in the peer. If it runs in the twin of a module, functions of that module are watched there.
  """
  @spec raises?(Program.t(), Peer.t(), term(), call()) :: boolean()
  def raises?(program, peer, {module, name, arity} = function, {runs_in, _, arguments} = call)
      when is_atom(module) and is_atom(name) and is_integer(arity) do
    if Program.own?(program, module) do
      watched = if Twin.of(program, module) == runs_in, do: runs_in, else: module
      watch = &watch_in(peer, &1, [{watched, name, arity}])
      accepted? = &accepted?(program, peer, function, &1)

      Enum.any?(watch.(call), accepted?) or
        (length(arguments) == arity and accepted?.(arguments) and
           watch.({watched, name, arguments}) != [])
    else
      watch_in(peer, call, [function | Map.get(@runs_as, function, [])]) != []
    end
  end

  # Anything else, such as a function that was passed in, is not looked for. So it excuses nothing.
  def raises?(_, _, _, _), do: false

  defp watch_in(peer, call, functions),
    do: Peer.call(peer, {__MODULE__, :watch, [call, functions]}, [])

  # A function returns for what its `@spec` and its `@requires` allow.
  defp accepted?(program, peer, {module, name, arity}, arguments) do
    function = {:new, module, name, arity}
    fits?(program, function, arguments) and allowed?(program, peer, function, arguments)
  end

  defp fits?(program, {side, module, _, _} = function, arguments) do
    program
    |> Program.signatures(function)
    |> Enum.any?(fn {types, _, bounds} ->
      scope = Form.scope(side, module, bounds)

      arguments
      |> Enum.zip(types)
      |> Enum.all?(fn {value, type} -> Member.of?(program, value, {type, scope}) == true end)
    end)
  end

  defp allowed?(program, peer, {_, module, _, _} = function, arguments) do
    conditions =
      for %{function: {_, _, name, _}} <- Contract.of(program, function, :requires), do: name

    twin = Twin.of(program, module)

    conditions == [] or
      (twin != nil and
         Enum.all?(conditions, fn name ->
           Peer.run(peer, [{{twin, name, length(arguments)}, [arguments]}]) == [
             [{:returned, true}]
           ]
         end))
  end

  # -- In the second VM --------------------------------------------------------------------------

  @doc false
  @spec watch(call(), [mfa(), ...]) :: [[term()]]
  def watch({module, name, arguments}, functions) do
    collector = spawn_link(fn -> collect([], []) end)

    for {watched, _, _} = function <- functions do
      {:module, _} = Code.ensure_loaded(watched)
      :erlang.trace_pattern(function, [{:_, [], [{:exception_trace}]}], [:local])
    end

    Runner.run(fn ->
      :erlang.trace(self(), true, [:call, {:tracer, collector}])

      try do
        apply(module, name, arguments)
      catch
        :error, _ -> send(collector, {:instruction, instruction(__STACKTRACE__, functions)})
      end
    end)

    for function <- functions, do: :erlang.trace_pattern(function, false, [:local])
    all = :erlang.trace_delivered(:all)

    receive do
      {:trace_delivered, :all, ^all} -> send(collector, {:done, self()})
    end

    receive do
      {^collector, raised} -> raised
    end
  end

  # An instruction that failed is on top of the stack, with its arguments.
  defp instruction([{:erlang, name, arguments, _} | _], functions) when is_list(arguments),
    do: if({:erlang, name, length(arguments)} in functions, do: [arguments], else: [])

  defp instruction(_, _), do: []

  # What was called last is over first.
  defp collect(open, raised) do
    receive do
      {:trace, _, :call, {_, _, arguments}} ->
        collect([arguments | open], raised)

      {:trace, _, :return_from, _, _} ->
        collect(tl(open), raised)

      {:trace, _, :exception_from, _, _} ->
        collect(tl(open), Enum.take([hd(open) | raised], @most))

      {:instruction, arguments} ->
        collect(open, arguments ++ raised)

      {:done, from} ->
        send(from, {self(), raised})
    end
  end
end
