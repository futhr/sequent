defmodule Sequent.ContractTest do
  use ExUnit.Case, async: true

  alias Sequent.Contract
  alias Sequent.Program
  alias Sequent.Test.Versions

  @code """
    @spec pick([pos_integer()], integer()) :: [pos_integer()]
    def pick(sizes, limit)
    def pick([], _), do: []
    def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit - size)]
    def pick([_ | rest], limit), do: pick(rest, limit)

    CONTRACT_HALF
    @spec half(integer()) :: integer()
    def half(_n = m) when m > 10, do: helper(m)
    def half(m), do: m

    defp helper(n), do: div(n, 2)
  """

  @laws """
    law half_is_smaller(n :: pos_integer(), _other :: [pick_t()]), requires: n > 1 and sorted?([1, n]) do
      small = helper(n)
      implies(n > 0, small < n)
    end

    law nothing_to_say, uses: [:half_is_smaller] do
      true
    end

    defghost sorted?([a, b | rest]) when a <= b, do: sorted?([b | rest])
    defghost sorted?(list), do: match?([_], list) or list == []

    @type pick_t :: atom()
  """

  # The digest covers the machine code, and leaves out lines and debug information.
  defp digest(use, before_pick, before_half, laws) do
    code = String.replace(@code, "CONTRACT_HALF", before_half)
    source = "defmodule ContractExample do\n#{use}\n#{before_pick}\n#{code}\n#{laws}\nend"

    {[beam], messages} = Versions.compile_with_messages(source)
    {:ok, {module, digest}} = :beam_lib.md5(beam)

    %{
      digest: digest,
      messages: messages,
      module: module,
      program: Program.new(new: [beam], own: [module])
    }
  end

  defp failure(source) do
    ExUnit.CaptureIO.with_io(:stderr, fn ->
      try do
        Code.compile_string(source, "wrong.ex")
        :compiled
      rescue
        error in CompileError -> {error.line, error.description}
      end
    end)
    |> elem(0)
  end

  # Modules have one name, so these compile one after the other.
  setup_all do
    plain = digest("", "", "", "@type pick_t :: atom()")

    with_at =
      digest(
        "use Sequent",
        "@requires limit >= 0\n@requires is_list(sizes)\n@ensures Enum.sum(result) <= limit",
        "@ensures implies(m > 10, result < m)\n@trusted \"by hand\"",
        @laws
      )

    without_at =
      digest(
        "use Sequent, at: false, check: :contracts",
        "requires limit >= 0\nrequires is_list(sizes)\nensures Enum.sum(result) <= limit",
        "ensures implies(m > 10, result < m)\ntrusted \"by hand\"",
        @laws
      )

    %{plain: plain, with_at: with_at, without_at: without_at}
  end

  test "contracts, laws and ghosts leave the machine code as it is", context do
    assert context.with_at.digest == context.plain.digest
    assert context.without_at.digest == context.plain.digest
    # Tests that run at the same time write to the same place.
    refute context.with_at.messages =~ "ContractExample"
    refute context.without_at.messages =~ "ContractExample"
  end

  test "what was written is found again", context do
    for %{program: program, module: module} <- [context.with_at, context.without_at] do
      found =
        for c <- Contract.all(program, module), do: {c.kind, c.name, c.arity, c.index, c.line}

      assert [
               {:requires, :pick, 2, 0, 3},
               {:requires, :pick, 2, 1, 4},
               {:ensures, :pick, 2, 0, 5},
               {:ensures, :half, 1, 0, _},
               {:trusted, :half, 1, 0, _},
               {:law, :half_is_smaller, 2, 0, _},
               {:law_requires, :half_is_smaller, 2, 0, _},
               {:law, :nothing_to_say, 0, 0, _},
               {:law_uses, :nothing_to_say, 0, 0, _}
             ] = found

      assert [%{index: 0}, %{index: 1}] =
               Contract.of(program, {:new, module, :pick, 2}, :requires)

      assert Contract.of(program, {:new, module, :pick, 3}, :requires) == []
    end

    assert Contract.options(context.with_at.program, ContractExample) == []
    assert Contract.options(context.without_at.program, ContractExample) == [check: :contracts]
    assert Contract.options(context.plain.program, ContractExample) == nil
  end

  test "what was written is not a function of the module", %{with_at: with_at} do
    names = Program.functions(with_at.program, :new, with_at.module)
    assert Enum.sort(names) == [half: 1, helper: 1, pick: 2, sorted?: 1]
  end

  test "a mistake is an error at its own line" do
    module = fn body -> "defmodule Wrong do\nuse Sequent\n#{body}\nend" end
    spec = "@spec f(integer(), integer()) :: integer()\n"

    for {body, line, part} <- [
          {"@requires a > 0", 3, "no function after this @requires"},
          {"@requires a > 0\ndef f(a), do: a", 3,
           "f/1 has a @requires, so it also needs a @spec"},
          {"@requires b > 0\n#{spec}def f(0, _), do: 0\ndef f(a, _), do: a", 3,
           "argument 2 of f/2 has no single name"},
          {"@requires Enum.all?([1], fn n -> n > b end)\n#{spec}def f(0, _), do: 0\ndef f(a, _), do: a",
           3, "argument 2 of f/2 has no single name"},
          {"@requires a > 0\n#{spec}def f(a, 0), do: a\ndef f(b, a), do: a + b", 3,
           "argument 1 of f/2 has no single name"},
          {"@ensures result > 0\n#{spec}def f(result, b), do: result + b", 3,
           "an argument called `result`"},
          {"\n@trusted true\n#{spec}def f(a, b), do: a + b", 4, "@trusted needs a reason"},
          {"law one(x), do: x", 3, "each argument of a law needs a name and a type"},
          {"law one(x :: atom()), do: x == x\nlaw one(y :: atom()), do: y == y", 4,
           "two laws with the name one/1"},
          {"law one(x :: atom()), require: true, do: x == x", 3,
           "knows only the options :requires, :uses and :tactics"}
        ] do
      assert {^line, description} = failure(module.(body))
      assert description =~ part
    end

    assert {1, "use Sequent does not know the option :chek" <> _} =
             failure("defmodule Wrong do use Sequent, chek: :contracts\nend")
  end

  # A head is asked for only when the contract needs it.
  test "an argument without a name is fine when no contract mentions it" do
    Code.put_compiler_option(:debug_info, true)

    [{module, beam}] =
      Code.compile_string("""
      defmodule Unnamed do
        use Sequent

        @ensures result >= 0
        @spec count([term()]) :: integer()
        def count([]), do: 0
        def count([_ | rest]), do: 1 + count(rest)

        @requires Enum.all?([1, 2], fn n -> n < limit end)
        @ensures (case result do
                    kept -> length(kept) <= limit
                  end)
        @spec first([term()], integer()) :: [term()]
        def first([], _), do: []
        def first([item | _], limit) when limit > 0, do: [item]
      end
      """)

    :code.delete(module)
    :code.purge(module)
    contracts = Contract.all(Program.new(new: [beam], own: [module]), module)

    assert [{:ensures, :count}, {:requires, :first}, {:ensures, :first}] =
             for(c <- contracts, do: {c.kind, c.name})
  end

  test "a name that does not exist is the compiler's own error" do
    source =
      "defmodule Wrong do\nuse Sequent\n@spec f(integer()) :: integer()\n@ensures result > m\ndef f(n), do: n\nend"

    {_, output} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        assert_raise CompileError, fn -> Code.compile_string(source, "wrong.ex") end
      end)

    assert output =~ "undefined variable \"m\""
    assert output =~ "wrong.ex:4:19"
  end
end
