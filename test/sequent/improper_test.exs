defmodule Sequent.ImproperTest do
  @moduledoc """
  Types of lists that may end in something other than `[]`: `iodata()`, `iolist()` and `maybe_improper_list(a, b)`. Whoever forgets that
  end writes a function that fails for `["a" | "b"]`.
  """
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @moduletag :soundness

  @code """
  defmodule Sequent.Test.Improper do
    @spec true_size(iodata()) :: non_neg_integer()
    def true_size(text) when is_binary(text), do: byte_size(text)
    def true_size([]), do: 0
    def true_size([part | rest]) when is_integer(part), do: 1 + true_size(rest)
    def true_size([part | rest]), do: true_size(part) + true_size(rest)

    @spec true_heading(String.t()) :: iodata()
    def true_heading(title), do: ["<h1>", title, "</h1>"]
    @spec true_page([String.t()]) :: iodata()
    def true_page(titles), do: Enum.map(titles, &true_heading/1)
    @spec true_joined([String.t()]) :: iolist()
    def true_joined([]), do: []
    def true_joined([title | rest]), do: [true_joined(rest), "<h1>" | title]
    @spec true_wrapped(iodata()) :: iodata()
    def true_wrapped(text), do: ["(", text, ?)]
    @spec true_added(iolist(), iodata()) :: iolist()
    def true_added(text, more), do: [text | [more]]
    @spec true_kept(iolist()) :: maybe_improper_list()
    def true_kept(text), do: text
    @spec true_end(maybe_improper_list(integer(), atom()) | atom()) :: atom()
    def true_end([]), do: nil
    def true_end([n | rest]) when is_integer(n), do: true_end(rest)
    def true_end(name) when is_atom(name), do: name
    @spec true_first(nonempty_maybe_improper_list(integer(), atom())) :: integer()
    def true_first([n | _]), do: n
    @spec true_some(nonempty_improper_list(integer(), :end)) :: integer()
    def true_some(list), do: hd(list)

    @spec bad_length(iodata()) :: non_neg_integer()
    def bad_length(text) when is_binary(text), do: byte_size(text)
    def bad_length(list), do: length(list)
    @spec bad_parts(iolist()) :: [term()]
    def bad_parts(list), do: Enum.map(list, & &1)
    @spec bad_flat(iodata()) :: String.t()
    def bad_flat(text) when is_binary(text), do: text
    def bad_flat([]), do: ""
    def bad_flat([part | rest]) when is_binary(part), do: part <> bad_flat(rest)
    @spec bad_end(maybe_improper_list(integer(), atom())) :: :ok
    def bad_end([]), do: :ok
    def bad_end([_ | rest]), do: bad_end(rest)

    @spec wrong_heading(String.t()) :: iodata()
    def wrong_heading(title), do: ["<h1>", title | :end]
    @spec wrong_byte(non_neg_integer()) :: iodata()
    def wrong_byte(n), do: ["a", n]
    @spec wrong_nested([atom()]) :: iodata()
    def wrong_nested(names), do: ["<", names, ">"]
    @spec wrong_list(iodata()) :: iolist()
    def wrong_list(text), do: text
    @spec wrong_proper(maybe_improper_list(integer(), atom())) :: [integer()]
    def wrong_proper(list), do: list
    @spec wrong_some(integer()) :: nonempty_maybe_improper_list(integer(), atom())
    def wrong_some(n), do: if(n > 5, do: [n | :end], else: [])
  end
  """

  @tag :engine
  test "what is true is proved, and whoever forgets the end is refuted" do
    Code.put_compiler_option(:debug_info, true)
    [{module, beam}] = Code.compile_string(@code)
    program = Program.new(new: [beam], own: [module])

    for runs <- [0, 400] do
      {:ok, answers} = Sweep.run(program, Sweep.functions(program, [module]), runs: runs)

      found =
        for %{claim: {claim, {_, name, _}}} = a <- answers, do: {{claim, "#{name}"}, a.verdict}

      of = fn claim, start ->
        for {{^claim, ^start <> _ = name}, verdict} <- found, do: {name, verdict}
      end

      assert for(
               {name, verdict} <- of.(:never_raises, "true_") ++ of.(:keeps_spec, "true_"),
               verdict != :proved,
               do: {name, verdict}
             ) == []

      wrong = of.(:never_raises, "bad_") ++ of.(:keeps_spec, "wrong_")
      assert length(wrong) == 10
      assert for({_, :proved} = answer <- wrong, do: answer) == []

      if runs > 0,
        do: assert(for({_, verdict} = answer when verdict != :refuted <- wrong, do: answer) == [])
    end
  end

  @values [
            "",
            "a",
            [],
            ["a" | "b"],
            [1 | "b"],
            [256],
            [[["a"] | "x"], 0],
            [:a],
            ["a" | :b],
            [1, 2],
            [1 | :b],
            [[] | []]
          ] ++
            [
              [1, :b],
              :b,
              nil,
              <<1::3>>,
              [<<1::3>>],
              [1 | <<1::3>>],
              [-1],
              [["a", ["b" | :c]]],
              [1 | []]
            ]

  test "the VM and the type agree about which values are iodata" do
    program = Program.new()
    takes? = fn value -> match?({:ok, _}, outcome(fn -> :erlang.iolist_to_binary(value) end)) end

    for value <- @values do
      # The name is answered by the VM. What the name stands for is read part by part.
      for {name, right} <- [iodata: takes?.(value), iolist: is_list(value) and takes?.(value)] do
        type = {{:type, 0, name, []}, Form.scope(:new, String)}
        assert {value, Member.of?(program, value, type)} == {value, right}

        assert {value, Member.of?(program, value, {:form, Form.of(program, type)})} ==
                 {value, right}
      end
    end
  end

  test "values that are made up fit, and some of them do not end in []" do
    program = Program.new()
    integer = {:type, 0, :integer, []}
    atom = {:type, 0, :atom, []}

    for {name, arguments} <- [
          iodata: [],
          iolist: [],
          maybe_improper_list: [],
          maybe_improper_list: [integer, atom],
          nonempty_maybe_improper_list: [],
          nonempty_maybe_improper_list: [integer, atom],
          nonempty_improper_list: [integer, atom]
        ] do
      type = {{:type, 0, name, arguments}, Form.scope(:new, String)}
      {:ok, rows} = Generate.values(program, [type], seed: 1, count: 300)
      values = List.flatten(for [value] <- rows, do: {value})
      assert for({value} <- values, Member.of?(program, value, type) != true, do: value) == []
      assert Enum.count(values, fn {value} -> is_list(value) and List.improper?(value) end) > 20
    end
  end

  defp outcome(fun) do
    {:ok, fun.()}
  rescue
    ArgumentError -> :error
  end
end
