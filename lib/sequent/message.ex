defmodule Sequent.Message do
  @moduledoc """
  Formats assumptions, unknown calls and possible failures for the report.

  Messages use the names of the project and the syntax of Elixir. They never show how Sequent names things inside.
  """

  alias Sequent.Engine.Pinned
  alias Sequent.Generate
  alias Sequent.Types.Generic

  # The compiler puts these in the place of what is written in the source.
  @written_as %{
    {:atom_to_binary, 1} => {Atom, :to_string, 1},
    {:atom_to_list, 1} => {Atom, :to_charlist, 1},
    {:binary_to_atom, 1} => {String, :to_atom, 1},
    {:binary_to_existing_atom, 1} => {String, :to_existing_atom, 1},
    {:binary_to_float, 1} => {String, :to_float, 1},
    {:binary_to_integer, 1} => {String, :to_integer, 1},
    {:binary_to_integer, 2} => {String, :to_integer, 2},
    {:band, 2} => {Bitwise, :band, 2},
    {:bnot, 1} => {Bitwise, :bnot, 1},
    {:bor, 2} => {Bitwise, :bor, 2},
    {:bsl, 2} => {Bitwise, :bsl, 2},
    {:bsr, 2} => {Bitwise, :bsr, 2},
    {:bxor, 2} => {Bitwise, :bxor, 2},
    {:function_exported, 3} => {Kernel, :function_exported?, 3},
    {:integer_to_binary, 1} => {Integer, :to_string, 1},
    {:integer_to_binary, 2} => {Integer, :to_string, 2},
    {:integer_to_list, 1} => {Integer, :to_charlist, 1},
    {:integer_to_list, 2} => {Integer, :to_charlist, 2},
    {:iolist_size, 1} => {IO, :iodata_length, 1},
    {:iolist_to_binary, 1} => {IO, :iodata_to_binary, 1},
    {:list_to_atom, 1} => {List, :to_atom, 1},
    {:list_to_float, 1} => {List, :to_float, 1},
    {:list_to_integer, 1} => {List, :to_integer, 1},
    {:list_to_tuple, 1} => {List, :to_tuple, 1},
    {:tuple_to_list, 1} => {Tuple, :to_list, 1},
    {:element, 2} => {Kernel, :elem, 2},
    {:setelement, 3} => {Kernel, :put_elem, 3},
    {:"=:=", 2} => {Kernel, :===, 2},
    {:"=/=", 2} => {Kernel, :!==, 2},
    {:"/=", 2} => {Kernel, :!=, 2},
    {:"=<", 2} => {Kernel, :<=, 2}
  }
  @kernel Kernel.__info__(:functions)

  @doc false
  @spec written_as() :: %{{atom(), arity()} => mfa()}
  def written_as, do: @written_as

  @doc """
  A function by the name that it has in the source.

      iex> Sequent.Message.function({Enum, :map, 2})
      "Enum.map/2"
      iex> Sequent.Message.function({:erlang, :element, 2})
      "elem/2"
      iex> Sequent.Message.function({:erlang, :binary_to_integer, 1})
      "String.to_integer/1"
      iex> Sequent.Message.function({:erlang, :phash2, 1})
      ":erlang.phash2/1"
      iex> Sequent.Message.function({:lists, :"odd name", 1})
      ~s(:lists."odd name"/1)
  """
  @spec function(mfa()) :: String.t()
  def function({:erlang, name, arity} = function) do
    cond do
      written = @written_as[{name, arity}] -> function(written)
      {name, arity} in @kernel -> function({Kernel, name, arity})
      true -> name(function)
    end
  end

  def function({Kernel, _, _} = function),
    do: function |> name() |> String.replace_prefix("Kernel.", "")

  def function(function), do: name(function)

  defp name({module, name, arity}), do: Exception.format_mfa(module, name, arity)

  @doc """
  A call that can be pasted into IEx.

      iex> Sequent.Message.call({Enum, :at, 2}, [[1], nil])
      "Enum.at([1], nil)"
      iex> Sequent.Message.call({Mailbox, :open, 2}, [self(), make_ref()])
      "Mailbox.open(self(), make_ref())"
  """
  @spec call(mfa(), [term()]) :: String.t()
  def call({module, name, arity}, arguments) do
    name = String.replace_suffix(name({module, name, arity}), "/#{arity}", "")
    name <> "(" <> Enum.map_join(arguments, ", ", &value/1) <> ")"
  end

  @doc """
  A value as Elixir source. A value without a source, such as a function of your code, is shown as `inspect/1` shows it.

      iex> Sequent.Message.value(%{a: {1.0, "b"}})
      ~s(%{a: {1.0, "b"}})
  """
  @spec value(term()) :: String.t()
  def value(value) do
    case Generate.source(value) do
      {:ok, source} -> source
      :error -> inspect(value, limit: :infinity, printable_limit: :infinity)
    end
  end

  @doc """
  Why the prover or the checker gave no answer.

      iex> Sequent.Message.failure({:failed, {:exit, 139, ""}})
      "The prover ended in the middle of a question, with exit status 139."
      iex> Sequent.Message.failure({:failed, {:missing, :ethos}})
      "ethos 0.3.0 is not installed. Run `mix sequent.setup` once."
      iex> Sequent.Message.failure({:failed, {:start, :emfile}})
      "The prover could not be started: too many open files. With `--jobs 2` fewer programs run at the same time."
  """
  @spec failure(Sequent.Engine.outcome()) :: String.t()
  def failure({:rejected, why}),
    do:
      "The checker did not accept a proof. That is a mistake in Sequent or in the prover, and not in your code: #{why}"

  def failure({:failed, :timeout}), do: "The prover did not answer in time."
  def failure({:failed, :expired}), do: "The time for this question was over before it was asked."

  def failure({:failed, {:start, reason}}),
    do:
      "The prover could not be started: #{:file.format_error(reason)}. With `--jobs 2` fewer programs run at the same time."

  def failure({:failed, {:exit, status, text}}) do
    with_status = if is_integer(status), do: ", with exit status #{status}", else: ""
    "The prover ended in the middle of a question#{with_status}." <> said(text)
  end

  def failure({:failed, {:reply, text}}),
    do: "The prover gave an answer that Sequent does not understand." <> said(text)

  def failure({:failed, problem}), do: Pinned.explain(problem) <> "."

  defp said(""), do: ""
  defp said(text), do: " It said: " <> String.slice(text, 0, 200)

  @doc """
  What happened to a call.

      iex> Sequent.Message.outcome({:returned, [1]})
      "returned [1]"
      iex> Sequent.Message.outcome({:raised, :error, "KeyError: key :a not found"})
      "raised KeyError: key :a not found"
  """
  @spec outcome(Sequent.Runner.outcome()) :: String.t()
  def outcome({:returned, value}), do: "returned " <> value(value)
  def outcome({:raised, :error, text}) when is_binary(text), do: "raised " <> text
  def outcome({:raised, :throw, text}) when is_binary(text), do: "threw " <> text
  def outcome({:raised, :exit, text}) when is_binary(text), do: "exited with " <> text
  def outcome({:raised, kind, reason}), do: "raised " <> inspect({kind, reason})
  def outcome(:limit), do: "used too much memory or too many steps"

  @doc """
  A part of the program that was not understood.

      iex> Sequent.Message.part({:call, {Regex, :run, 2}})
      "Regex.run/2"
      iex> Sequent.Message.part(:function_value)
      "a function that is passed in"
  """
  @spec part(term()) :: String.t()
  def part({:call, {_, _, _} = function}), do: function(function)
  def part(:function_value), do: "a function that is passed in"

  def part({:module_value, name}), do: "`value.#{name}`, when `value` is a module"

  def part(:bytes), do: "the bytes in a pattern"
  def part(:rescue), do: "which errors a `rescue` or `catch` handles"
  def part(:for), do: "a comprehension"
  def part(:receive), do: "a message from `receive`"
  def part(:raise), do: "an error that is made at run time"
  def part(:pattern), do: "a pattern"
  def part({:struct, struct}), do: "the defaults of #{inspect(struct)}"
  def part({:variable, name}), do: "`#{name}`"
  def part({:form, name}), do: "`#{name}`"
  def part(name) when is_atom(name), do: "`#{name}`"
  def part(other), do: "`#{inspect(other)}`"

  @doc """
  A place where a call may fail.

      iex> Sequent.Message.site({:no_clause, {Card, :issue, 1}})
      "no clause of Card.issue/1 matches"
      iex> Sequent.Message.site({:arithmetic, :div})
      "`div` gets something that is not an integer, or divides by zero"
  """
  @spec site(term()) :: String.t()
  def site({:unknown_call, function}), do: "#{function(function)} may raise"
  def site({:unknown, what}), do: "#{part(what)} may raise"
  def site({:raises, function}), do: "#{function(function)} raises"
  def site({:absent, function}), do: "there is no public function #{function(function)}"

  def site({:callee_requires, function}),
    do: "the @requires of #{function(function)} may not hold"

  def site({:bad_argument, function}),
    do: "#{function(function)} gets an argument that it does not accept"

  def site({:no_clause, {_, _, _} = function}), do: "no clause of #{function(function)} matches"
  def site({:no_clause, form}), do: "no clause of `#{form}` matches"

  def site({:arithmetic, name}) when name in [:div, :rem, :/] do
    kind = if name == :/, do: "a number", else: "an integer"
    "`#{name}` gets something that is not #{kind}, or divides by zero"
  end

  def site({:arithmetic, name}) when name in [:band, :bor],
    do: "`Bitwise.#{name}/2` requires two integers"

  def site({:arithmetic, name}), do: "`#{name}` gets something that is not a number"
  def site({:no_key, {:known, key}}), do: "the key #{inspect(key)} is missing"
  def site({:no_key, _}), do: "a key is missing"
  def site({:not_a_struct, struct}), do: "a value is not a #{inspect(struct)}"
  def site(kind) when kind in [:raise, :throw, :exit], do: "`#{kind}` is reached"
  def site(:no_match), do: "the left side of `=` does not match"
  def site(:not_handled), do: "an error is not handled by any clause"
  def site(:not_a_boolean), do: "a condition is neither true nor false"
  def site(:not_a_function), do: "something that is not a function is called"
  def site(:not_a_module), do: "a function is called on something that is not a module"
  def site(:wrong_arity), do: "a function is called with the wrong number of arguments"
  def site(:empty_list), do: "the first element or the rest of an empty list is taken"
  def site(:not_a_map), do: "a value is not a map"
  def site(:not_a_list), do: "a value is not a list"
  def site(:not_a_binary), do: "a value is not a string"
  def site(other), do: inspect(other)

  @doc """
  What an answer leans on, as the words after "if".

      iex> Sequent.Message.assumption({:spec, {Card, :clean, 1}})
      "Card.clean/1 keeps its @spec"
      iex> integer = {{:type, 0, :integer, []}, Sequent.Types.Form.scope(:new, Card)}
      iex> Sequent.Message.assumption({:spec_for, {Card, :rev, 1}, [a: integer]})
      "Card.rev/1 keeps its @spec with integer() in place of a"
      iex> Sequent.Message.assumption({:same, {Card, :clean, 1}})
      "Card.clean/1 behaves as before"
  """
  @spec assumption(Sequent.Answer.assumption()) :: String.t()
  def assumption({:spec, function}), do: "#{function(function)} keeps its @spec"

  def assumption({:spec_for, function, instance}),
    do: "#{function(function)} keeps its @spec with #{Generic.text(instance)}"

  def assumption({:ensures, function}), do: "#{function(function)} keeps its @ensures"
  def assumption({:law, {_, name, _}}), do: "the law #{name} holds"
  def assumption({:trusted, function}), do: "#{function(function)} can be @trusted"
  def assumption({:same, function}), do: "#{function(function)} behaves as before"

  def assumption({:model, function, model}),
    do: "#{function(function)} behaves like its model #{function(model)}"

  def assumption({:returns, {_, _, _} = function, _}), do: "#{function(function)} returns"
  def assumption({:returns, what, _}), do: "#{part(what)} returns"

  def assumption({:walk, function, _}),
    do: "the value that #{function(function)} goes through has no effects of its own"

  @doc "Explains why the reader could not load a module and suggests a next step."
  @spec why_unread(Sequent.Reader.problem()) :: {String.t(), String.t()}
  def why_unread(:no_debug_info),
    do:
      {"The compiled module does not hold its code.",
       "compile it with `debug_info: true`. Look for `debug_info` in `elixirc_options` of mix.exs and in `@compile`."}

  def why_unread(:transformed),
    do:
      {"A parse transform changes the code after Elixir has read it.",
       "keep what you want to check in a module without `:parse_transform`."}

  def why_unread(_),
    do:
      {"The compiled module holds its code in a form that this version of Sequent does not know.",
       "look for a newer version of Sequent, or compile with an older one of Elixir."}

  @doc "Lists the proofs used by this claim, omitting recursive uses of the claim itself."
  @spec leans_on(Sequent.Answer.t()) :: [String.t()]
  def leans_on(%{claim: {_, own}} = answer) do
    for lean <- answer.leans_on, elem(lean, 1) != own, uniq: true, do: assumption(lean)
  end

  @doc "Explains why a check ended before it could return a verdict."
  @spec aborted(Sequent.Answer.t()) :: String.t()
  def aborted(%{kind: :guard}),
    do: "The prover did not answer in time. This can happen on a busy machine."

  def aborted(%{detail: detail}), do: failure(detail)
end
