defmodule Sequent.Primitives.ListsTest do
  use ExUnit.Case, async: true

  alias Sequent.Primitives
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.Concrete
  alias Sequent.Value

  @moduletag :soundness

  # The limits are those of a small integer on machines with 32 and with 64 bits.
  @small [134_217_727, 134_217_728, 576_460_752_303_423_487, 576_460_752_303_423_488]
  @positions [1, 2, 3, 0, -1, 18_446_744_073_709_551_616, -18_446_744_073_709_551_616] ++
               [1.0, 2.5, :a, nil, "", {}, [], [1], %{}] ++ @small
  @keys [1, 1.0, :k, {}, []]
  @lists [
    [],
    [{1}],
    [{:k, 1}, {1, :k}],
    [:k],
    [{}],
    [{:k} | {:k}],
    [{:k, 1} | :end],
    [:x | :end],
    :none,
    {},
    %{}
  ]

  test "SQ03-R55 a search by key says what the VM does for every position" do
    for name <- [:keyfind, :keymember], key <- @keys, position <- @positions, list <- @lists do
      arguments = [key, position, list]

      real =
        try do
          {:ok, apply(:lists, name, arguments)}
        rescue
          ArgumentError -> :raise
        end

      for known <- [[], [1], [1, 2], [0, 1, 2]] do
        {values, state} = values(arguments, known)
        {result, state} = Primitives.call(state, {:lists, name, 3}, values)
        assert {name, arguments, []} == {name, arguments, Concrete.wrong(state, result, real)}
      end
    end
  end

  test "SQ03-R55 a wrong position is an error before anything is known about the list" do
    for position <- [0, -1, 1.0, :a, nil, "", [], {}] do
      assert_raise ArgumentError, fn -> apply(:lists, :keyfind, [1, position, []]) end
      assert keyfind(position).raised == true
    end

    for position <- [1, 2, 134_217_727] do
      assert apply(:lists, :keyfind, [1, position, []]) == false
      assert keyfind(position).raised == false
    end

    # Whether these are accepted depends on the machine.
    for position <- [134_217_728, 18_446_744_073_709_551_616],
        do: refute(is_boolean(keyfind(position).raised))
  end

  defp keyfind(position) do
    {[position, list], state} =
      Enum.map_reduce([position, []], State.new(Program.new()), &State.literal(&2, &1))

    {key, state} = State.fresh(state, :V)
    {_, state} = Primitives.call(state, {:lists, :keyfind, 3}, [Value.new(key), position, list])
    state
  end

  defp values(arguments, known) do
    arguments
    |> Enum.with_index()
    |> Enum.map_reduce(State.new(Program.new(), repeatable: true), fn {argument, at}, state ->
      if at in known, do: State.literal(state, argument), else: Concrete.hidden(state, argument)
    end)
  end
end
