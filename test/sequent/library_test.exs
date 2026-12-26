defmodule Sequent.LibraryTest do
  use ExUnit.Case, async: true

  alias Sequent.Calls
  alias Sequent.Library
  alias Sequent.Program

  doctest Library

  # Reaching one of these means that a result depends on more than the arguments.
  @state [
           {:erlang, :localtime},
           {:erlang, :binary_to_existing_atom},
           {:erlang, :list_to_existing_atom},
           {:erlang, :send},
           {:erlang, :spawn}
         ] ++
           for(name <- [:system_time, :getenv], do: {:os, name}) ++
           [{:application, :get_env}, {:application, :set_env}, {:elixir_config, :put}]
  @state_modules [:rand, :file, :filelib, :init, :persistent_term, :ets, :gen]

  # These run only on the way to an error message or a warning.
  @messages [
    {:elixir_errors, :emit_diagnostic},
    {:elixir_config, :warn},
    {IO, :warn},
    {IO, :warn_once},
    {Kernel, :inspect},
    {Inspect, :inspect},
    {Inspect.Algebra, :to_doc}
  ]

  test "the exceptions are exactly the functions that reach outside state" do
    program = Program.new()

    for {module, exceptions} <- Library.elixir_modules() do
      found =
        for {name, arity} <- Program.exports(program, :new, module),
            not String.starts_with?("#{name}", "MACRO-"),
            reaches_state?(program, [{module, name, arity}], MapSet.new()),
            do: {name, arity}

      # The list is about all supported versions, and the older ones do not have every function.
      exceptions = Enum.filter(exceptions, &(&1 in Program.exports(program, :new, module)))
      assert Enum.sort(found) == Enum.sort(exceptions), "#{inspect(module)}: #{inspect(found)}"
    end
  end

  test "what is not listed is not called pure" do
    for {module, name, arity} <- [
          {:erlang, :self, 0},
          {:erlang, :get, 1},
          {:erlang, :monotonic_time, 0},
          {:erlang, :binary_to_term, 1},
          {:erlang, :apply, 3},
          {:ets, :lookup, 2},
          {Process, :get, 1},
          {Stream, :timer, 1},
          {Nothing, :here, 0}
        ] do
      assert Library.purity({module, name, arity}) == :unlisted
    end
  end

  defp reaches_state?(_, [], _), do: false

  defp reaches_state?(program, [{module, name, arity} = function | rest], seen) do
    cond do
      MapSet.member?(seen, function) or message?(function) ->
        reaches_state?(program, rest, seen)

      {module, name} in @state or module in @state_modules ->
        true

      true ->
        reaches_state?(
          program,
          next(program, module, name, arity) ++ rest,
          MapSet.put(seen, function)
        )
    end
  end

  defp next(program, module, name, arity) do
    program |> Calls.of({:new, module, name, arity}) |> List.wrap() |> Enum.filter(&is_tuple/1)
  end

  defp message?({String.Chars, name, _}), do: name in [:impl_for!, :to_string]
  defp message?({_, name, _}) when name in [:exception, :message, :blame], do: true
  defp message?({module, name, _}), do: {module, name} in @messages
end
