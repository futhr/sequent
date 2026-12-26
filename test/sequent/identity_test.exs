defmodule Sequent.IdentityTest do
  use ExUnit.Case, async: true

  alias Sequent.Identity
  alias Sequent.Test.Versions

  defp key(program, side, module \\ Id, name, arity),
    do: Identity.of(program, {side, module, name, arity})

  defp indexed(old, new, aliases \\ %{}) do
    program = Versions.program("defmodule Id do\n#{old}\nend", "defmodule Id do\n#{new}\nend")
    :ok = Identity.index(program, aliases)
    program
  end

  test "without another version, a function is known by its name" do
    program = Versions.single("defmodule IdAlone do def f(x), do: x end")
    assert key(program, :new, IdAlone, :f, 1) == {:function, IdAlone, :f, 1}
  end

  test "layout and names of variables do not count" do
    program = indexed("def f(x), do: {x, 1}", "\n\ndef f(value) do\n  {value, 1}\nend")
    assert key(program, :old, :f, 1) == key(program, :new, :f, 1)
    refute Identity.edited?(program, {Id, :f, 1})
  end

  test "lines inside quoted code do not count, but other numbers do" do
    source = fn body -> "defmodule Quoted do\n  def run(x), do: #{body}\nend" end

    edited? = fn old, new ->
      Identity.edited?(Versions.program(source.(old), source.(new)), {Quoted, :run, 1})
    end

    refute edited?.("{:a, [line: 3], [x]}", "{:a, [line: 4], [x]}")
    refute edited?.(~s|{:a, [keep: {"a.ex", 3}], nil}|, ~s|{:a, [keep: {"a.ex", 4}], nil}|)
    assert edited?.("{:a, [line: 3], [x]}", "{:a, [line: 3, to: 1], [x]}")
    assert edited?.("{:a, [line: x], [x]}", "{:a, [line: 4], [x]}")
    assert edited?.("[{x, 1}, line: 3]", "[{x, 1}, line: 4]")
    assert edited?.("{x, [line: 3], 1}", "{x, [line: 4], 1}")
    assert edited?.("{:a, [size: 3], [x]}", "{:a, [size: 4], [x]}")
  end

  test "small differences count" do
    for {old, new} <- [
          {"{x, y}", "{y, x}"},
          {"{x, 1}", "{x, 1.0}"},
          {"{x, 0.0}", "{x, -0.0}"},
          {"<<x::binary, y::binary>>", "<<x::binary, y::bitstring>>"},
          {"<<x::16, y::8>>", "<<x::8, y::16>>"},
          {"<<x::16-little, y>>", "<<x::16, y>>"},
          {"x.name", "x.name()"},
          {"[x | y]", "[x, y]"},
          {"{x, {:variable, 0}, y}", "{x, x, y}"},
          {"x == y", "x === y"},
          {"&String.length(&1 <> x <> y)", "&String.length(&1 <> y <> x)"}
        ] do
      program = indexed("def f(x, y), do: #{old}", "def f(x, y), do: #{new}")
      assert key(program, :old, :f, 2) != key(program, :new, :f, 2), "#{old} and #{new}"
      assert Identity.edited?(program, {Id, :f, 2})
    end
  end

  test "a helper that was renamed or moved is recognised" do
    program =
      indexed(
        "def f(x), do: old_name(x)\ndefp old_name(x), do: {x, x}",
        "def f(x), do: new_name(x)\ndefp new_name(y), do: {y, y}"
      )

    assert key(program, :old, :old_name, 1) == key(program, :new, :new_name, 1)
    assert key(program, :old, :f, 1) == key(program, :new, :f, 1)
    # The text of `f` names another function, so `f` was edited, although it is the same function.
    assert Identity.edited?(program, {Id, :f, 1})
  end

  test "a change deep down reaches all callers" do
    chain = "def f(x), do: g(x)\ndef g(x), do: h(x)\n"
    program = indexed(chain <> "def h(x), do: {x, 1}", chain <> "def h(x), do: {x, 2}")

    for name <- [:f, :g, :h],
        do: assert(key(program, :old, name, 1) != key(program, :new, name, 1))

    refute Identity.edited?(program, {Id, :f, 1})
    assert Identity.edited?(program, {Id, :h, 1})
  end

  test "functions that call each other" do
    pair = fn a, b, last ->
      """
      def #{a}(0), do: #{last}
      def #{a}(n), do: #{b}(n - 1)
      def #{b}(0), do: :odd
      def #{b}(n), do: #{a}(n - 1)
      """
    end

    program = indexed(pair.(:p, :q, ":even"), pair.(:r, :s, ":even"))
    assert key(program, :old, :p, 1) == key(program, :new, :r, 1)
    assert key(program, :old, :q, 1) == key(program, :new, :s, 1)

    program = indexed(pair.(:p, :q, ":even"), pair.(:p, :q, ":EVEN"))
    assert key(program, :old, :p, 1) != key(program, :new, :p, 1)
    assert key(program, :old, :q, 1) != key(program, :new, :q, 1)
  end

  test "a large ring of functions is sorted in few steps" do
    ring = fn last ->
      for n <- 0..299,
          into: "",
          do: "def f#{n}(x), do: {f#{rem(n + 1, 300)}(x), #{if n == 299, do: last, else: n}}\n"
    end

    [old, new] = for last <- [299, ":changed"], do: "defmodule Id do\n#{ring.(last)}\nend"
    program = Versions.program(old, new)
    {_, before} = Process.info(self(), :reductions)
    :ok = Identity.index(program, %{})
    {_, now} = Process.info(self(), :reductions)

    assert key(program, :old, :f0, 1) != key(program, :new, :f0, 1)
    # Steps, because a clock would measure the other tests too. It takes about ten million.
    assert now - before < 100_000_000
  end

  test "changed defaults of a struct count for the code that builds one" do
    point =
      &"defmodule IdPoint do defstruct x: #{&1} end\ndefmodule Id do def f, do: %IdPoint{} end"

    program = Versions.program(point.(0), point.(1))
    :ok = Identity.index(program)
    assert key(program, :old, :f, 0) != key(program, :new, :f, 0)
    assert Identity.edited?(program, {Id, :f, 0})
  end

  test "a proved pair counts as one function" do
    old = "def f(x), do: g(x)\ndef g(x), do: x + 1"
    new = "def f(x), do: g(x)\ndef g(x), do: 1 + x"
    program = indexed(old, new)
    refute Identity.shared?(program, key(program, :new, :f, 1))

    program = indexed(old, new, %{{:new, Id, :g, 1} => {:old, Id, :g, 1}})
    assert key(program, :old, :f, 1) == key(program, :new, :f, 1)
    assert Identity.shared?(program, key(program, :new, :g, 1))
  end
end
