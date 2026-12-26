defmodule Sequent.UnhandledTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Unhandled

  doctest Sequent.Results
  doctest Sequent.Results.Shape

  # A caller `f/1`, what it calls, and what has to be found. Nothing else may be found.
  @pairs [
    # -- An answer has no clause --
    {"an atom", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x), do: if(x > 0, do: {:ok, x}, else: :error)", missing: [":error"]},
    {"one reason of several",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; {:error, :late} -> 0)",
     "def g(1), do: {:error, :late}\ndef g(2), do: {:error, :early}\ndef g(x), do: {:ok, x}",
     missing: ["{:error, :early}"]},
    {"two answers", "def f(x), do: case g(x), do: (:a -> 1)",
     "def g(1), do: :a\ndef g(2), do: :b\ndef g(_), do: :c", missing: [":b", ":c"]},
    {"from two calls further down", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x), do: h(x)\ndef h(x), do: i(x)\ndef i(1), do: :none\ndef i(x), do: {:ok, x}",
     missing: [":none"]},
    {"handed on by a `with`", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) do\nwith {:ok, y} <- h(x), do: {:ok, y + 1}\nend\ndef h(1), do: {:error, :one}\ndef h(x), do: {:ok, x}",
     missing: ["{:error, :one}"]},
    {"handed on in a variable", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) do\ncase h(x) do\n{:ok, y} -> {:ok, y + 1}\nother -> other\nend\nend\ndef h(1), do: :gone\ndef h(x), do: {:ok, x}",
     missing: [":gone"]},
    {"a reason handed on in a variable",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; :two -> 2)",
     "def g(x) do\ncase h(x) do\n{:ok, y} -> {:ok, y}\n{:error, why} -> why\nend\nend\ndef h(1), do: {:error, :one}\ndef h(2), do: {:error, :two}\ndef h(x), do: {:ok, x}",
     missing: [":one"]},
    {"the `else` of a `with`",
     "def f(x) do\nwith {:ok, y} <- g(x) do\ny\nelse\n:error -> 0\nend\nend",
     "def g(1), do: :error\ndef g(2), do: :late\ndef g(x), do: {:ok, x}", missing: [":late"]},
    {"the second step of a `with`",
     "def f(x) do\nwith {:ok, y} <- g(x), {:ok, z} <- h(y) do\nz\nelse\n:error -> 0\nend\nend",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}\ndef h(7), do: :seven\ndef h(x), do: {:ok, x}",
     missing: [":seven"]},
    {"another number of elements", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(1), do: {:ok, 1, 2}\ndef g(x), do: {:ok, x}", missing: ["{:ok, 1, 2}"]},
    {"nothing at all", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x), do: if(x > 3, do: {:ok, x})", missing: ["nil"]},
    {"a clause with a guard that is never so",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; e when is_binary(e) -> 0)",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", missing: [":error"]},
    {"another struct", "def f(x), do: case g(x), do: (%Date{} -> 1)",
     "def g(1), do: ~T[10:00:00]\ndef g(_), do: ~D[2020-01-01]", missing: ["%Time{}"]},
    {"an error that is caught", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) do\n{:ok, 1 + x}\nrescue\n_ in ArithmeticError -> :nan\nend", missing: [":nan"]},
    {"the empty list", "def f(x), do: case g(x), do: ([y | _] -> y)",
     "def g(1), do: []\ndef g(x), do: [x]", missing: ["[]"]},
    {"a function that calls itself", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) when x > 5, do: g(x - 1)\ndef g(5), do: :five\ndef g(x), do: {:ok, x}",
     missing: [":five"]},
    {"inside of an anonymous function",
     "def f(xs), do: Enum.map(xs, fn x -> case g(x), do: ({:ok, y} -> y) end)",
     "def g(1), do: :one\ndef g(x), do: {:ok, x}", missing: [":one"]},
    {"what the world says", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) do\nif :persistent_term.get(x, false), do: {:ok, x}, else: {:error, :unset}\nend",
     missing: ["{:error, :unset}"]},
    {"the `@spec` of a library function", "def f(x), do: case File.read(x), do: ({:ok, y} -> y)",
     "def g(x), do: x", missing: ["{:error, _}"]},
    {"through a default argument", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x, least \\\\ 0)\ndef g(x, least) when x < least, do: :small\ndef g(x, _), do: {:ok, x}",
     missing: [":small"]},
    {"a variable with the name of a keyword", "def f(for), do: case g(for), do: ({:ok, y} -> y)",
     "def g(for), do: if(for, do: {:ok, for}, else: :no)", missing: [":no"]},

    # -- Only the `@spec` says so --
    {"only the `@spec` lists it", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "@spec g(integer()) :: {:ok, integer()} | :error\ndef g(x), do: {:ok, x}",
     promised: [":error"]},
    {"the `@spec` lists it, and the code does not tell",
     "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "@spec g(term()) :: {:ok, term()} | {:error, term()}\ndef g(x), do: :persistent_term.get(x)",
     missing: ["{:error, _}"]},

    # -- Everything has a clause --
    {"both handled", "def f(x), do: case g(x), do: ({:ok, y} -> y; :error -> 0)",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", []},
    {"any reason", "def f(x), do: case g(x), do: ({:ok, y} -> y; {:error, why} -> why)",
     "def g(1), do: {:error, :a}\ndef g(2), do: {:error, :b}\ndef g(x), do: {:ok, x}", []},
    {"a last clause that uses it", "def f(x), do: case g(x), do: ({:ok, y} -> y; other -> other)",
     "def g(1), do: {:error, :a}\ndef g(x), do: {:ok, x}", []},
    {"a guard that takes it",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; e when is_atom(e) -> 0)",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", []},
    {"never for this argument", "def f(_), do: case g(5), do: ({:ok, y} -> y)",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", []},
    {"checked before", "def f(x) when x >= 2, do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) when x < 2, do: :small\ndef g(x), do: {:ok, x}", []},
    {"checked in a condition around it",
     "def f(x) do\nif x == 1 do\n0\nelse\ncase g(x), do: ({:ok, y} -> y)\nend\nend",
     "def g(1), do: :one\ndef g(x), do: {:ok, x}", []},
    {"excluded by the `@spec` of the caller",
     "@spec f(pos_integer()) :: integer()\ndef f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x) when x < 1, do: :small\ndef g(x), do: {:ok, x}", []},
    {"an error that is raised", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(1), do: raise(\"one\")\ndef g(x), do: {:ok, x}", []},
    {"an error that was turned into another one",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; :bad -> 0)",
     "def g(x) do\ncase h(x) do\n{:error, _} -> :bad\nfine -> fine\nend\nend\ndef h(1), do: {:error, :a}\ndef h(x), do: {:ok, x}",
     []},
    {"`=` says that only this is expected", "def f(x) do\n{:ok, y} = g(x)\ny\nend",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", []},
    {"a `with` that hands it on", "def f(x) do\nwith {:ok, y} <- g(x), do: y\nend",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", []},
    {"something unknown", "def f(x), do: case g(x), do: ({:ok, y} -> y)",
     "def g(x), do: :persistent_term.get(x)", []},
    {"a clause that may take it",
     "def f(x), do: case g(x), do: ({:error, :a} -> 0; {:ok, y} -> y)",
     "def g(x), do: if(x, do: {:ok, x}, else: {:error, :persistent_term.get(x)})", []},
    {"what the caller made",
     "def f(x) do\ny = if x, do: :a, else: :b\ncase y, do: (:a -> g(x))\nend", "def g(x), do: x",
     []},

    # -- An error that gets lost --
    {"an error becomes a default", "def f(x), do: case g(x), do: ({:ok, y} -> y; _ -> 0)",
     "def g(1), do: {:error, :a}\ndef g(x), do: {:ok, x}", lost: ["{:error, :a}"]},
    {"an error becomes nothing, in the `else` of a `with`",
     "def f(x) do\nwith {:ok, y} <- g(x) do\ny\nelse\n_ -> nil\nend\nend",
     "def g(1), do: {:error, :a}\ndef g(x), do: {:ok, x}", lost: ["{:error, :a}"]},
    {"an error without a reason has nothing to lose",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; _ -> 0)",
     "def g(1), do: :error\ndef g(x), do: {:ok, x}", []},
    {"one error is handled, and the other lost",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; {:error, :a} -> 1; _other -> [])",
     "def g(1), do: {:error, :a}\ndef g(2), do: {:error, :b}\ndef g(x), do: {:ok, x}",
     lost: ["{:error, :b}"]},
    {"another answer than an error is not lost",
     "def f(x), do: case g(x), do: ({:ok, y} -> y; _ -> 0)",
     "def g(1), do: :none\ndef g(x), do: {:ok, x}", []},
    {"an error becomes another error",
     "def f(x), do: case g(x), do: ({:ok, y} -> {:ok, y}; _ -> {:error, :bad})",
     "def g(1), do: {:error, :a}\ndef g(x), do: {:ok, x}", []},
    {"an error is raised", "def f(x), do: case g(x), do: ({:ok, y} -> y; _ -> raise(\"no\"))",
     "def g(1), do: {:error, :a}\ndef g(x), do: {:ok, x}", []},
    {"an error that cannot come here", "def f(_), do: case g(4), do: ({:ok, y} -> y; _ -> 0)",
     "def g(1), do: {:error, :a}\ndef g(x), do: {:ok, x}", []}
  ]

  defp found({_, caller, callee, _}, at) do
    Code.put_compiler_option(:debug_info, true)
    source = "defmodule Sequent.Pair#{at} do\n#{caller}\n#{callee}\nend"

    {[{module, beam}], _} =
      Code.with_diagnostics(fn -> Code.compile_string(source, "lib/pair.ex") end)

    :code.purge(module)
    :code.delete(module)
    {:ok, places} = Unhandled.find(Program.new(new: [beam]), [module], jobs: 1)

    for %{function: {_, :f, 1}} = place <- places,
        do: {place.kind, Enum.map(place.results, & &1.text)}
  end

  test "#{length(@pairs)} pairs of a caller and what it calls: none is overlooked, and none is made up" do
    assert length(@pairs) >= 40

    wrong =
      @pairs
      |> Enum.with_index()
      |> Task.async_stream(fn {pair, at} -> {pair, found(pair, at)} end, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, {{what, _, _, expected}, found}} ->
        if found == expected, do: [], else: [{what, expected: expected, found: found}]
      end)

    assert wrong == []
  end
end
