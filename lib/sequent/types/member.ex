defmodule Sequent.Types.Member do
  @moduledoc """
  Checks whether a real Elixir value has a declared type.

  This is used on what a function returned when it was run. `:unknown` means that a part of the type is not
  understood, and that the rest does not decide it. Of a function only the number of arguments is looked at. It would have to be
  called to know more, and one call can only show that it is wrong.
  """

  alias Sequent.Program
  alias Sequent.Types.Form

  @type answer :: true | false | :unknown

  @doc """
  Does the value have the type?

      iex> program = Sequent.Program.new()
      iex> [{[_], result, bounds}] = Sequent.Program.signatures(program, {:new, Integer, :parse, 2}) |> Enum.map(fn {[a, _], r, b} -> {[a], r, b} end)
      iex> type = {result, Sequent.Types.Form.scope(:new, Integer, bounds)}
      iex> {Sequent.Types.Member.of?(program, {12, "ab"}, type), Sequent.Types.Member.of?(program, nil, type)}
      {true, false}
  """
  @spec of?(Program.t(), term(), Form.typed()) :: answer()
  # The VM knows these, and it does not take each list apart in two ways.
  def of?(_, value, {{:type, _, :iodata, []}, _}), do: iodata?(value)
  def of?(_, value, {{:type, _, :iolist, []}, _}), do: is_list(value) and iodata?(value)

  def of?(program, value, type) do
    case Form.of(program, type) do
      {:union, types} ->
        any(types, &of?(program, value, &1))

      {:partly, _, wider, narrower} ->
        between(of?(program, value, wider), of?(program, value, narrower))

      {:list, element, nonempty?} ->
        list(program, value, element, nonempty?)

      {:cell, head, tail} ->
        cell(program, value, {head, tail})

      {:tuple, types} ->
        tuple(program, value, types)

      {:map, named, others} ->
        map(program, value, named, others)

      form ->
        simple(form, value)
    end
  end

  defp iodata?(value) do
    is_integer(:erlang.iolist_size(value))
  rescue
    ArgumentError -> false
  end

  defp cell(program, [first | rest], {head, tail}),
    do: all([{first, head}, {rest, tail}], fn {value, type} -> of?(program, value, type) end)

  defp cell(_, _, _), do: false

  defp between(false, _), do: false
  defp between(_, true), do: true
  defp between(_, _), do: :unknown

  defp any(items, fun) do
    Enum.reduce_while(items, false, fn item, answer ->
      case fun.(item) do
        true -> {:halt, true}
        false -> {:cont, answer}
        :unknown -> {:cont, :unknown}
      end
    end)
  end

  defp all(items, fun) do
    Enum.reduce_while(items, true, fn item, answer ->
      case fun.(item) do
        false -> {:halt, false}
        true -> {:cont, answer}
        :unknown -> {:cont, :unknown}
      end
    end)
  end

  defp list(_, [], _, nonempty?), do: not nonempty?

  defp list(program, value, element, _) when is_list(value) do
    if List.improper?(value), do: false, else: all(value, &of?(program, &1, element))
  end

  defp list(_, _, _, _), do: false

  defp tuple(program, value, types) when tuple_size(value) == length(types) do
    value
    |> Tuple.to_list()
    |> Enum.zip(types)
    |> all(fn {value, type} -> of?(program, value, type) end)
  end

  defp tuple(_, _, _), do: false

  defp map(program, value, named, others) when is_map(value) do
    # A list, because a value can be a struct, and those cannot be walked.
    rest = value |> Map.drop(Enum.map(named, &elem(&1, 0))) |> Map.to_list()

    fields =
      all(named, fn {key, type, need} ->
        case value do
          %{^key => field} -> of?(program, field, type)
          _ -> need == :optional
        end
      end)

    # Without a type for other keys, any other keys are allowed.
    more =
      if others == [],
        do: true,
        else: all(rest, fn {key, field} -> any(others, &pair(program, {key, field}, &1)) end)

    all([fields, more], & &1)
  end

  defp map(_, _, _, _), do: false

  defp pair(program, {key, field}, {key_type, type}) do
    all([{key, key_type}, {field, type}], fn {value, type} -> of?(program, value, type) end)
  end

  defp simple(:any, _), do: true
  defp simple(:none, _), do: false
  defp simple({:literal, literal}, value), do: value === literal

  defp simple({:integer, low, high}, value),
    do: is_integer(value) and (low == nil or value >= low) and (high == nil or value <= high)

  defp simple(:atom, value), do: is_atom(value)
  defp simple(:float, value), do: is_float(value)
  defp simple(:pid, value), do: is_pid(value)
  defp simple(:reference, value), do: is_reference(value)
  defp simple(:port, value), do: is_port(value)
  defp simple(:tuple, value), do: is_tuple(value)
  defp simple(:map, value), do: is_map(value)
  defp simple(:struct, value), do: is_struct(value)
  defp simple({:function, nil, _}, value), do: is_function(value)
  defp simple({:function, types, _}, value), do: is_function(value, length(types))

  defp simple({:bits, base, unit}, value) when is_bitstring(value) do
    more = bit_size(value) - base
    if unit == 0, do: more == 0, else: more >= 0 and rem(more, unit) == 0
  end

  defp simple({:bits, _, _}, _), do: false
end
