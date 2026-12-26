defmodule Sequent.Results.Shape do
  @moduledoc """
  A pattern for a value of which only a part is known, and what the patterns in a program do with it.

  `{:error, _}` is such a shape. Tuples, atoms, numbers and texts are written out. Of a list it is only known whether it is
  empty, and of a map whether it is a certain struct.
  """

  alias Sequent.Reader

  @type t :: Macro.t()
  @type fit :: :yes | :no | :maybe

  @unknown {:_, [], nil}
  @some_list [{:|, [], [@unknown, @unknown]}]

  @doc "A tuple with these elements."
  @spec tuple([t()]) :: t()
  def tuple([left, right]), do: {left, right}
  def tuple(shapes), do: {:{}, [], shapes}

  @doc "Some list that is not empty."
  @spec list() :: t()
  def list, do: @some_list

  @doc "Some map, or a struct when its name is given."
  @spec map([module()]) :: t()
  def map([]), do: {:%{}, [], []}
  def map([struct | _]), do: {:%, [], [struct, {:%{}, [], []}]}

  @doc "The elements of a tuple, or `nil` for anything else."
  @spec elements(Macro.t()) :: [Macro.t()] | nil
  def elements({:{}, _, elements}), do: elements
  def elements({left, right}), do: [left, right]
  def elements(_), do: nil

  @doc "Is nothing known about the value?"
  @spec unknown?(t()) :: boolean()
  def unknown?(shape), do: shape == @unknown

  @doc """
  Does a pattern, with its guard, take every value of a shape, or none?

      iex> [pattern, other] = for code <- ["{:error, _}", "{:ok, 1}"], do: Code.string_to_quoted!(code)
      iex> Sequent.Results.Shape.fits(pattern, {:error, :late})
      :yes
      iex> Sequent.Results.Shape.fits(pattern, :error)
      :no
      iex> Sequent.Results.Shape.fits(other, {:ok, {:_, [], nil}})
      :maybe
  """
  @spec fits(Macro.t(), t()) :: fit()
  def fits({:when, _, parts}, shape) do
    {guard, [pattern]} = List.pop_at(parts, -1)
    both(fits(pattern, shape), fn -> guard(guard, bound(pattern, shape)) end)
  end

  def fits({:=, _, [left, right]}, shape),
    do: both(fits(left, shape), fn -> fits(right, shape) end)

  def fits({:^, _, _}, _), do: :maybe

  def fits(pattern, shape) do
    case {kind(pattern), kind(shape)} do
      {:any, _} -> :yes
      {_, :any} -> :maybe
      {kind, kind} -> same_kind(kind, pattern, shape)
      _ -> :no
    end
  end

  defp both(:no, _), do: :no

  defp both(first, second) do
    case second.() do
      :no -> :no
      :yes -> first
      :maybe -> :maybe
    end
  end

  defp same_kind(kind, pattern, shape) when kind in [:atom, :number],
    do: if(pattern === shape, do: :yes, else: :no)

  defp same_kind(:tuple, pattern, shape) do
    {patterns, shapes} = {elements(pattern), elements(shape)}

    if length(patterns) == length(shapes) do
      patterns
      |> Enum.zip(shapes)
      |> Enum.reduce(:yes, fn {pattern, shape}, fit ->
        both(fit, fn -> fits(pattern, shape) end)
      end)
    else
      :no
    end
  end

  defp same_kind(:list, [], []), do: :yes
  defp same_kind(:list, pattern, shape) when pattern == [] or shape == [], do: :no

  defp same_kind(:list, [{:|, _, [head, tail]}], _),
    do: if(kind(head) == :any and kind(tail) == :any, do: :yes, else: :maybe)

  defp same_kind(:text, pattern, shape) when is_binary(pattern) and is_binary(shape),
    do: if(pattern == shape, do: :yes, else: :no)

  defp same_kind(:map, {:%{}, _, []}, _), do: :yes

  defp same_kind(:map, {:%, _, [name, {:%{}, _, pairs}]}, {:%, _, [struct, _]}) do
    cond do
      is_atom(name) and name != struct -> :no
      is_atom(name) and pairs == [] -> :yes
      true -> :maybe
    end
  end

  defp same_kind(_, _, _), do: :maybe

  defp kind(term) when is_atom(term), do: :atom
  defp kind(term) when is_number(term), do: :number
  defp kind(term) when is_binary(term), do: :text
  defp kind(term) when is_list(term), do: :list
  defp kind({_, _}), do: :tuple
  defp kind({:{}, _, _}), do: :tuple
  defp kind({name, _, _}) when name in [:%{}, :%], do: :map
  defp kind({:<<>>, _, _}), do: :text
  defp kind({name, _, scope}) when is_atom(name) and is_atom(scope), do: :any
  defp kind({sign, _, [number]}) when sign in [:-, :+] and is_number(number), do: :signed
  defp kind(_), do: :other

  # -- Guards ------------------------------------------------------------------------------------

  @tests %{
    is_atom: :atom,
    is_number: :number,
    is_binary: :text,
    is_bitstring: :text,
    is_list: :list,
    is_tuple: :tuple,
    is_map: :map
  }

  defp guard({:when, _, [left, right]}, env), do: left |> guard(env) |> or_else(right, env)
  defp guard(literal, _) when is_boolean(literal), do: if(literal, do: :yes, else: :no)

  defp guard({{:., _, [:erlang, name]}, _, arguments}, env) do
    case {name, arguments} do
      {name, [left, right]} when name in [:orelse, :or] ->
        left |> guard(env) |> or_else(right, env)

      {name, [left, right]} when name in [:andalso, :and] ->
        both(guard(left, env), fn -> guard(right, env) end)

      {:not, [test]} ->
        opposite(guard(test, env))

      {name, [left, right]} when name in [:"=:=", :==] ->
        equal(known(left, env), known(right, env))

      {name, [left, right]} when name in [:"=/=", :"/="] ->
        opposite(equal(known(left, env), known(right, env)))

      {name, [term]} when is_map_key(@tests, name) ->
        tested(kind(known(term, env)), @tests[name])

      _ ->
        :maybe
    end
  end

  defp guard(_, _), do: :maybe

  defp or_else(:yes, _, _), do: :yes
  defp or_else(:no, right, env), do: guard(right, env)

  defp or_else(:maybe, right, env),
    do: if(guard(right, env) == :yes, do: :yes, else: :maybe)

  defp opposite(:yes), do: :no
  defp opposite(:no), do: :yes
  defp opposite(:maybe), do: :maybe

  defp equal(left, right) do
    cond do
      fits(left, right) == :no or fits(right, left) == :no -> :no
      literal?(left) and literal?(right) -> :yes
      true -> :maybe
    end
  end

  defp literal?(term), do: is_atom(term) or is_number(term) or is_binary(term) or term == []

  defp tested(kind, kind), do: :yes
  defp tested(kind, _) when kind in [:any, :other, :signed], do: :maybe
  defp tested(_, _), do: :no

  defp known({name, _, scope} = variable, env) when is_atom(name) and is_atom(scope),
    do: Map.get(env, Reader.variable(variable), @unknown)

  defp known(term, _), do: if(literal?(term), do: term, else: @unknown)

  # The shapes of the variables in a pattern.
  defp bound({:=, _, [left, right]}, shape),
    do: Map.merge(bound(left, shape), bound(right, shape))

  defp bound({name, _, scope} = variable, shape) when is_atom(name) and is_atom(scope),
    do: %{Reader.variable(variable) => shape}

  defp bound(pattern, shape) do
    case {elements(pattern), elements(shape)} do
      {patterns, shapes} when is_list(patterns) and is_list(shapes) ->
        for {pattern, shape} <- Enum.zip(patterns, shapes), reduce: %{} do
          env -> Map.merge(env, bound(pattern, shape))
        end

      _ ->
        %{}
    end
  end

  # -- Both together -----------------------------------------------------------------------------

  @doc """
  What is known about a value of some shape after a pattern took it.

      iex> pattern = Code.string_to_quoted!("{:error, reason}")
      iex> Sequent.Results.Shape.meet(pattern, {:_, [], nil})
      {:error, {:_, [], nil}}
      iex> Sequent.Results.Shape.meet(pattern, {:error, :late})
      {:error, :late}
  """
  @spec meet(Macro.t(), t()) :: t()
  def meet({:when, _, [pattern | _]}, shape), do: meet(pattern, shape)
  def meet({:=, _, [left, right]}, shape), do: meet(right, meet(left, shape))

  def meet(pattern, shape) do
    case {elements(pattern), elements(shape)} do
      {nil, _} ->
        if unknown?(shape), do: plain(pattern), else: shape

      {patterns, shapes} ->
        shapes = shapes || List.duplicate(@unknown, length(patterns))
        patterns |> Enum.zip(shapes) |> Enum.map(fn {p, s} -> meet(p, s) end) |> tuple()
    end
  end

  defp plain([]), do: []
  defp plain(pattern) when is_list(pattern), do: @some_list
  defp plain({:%{}, _, _}), do: map([])
  defp plain({:%, _, [name, _]}), do: map(if is_atom(name), do: [name], else: [])
  defp plain(pattern), do: if(literal?(pattern), do: pattern, else: @unknown)

  @doc "Is this a clause that takes everything, and does not look at what it took?"
  @spec catches_all?(Macro.t(), Macro.t()) :: boolean()
  def catches_all?({name, _, scope} = variable, body) when is_atom(name) and is_atom(scope) do
    name == :_ or not used?(Reader.variable(variable), body)
  end

  def catches_all?(_, _), do: false

  defp used?(variable, code) do
    {_, used?} =
      Macro.prewalk(code, false, fn
        {name, _, scope} = node, used? when is_atom(name) and is_atom(scope) ->
          {node, used? or Reader.variable(node) == variable}

        node, used? ->
          {node, used?}
      end)

    used?
  end
end
