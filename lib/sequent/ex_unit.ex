defmodule Sequent.ExUnit do
  @moduledoc """
  Makes a test of each claim about a module, for projects that check everything with `mix test`.

      defmodule KnapsackTest do
        use ExUnit.Case, async: true
        use Sequent.ExUnit, for: Knapsack
      end

  There is one test for each law, each `@ensures`, and the two claims about each public function with a `@spec`: that it never
  raises, and that it keeps its `@spec`. A test passes when its claim is proved. When it does not, the message is that of
  `mix sequent`:

      1) claim Knapsack.pick/2 keeps its @ensures (KnapsackTest)
         refuted    Knapsack.pick/2 keeps its @ensures                 lib/knapsack.ex:4
             Enum.sum(result) <= limit
           is false for
             Knapsack.pick([1, 1], 1)
               returned [1, 1]

  Answers are shared with `mix sequent`, and a module about which nothing changed is not checked again.

  ## Options

    * `:for` - a module, or a list of modules. They belong to the project, and are compiled before the tests. They do not have
      to say `use Sequent`;
    * `:allow` - answers with which a test passes too, as in `allow: [:proved_if, :unknown]`. A claim that is refuted never
      passes.

  What `.sequent.exs` allows and accepts holds here too, see `Sequent.Settings`.

  ## Running some of them

  Each of these tests has the tag `:sequent`:

      $ mix test --exclude sequent
      $ mix test --only sequent
  """

  alias Sequent.Answer
  alias Sequent.Check
  alias Sequent.Contract
  alias Sequent.Current
  alias Sequent.Program
  alias Sequent.Project
  alias Sequent.Report
  alias Sequent.Settings

  @allowable [:proved_if, :proved_if_returns, :unknown]

  # Several `@ensures` of one function are the same claim, so they are counted.
  @typep key :: {Answer.claim(), pos_integer()}
  @typep outcome :: :passed | {:failed, String.t(), Exception.stacktrace()}

  @doc false
  defmacro __using__(opts) do
    # This runs in the body of the test module, where it is known what stands above it.
    quote bind_quoted: [opts: opts] do
      %{modules: modules, allowed: allowed, tests: tests} = Sequent.ExUnit.read(opts, __ENV__)

      setup_all do
        %{sequent_outcomes: Sequent.ExUnit.check(unquote(modules), unquote(allowed))}
      end

      for {key, name} <- tests do
        test =
          ExUnit.Case.register_test(__MODULE__, __ENV__.file, __ENV__.line, :claim, name, [
            :sequent
          ])

        def unquote(test)(context) do
          with {:failed, message, place} <-
                 Map.fetch!(context.sequent_outcomes, unquote(Macro.escape(key))),
               do: reraise(ExUnit.AssertionError, [message: message], place)
        end
      end
    end
  end

  @doc false
  @spec read(keyword(), Macro.Env.t()) :: %{
          modules: [module()],
          allowed: [String.t()],
          tests: [{key(), String.t()}]
        }
  def read(opts, env) do
    modules = List.wrap(opts[:for])
    allowed = Keyword.get(opts, :allow, [])

    cond do
      not Module.has_attribute?(env.module, :ex_unit_tests) ->
        mistake(env, "`use ExUnit.Case` comes first.")

      Module.has_attribute?(env.module, :sequent_ex_unit) ->
        mistake(env, "say it once, with a list: `for: [Knapsack, Shop]`.")

      Keyword.keys(opts) -- [:for, :allow] != [] or modules == [] ->
        mistake(env, "it takes `for:` with one or several modules, and `allow:`.")

      not is_list(allowed) or allowed -- @allowable != [] ->
        mistake(
          env,
          "`allow:` is a list of #{Enum.map_join(@allowable, ", ", &"`#{inspect(&1)}`")}."
        )

      true ->
        Module.put_attribute(env.module, :sequent_ex_unit, true)

        %{
          modules: modules,
          allowed: Enum.map(allowed, &Atom.to_string/1),
          tests: tests(modules, env)
        }
    end
  end

  @spec mistake(Macro.Env.t(), String.t()) :: no_return()
  defp mistake(env, message) do
    raise CompileError,
      file: env.file,
      line: env.line,
      description: "use Sequent.ExUnit: " <> message
  end

  # The tests of a module are fixed when it is compiled, so the claims are read from the compiled modules here already.
  @spec tests([module()], Macro.Env.t()) :: [{key(), String.t()}]
  defp tests(modules, env) do
    files = files(modules, env)
    program = Program.new(files: files, own: modules)
    keys = for module <- modules, key <- program |> Check.claims([module]) |> counted(), do: key

    if keys == [],
      do: mistake(env, "there is no claim about #{Enum.map_join(modules, ", ", &inspect/1)}.")

    Enum.map(keys, &{&1, name(program, &1)})
  end

  defp name(program, {{_, {module, name, arity}} = claim, number}) do
    except = Contract.raises(program, {:new, module, name, arity})
    Report.title(claim, except) <> if(number > 1, do: " (#{number})", else: "")
  end

  defp files(modules, env) do
    project =
      case Project.current() do
        {:ok, project} -> project
        {:error, message} -> mistake(env, message)
      end

    found = Map.new(project.beams, &{Path.basename(&1), &1})

    for module <- modules, into: %{} do
      path =
        found["#{module}.beam"] ||
          mistake(
            env,
            "#{inspect(module)} is not a module of this project. Modules in a test file cannot be checked, because they are " <>
              "not compiled into a file."
          )

      {module, File.read!(path)}
    end
  end

  @spec counted([Answer.claim()]) :: [key()]
  defp counted(claims) do
    {keys, _} =
      Enum.map_reduce(claims, %{}, fn claim, seen ->
        number = Map.get(seen, claim, 0) + 1
        {{claim, number}, Map.put(seen, claim, number)}
      end)

    keys
  end

  # Several test modules can ask at the same time. One check uses the whole machine already, so they wait for each other.
  @doc false
  @spec check([module()], [String.t()]) :: %{key() => outcome()}
  def check(modules, allowed) do
    :global.trans({__MODULE__, self()}, fn -> outcomes(modules, allowed) end, [node()])
  end

  defp outcomes(modules, allowed) do
    with :ok <- Project.ready(),
         {:ok, project} <- Project.current(),
         {:ok, settings} <- Settings.read(project.root),
         {:ok, outcomes} <-
           Current.open(
             project,
             [models: settings.models],
             &asked(&1, modules, settings, allowed)
           ) do
      outcomes
    else
      {:error, problem} ->
        {_, message} = Project.stop(problem)
        raise "Sequent could not check anything. #{message}"
    end
  end

  defp asked(current, modules, settings, allowed) do
    {written, others} = Enum.split_with(modules, &written?(current, &1))

    with {:ok, answers} <- Current.check(current, written),
         {:ok, more} <- Current.sweep(current, others) do
      answers = answers ++ more
      outcomes = Enum.map(answers, &outcome(&1, current.program, settings, allowed))
      {:ok, answers |> Enum.map(& &1.claim) |> counted() |> Enum.zip(outcomes) |> Map.new()}
    end
  end

  defp written?(current, module), do: current.index.modules[module].written

  @spec outcome(Answer.t(), Program.t(), Settings.t(), [String.t()]) :: outcome()
  defp outcome(answer, program, settings, allowed) do
    accepted? = Settings.reason(settings, answer) != nil

    if accepted? or Atom.to_string(answer.verdict) in ["proved" | allowed ++ settings.allow],
      do: :passed,
      else: {:failed, message(program, answer), place(answer)}
  end

  defp message(program, answer),
    do: program |> Report.claim(answer) |> IO.iodata_to_binary() |> String.trim()

  defp place(%{claim: {_, {module, name, arity}}, file: file, line: line}),
    do: [{module, name, arity, [file: String.to_charlist(file || ""), line: line || 0]}]
end
