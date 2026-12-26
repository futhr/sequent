# Public induction problems, as Elixir modules with one law each.
#
#     mix run bench/tip.exs fetch                        clone the problems (needs the network)
#     mix run bench/tip.exs isaplanner prod              prove them and print the numbers
#     mix run bench/tip.exs isaplanner --only 01,02 --show
#     mix run bench/tip.exs false --runs 0               the prover alone, without trying the claims first
#
# The problems are those of https://github.com/tip-org/benchmarks, at a fixed commit. They are written for provers of
# functional programs. This script writes each of them down the way an Elixir developer would: data types become atoms and
# tagged tuples, lists become lists, and functions get a `@spec`. Everything is written below _build/bench.

Code.require_file("score.exs", __DIR__)

defmodule Sequent.Bench.Tip do
  alias Sequent.Bench.Score
  alias Sequent.Contract
  alias Sequent.Goal
  alias Sequent.Laws
  alias Sequent.Program

  @repository "https://github.com/tip-org/benchmarks.git"
  @commit "bace5b2f0e45d526ec82ce5de6b25fe024984161"
  @root "_build/bench/tip"

  # Not every problem is what its set says. SQ.12 explains both lists.
  @true_in_false ["regexp_deluxe_FromToConj"]
  @false_in_others ~w(weird_nat_mul3_same weird_nat_mul3acc_spec weird_nat_mul3acc_assoc1 weird_nat_mul3acc_assoc2
                      weird_nat_mul3acc_assoc3)

  def main(["fetch"]) do
    File.mkdir_p!(@root)
    git(["init", "-q", @root <> "/problems"])
    git(["-C", @root <> "/problems", "fetch", "-q", "--depth", "1", @repository, @commit])
    git(["-C", @root <> "/problems", "checkout", "-q", "FETCH_HEAD"])
  end

  def main(arguments) do
    {options, sets} =
      OptionParser.parse!(arguments,
        strict: [
          only: :string,
          show: :boolean,
          path: :string,
          jobs: :integer,
          runs: :integer,
          tsv: :string
        ]
      )

    # One line for each problem, to compare two runs.
    if options[:tsv], do: File.write!(options[:tsv], "")
    for set <- sets, do: run(set, options)
  end

  defp git(arguments), do: {_, 0} = System.cmd("git", arguments)

  # Problems from another commit would give another score.
  defp commit(path) do
    case System.cmd("git", ["-C", path, "rev-parse", "HEAD"], stderr_to_stdout: true) do
      {@commit <> _, 0} -> @commit
      _ -> raise "#{path} is not commit #{@commit}. Run `mix run bench/tip.exs fetch`"
    end
  end

  defp run(set, options) do
    path = Path.join(options[:path] || @root <> "/problems/benchmarks", set)
    IO.puts(Score.heading("TIP #{set}", "commit #{String.slice(commit(path), 0, 12)}", options))
    only = options[:only] && String.split(options[:only], ",")

    files =
      for file <- path |> Path.join("*.smt2") |> Path.wildcard() |> Enum.sort(),
          only == nil or Enum.any?(only, &String.contains?(Path.basename(file), &1)),
          do: file

    written = Map.new(files, &{Path.basename(&1, ".smt2"), write(&1, set)})
    sources = for {name, {:ok, module, source}} <- written, do: {name, module, source}
    if options[:show], do: for({_, _, source} <- sources, do: IO.puts(source))

    directory = Path.join([@root, "modules", set])
    File.rm_rf!(directory)
    File.mkdir_p!(directory)
    modules = compile(sources, directory)
    program = Program.new(own: Map.values(modules))

    goals =
      for {name, module} <- Enum.sort(modules),
          %{kind: :law} = law <- Contract.all(program, module),
          goal <- Goal.all(program, law),
          do: {name, goal}

    {time, {:ok, %{answers: answers}}} =
      :timer.tc(fn ->
        Laws.run(program, Enum.map(goals, &[elem(&1, 1)]), Keyword.take(options, [:jobs, :runs]))
      end)

    results = for {{name, _}, answer} <- Enum.zip(goals, answers), into: %{}, do: {name, answer}

    lines =
      for name <- written |> Map.keys() |> Enum.sort() do
        answer =
          case {written[name], results[name]} do
            {{:error, reason}, _} -> {:not_written, reason}
            {_, nil} -> :not_compiled
            {_, %{verdict: :proved}} -> :proved
            {_, %{verdict: :proved_if} = answer} -> {:proved_if, answer.assumptions}
            {_, %{verdict: :refuted} = answer} -> {:refuted, answer.example.arguments}
            {_, answer} -> {answer.verdict, answer.kind}
          end

        "#{name}\t#{inspect(answer)}"
      end

    if options[:tsv],
      do: File.write!(options[:tsv], Enum.map(lines, &[set, "\t", &1, "\n"]), [:append])

    Enum.each(lines, &IO.puts/1)
    count = fn verdict -> Enum.count(answers, &(&1.verdict == verdict)) end

    IO.puts(
      "\n#{set}: #{count.(:proved)} of #{length(files)} proved, #{count.(:proved_if)} proved with an assumption, " <>
        "#{count.(:refuted)} refuted, #{map_size(modules)} compiled, #{div(time, 1000)} ms in all"
    )

    wrong = for {name, %{verdict: :proved}} <- results, false?(set, name), do: name

    # The floor is for the whole set, with the usual limits.
    whole? = Keyword.drop(options, [:path, :jobs, :tsv, :show]) == []
    Score.finish(if(whole?, do: set, else: "a part of #{set}"), count.(:proved), wrong)
  end

  defp false?("false", name), do: name not in @true_in_false
  defp false?(_, name), do: name in @false_in_others

  # A module that does not compile is a mistake in this script, and is counted as such.
  defp compile(sources, directory) do
    Code.put_compiler_option(:debug_info, true)
    Code.append_path(directory)

    sources
    |> Task.async_stream(
      fn {name, module, source} ->
        file = Path.join(directory, name <> ".ex")
        File.write!(file, source)
        Code.with_diagnostics(fn -> {name, module, compiled(file, directory)} end) |> elem(0)
      end,
      timeout: :infinity
    )
    |> Enum.flat_map(fn
      {:ok, {name, module, :ok}} ->
        [{name, module}]

      {:ok, {name, _, {:error, message}}} ->
        IO.puts("#{name} does not compile: #{message}")
        []
    end)
    |> Map.new()
  end

  defp compiled(file, directory) do
    for {module, binary} <- Code.compile_file(file),
        do: File.write!(Path.join(directory, "#{module}.beam"), binary)

    :ok
  rescue
    error -> {:error, Exception.message(error)}
  end

  # -- Reading a problem -------------------------------------------------------------------------

  defp write(file, set) do
    forms = file |> File.read!() |> parse()

    name =
      file |> Path.basename(".smt2") |> Macro.camelize() |> String.replace(~r/[^A-Za-z0-9]/, "")

    module = Module.concat([Sequent, Bench, Tip, Macro.camelize(set), name])
    {:ok, module, module(module, forms)}
  catch
    {:not_written, reason} -> {:error, reason}
  end

  defp parse(text) do
    ~r/;[^\n]*|[()]|[^\s()]+/
    |> Regex.scan(text)
    |> List.flatten()
    |> Enum.reject(&String.starts_with?(&1, ";"))
    |> many([])
    |> elem(0)
  end

  defp many([], read), do: {Enum.reverse(read), []}
  defp many([")" | rest], read), do: {Enum.reverse(read), rest}

  defp many(["(" | rest], read) do
    {form, rest} = many(rest, [])
    many(rest, [form | read])
  end

  defp many([word | rest], read), do: many(rest, [word | read])

  # -- Writing Elixir ----------------------------------------------------------------------------

  defp module(module, forms) do
    data = for form <- forms, data <- data(form), do: data
    functions = for form <- forms, function <- functions(form), do: function

    constructors =
      for {type, _, cases} <- data,
          [name | fields] <- cases,
          into: %{},
          do: {name, {type, length(fields)}}

    known = Map.new(functions, fn {name, _, arguments, _, _} -> {name, length(arguments)} end)
    context = %{constructors: constructors, functions: known, locals: MapSet.new()}

    [law] =
      for [kind, claim] when kind in ["prove", "assert-not"] <- forms, do: law(claim, context)

    source =
      """
      defmodule #{inspect(module)} do
        import Kernel, only: [#{imported()}]
        use Sequent
        #{Enum.map_join(data, "\n", &data_type/1)}
        #{Enum.map_join(functions, "\n", &function(&1, context))}
        #{law}
      end
      """

    source |> Code.format_string!() |> IO.iodata_to_binary()
  end

  # Names of functions in a problem are often names of Kernel too.
  defp imported do
    "@: 1, use: 1, defmodule: 2, def: 2, if: 2, +: 2, -: 2, -: 1, *: 2, <: 2, <=: 2, >: 2, >=: 2, ===: 2, ==: 2, " <>
      "div: 2, rem: 2, and: 2, or: 2, not: 1"
  end

  defp data(["declare-datatype", name, definition]), do: [data(name, definition)]

  defp data(["declare-datatypes", names, definitions]),
    do: Enum.zip_with(names, definitions, fn [name, _], definition -> data(name, definition) end)

  defp data(["declare-sort" | _]), do: not_written(:abstract_type)
  defp data(_), do: []
  defp data(name, ["par", variables, cases]), do: {name, variables, cases}
  defp data(name, cases), do: {name, [], cases}

  defp functions([kind, name, ["par", variables, [arguments, result, body]]])
       when kind in ["define-fun", "define-fun-rec"],
       do: [{name, variables, arguments, result, body}]

  defp functions([kind, name, ["par", variables, [arguments, result]], body])
       when kind in ["define-fun", "define-fun-rec"],
       do: [{name, variables, arguments, result, body}]

  defp functions([kind, name, arguments, result, body])
       when kind in ["define-fun", "define-fun-rec"],
       do: [{name, [], arguments, result, body}]

  defp functions(["define-funs-rec", heads, bodies]) do
    Enum.zip_with(heads, bodies, fn
      [name, ["par", variables, [arguments, result]]], body ->
        {name, variables, arguments, result, body}

      [name, arguments, result], body ->
        {name, [], arguments, result, body}
    end)
  end

  defp functions(["declare-" <> kind | _]) when kind in ["fun", "const"],
    do: not_written(:abstract_function)

  defp functions(_), do: []

  defp list?(cases), do: match?([["nil"], ["cons", _, _]], cases)

  defp data_type({name, variables, cases}) do
    if list?(cases) do
      ""
    else
      cases =
        Enum.map_join(cases, " | ", fn
          [constructor] ->
            inspect(atom(constructor))

          [constructor | fields] ->
            "{#{Enum.join([inspect(atom(constructor)) | Enum.map(fields, &type(List.last(&1), variables))], ", ")}}"
        end)

      "@type #{type_name(name)}(#{Enum.map_join(variables, ", ", &name/1)}) :: #{cases}\n"
    end
  end

  defp function({name, _, arguments, result, body}, context) do
    types = Enum.map_join(arguments, ", ", fn [_, type] -> type(type, []) end)
    names = Enum.map(arguments, &hd/1)
    body = code(body, local(context, names))

    """
    @spec #{name(name)}(#{types}) :: #{type(result, [])}
    def #{name(name)}(#{Enum.map_join(names, ", ", &unused(&1, body))}), do: (#{body})
    """
  end

  defp unused(name, body) do
    name = name(name)

    if Regex.match?(~r/(?<![\w?:])#{Regex.escape(name)}(?![\w?])/, body),
      do: name,
      else: "_" <> name
  end

  defp type("Int", _), do: "integer()"
  defp type("Bool", _), do: "boolean()"

  defp type(["=>" | types], variables) do
    {arguments, [result]} = Enum.split(types, -1)
    "(#{Enum.map_join(arguments, ", ", &type(&1, variables))} -> #{type(result, variables)})"
  end

  defp type(["list", element], variables), do: "[#{type(element, variables)}]"

  defp type([name | arguments], variables),
    do: "#{type_name(name)}(#{Enum.map_join(arguments, ", ", &type(&1, variables))})"

  defp type(name, variables) do
    cond do
      name in variables -> name(name)
      name =~ ~r/^[a-z]\d*$/ -> "term()"
      true -> "#{type_name(name)}()"
    end
  end

  defp type_name(name), do: "t_" <> plain(name)
  defp atom(name), do: name |> plain() |> String.to_atom()
  defp name(name), do: "v_" <> plain(name)

  defp plain(name) do
    name
    |> String.replace(~r/[^A-Za-z0-9_]/, fn <<character::utf8>> -> "_#{character}" end)
    |> Macro.underscore()
  end

  defp local(context, names),
    do: %{context | locals: MapSet.union(context.locals, MapSet.new(names))}

  # -- Laws --------------------------------------------------------------------------------------

  defp law(claim, context) do
    {variables, claim} = variables(claim, [])
    context = local(context, Enum.map(variables, &hd/1))
    {conditions, claim} = conditions(claim, [])
    conclusion = claim |> code(context) |> String.replace("===", "==")
    body = List.foldr(conditions, conclusion, &"implies(#{code(&1, context)}, #{&2})")

    head =
      Enum.map_join(variables, ", ", fn [name, type] ->
        "#{unused(name, body)} :: #{type(type, [])}"
      end)

    "law claim(#{head}) do\n#{body}\nend"
  end

  defp variables(["par", _, claim], read), do: variables(claim, read)
  defp variables(["forall", variables, claim], read), do: variables(claim, read ++ variables)
  defp variables(claim, read), do: {read, claim}

  defp conditions(["=>" | parts], read) do
    {conditions, [claim]} = Enum.split(parts, -1)
    {more, claim} = conditions(claim, [])
    {read ++ conditions ++ more, claim}
  end

  defp conditions(claim, read), do: {read, claim}

  # -- Expressions -------------------------------------------------------------------------------

  @operators %{
    "and" => "and",
    "or" => "or",
    "=" => "===",
    "<=" => "<=",
    "<" => "<",
    ">=" => ">=",
    ">" => ">",
    "+" => "+",
    "-" => "-",
    "*" => "*"
  }

  defp code("true", _), do: "true"
  defp code("false", _), do: "false"

  defp code(word, context) when is_binary(word) do
    cond do
      word in context.locals -> name(word)
      word =~ ~r/^\d+$/ -> word
      is_map_key(context.constructors, word) -> constructor(word, [])
      is_map_key(context.functions, word) -> "#{name(word)}()"
      true -> not_written({:word, word})
    end
  end

  defp code(["_", word | _], context), do: applied(word, [], context)
  defp code([["_", word | _] | arguments], context), do: applied(word, arguments, context)

  defp code(["match", value, cases], context) do
    clauses =
      Enum.map_join(cases, "\n", fn [pattern, body] ->
        names = if is_list(pattern), do: tl(pattern), else: []
        body = code(body, local(context, names))
        "#{pattern(pattern, body)} -> #{body}"
      end)

    "case #{code(value, context)} do\n#{clauses}\nend"
  end

  defp code(["let", bindings, body], context) do
    values = for [name, value] <- bindings, do: "#{name(name)} = #{code(value, context)}\n"
    "(#{values}#{code(body, local(context, Enum.map(bindings, &hd/1)))})"
  end

  defp code(["ite", condition, yes, no], context),
    do:
      "(if #{code(condition, context)}, do: (#{code(yes, context)}), else: (#{code(no, context)}))"

  defp code(["not", value], context), do: "not (#{code(value, context)})"
  defp code(["distinct", a, b], context), do: "not (#{code(["=", a, b], context)})"
  defp code(["=>", a, b], context), do: "(not (#{code(a, context)}) or #{code(b, context)})"
  defp code(["-", value], context), do: "-(#{code(value, context)})"

  defp code(["lambda", arguments, body], context) do
    names = Enum.map(arguments, &hd/1)
    body = code(body, local(context, names))
    "fn #{Enum.map_join(names, ", ", &unused(&1, body))} -> #{body} end"
  end

  defp code(["@", function | arguments], context),
    do: "#{code(function, context)}.(#{Enum.map_join(arguments, ", ", &code(&1, context))})"

  defp code([word | _], _) when word in ["forall", "exists"], do: not_written({:form, word})

  # The remainder of a division by a number above zero, which is how it is used in the problems.
  defp code([word, a, b], context)
       when word in ["div", "mod"] and not is_map_key(context.functions, word),
       do:
         "Integer.#{if word == "div", do: "floor_div", else: "mod"}(#{code(a, context)}, #{code(b, context)})"

  defp code([word | arguments], context) when is_map_key(@operators, word) do
    if is_map_key(context.functions, word) do
      applied(word, arguments, context)
    else
      if word == "=" and length(arguments) > 2, do: not_written(:chain)
      "(#{Enum.map_join(arguments, " #{@operators[word]} ", &code(&1, context))})"
    end
  end

  defp code([word | arguments], context) when is_binary(word),
    do: applied(word, arguments, context)

  defp code(_, _), do: not_written(:expression)

  defp applied(word, arguments, context) do
    arguments = Enum.map(arguments, &code(&1, context))

    if is_map_key(context.constructors, word),
      do: constructor(word, arguments),
      else: "#{name(word)}(#{Enum.join(arguments, ", ")})"
  end

  defp constructor("nil", []), do: "[]"
  defp constructor("cons", [head, tail]), do: "[#{head} | #{tail}]"
  defp constructor(name, []), do: inspect(atom(name))
  defp constructor(name, fields), do: "{#{Enum.join([inspect(atom(name)) | fields], ", ")}}"

  defp pattern("_", _), do: "_"
  defp pattern(["_", name | _], _), do: constructor(name, [])

  defp pattern([["_", name | _] | names], body),
    do: constructor(name, Enum.map(names, &unused(&1, body)))

  defp pattern([name | names], body), do: constructor(name, Enum.map(names, &unused(&1, body)))
  defp pattern(name, _), do: constructor(name, [])

  @spec not_written(term()) :: no_return()
  defp not_written(reason), do: throw({:not_written, reason})
end

Sequent.Bench.Tip.main(System.argv())
