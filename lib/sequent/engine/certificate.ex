defmodule Sequent.Engine.Certificate do
  @moduledoc """
  Turns an answer of the engine into something that does not rest on the engine.

  cvc5 is a large program, and an answer of its own is not trusted. For each closed question it writes a
  proof, in a new process and in its strictest mode. Ethos, a small checker, then reads that proof with
  three demands:

    * each step follows one of the pinned rules in `priv/cpc`;
    * each assumption is an assertion or a definition of the problem that Sequent wrote;
    * the last step is `false`.

  What remains to be checked here is that the proof brings nothing of its own. A proof may contain only
  the five commands in `allowed_commands/0`, so it cannot declare a symbol or include another set
  of rules.
  """

  alias Sequent.Engine.Command
  alias Sequent.Engine.Pinned

  @type verdict ::
          :accepted
          | {:no_proof, String.t()}
          | {:rejected, String.t()}
          | {:failed, Pinned.problem() | :timeout}

  @commands ~w[assume assume-push define step step-pop]
  @files ["problem.smt2", "reference.smt2", "proof.cpc"]
  # What cvc5 says when `--tlimit` was reached. A used up `--rlimit` is only "unknown".
  @stopped "cvc5 interrupted by timeout.\n"
  @default_steps 2_000_000
  @default_guard 20_000

  @doc "The only commands that a proof may contain."
  @spec allowed_commands() :: [String.t()]
  def allowed_commands, do: @commands

  @doc """
  Asks for a proof that the problem has no model, and has it checked.

  Only `:accepted` counts. A problem that has a model, or for which cvc5 finds no proof in its strictest
  mode, gives `:no_proof`. A proof that is `:rejected` is a mistake in Sequent or in one of the two programs. Then the files that show
  it are left where they are, and the reason ends with the name of their folder.

  Options:

    * `:reference` - the problem without hints for the engine. The checker reads this text and not
      `problem`, so this is the text that a certificate is about. By default they are the same;
    * `:steps` and `:guard` - the counted limit, and the time limit for each of the two programs.
  """
  @spec check(iodata(), keyword()) :: verdict()
  def check(problem, opts \\ []) do
    with {:ok, cvc5} <- located(opts, :cvc5), {:ok, ethos} <- located(opts, :ethos) do
      in_folder(fn folder ->
        file = write(folder, "problem.smt2", problem)
        reference = write(folder, "reference.smt2", Keyword.get(opts, :reference, problem))

        with {:ok, proof} <- prove(cvc5, file, opts),
             :ok <- scan(proof),
             do: verify(ethos, reference, write(folder, "proof.cpc", proof), opts)
      end)
    else
      {:error, problem} -> {:failed, problem}
    end
  end

  defp located(opts, program) do
    if path = opts[program], do: {:ok, path}, else: Pinned.locate(program)
  end

  defp prove(cvc5, file, opts) do
    guard = Keyword.get(opts, :guard, @default_guard)

    args = [
      "--safe-mode=safe",
      "--lang=smt2",
      "--rlimit=#{Keyword.get(opts, :steps, @default_steps)}",
      "--tlimit=#{guard}",
      "--dump-proofs",
      "--proof-print-reference",
      file
    ]

    case Command.run(cvc5, args, guard + 2_000) do
      {:ok, "unsat\n(\n" <> rest, 0} -> rest |> without_last_bracket() |> unless_trusting()
      {:ok, @stopped, _} -> {:failed, :timeout}
      {:ok, other, _} -> {:no_proof, other |> String.trim() |> String.slice(0, 200)}
      {:error, :timeout} -> {:failed, :timeout}
    end
  end

  # Sometimes cvc5 says itself that it has no proof for one of the steps.
  defp unless_trusting(proof) do
    case Regex.run(~r/^; WARNING: add trust step.*/m, proof) do
      [warning] -> {:no_proof, warning}
      nil -> {:ok, proof}
    end
  end

  defp without_last_bracket(text) do
    trimmed = String.trim_trailing(text)
    size = byte_size(trimmed) - 1
    if String.ends_with?(trimmed, "\n)"), do: binary_part(trimmed, 0, size), else: trimmed
  end

  @doc """
  Checks that a proof contains only allowed commands, one for each line.

      iex> Sequent.Engine.Certificate.scan("(assume @p1 false)\\n")
      :ok

      iex> Sequent.Engine.Certificate.scan("(include \\"mine.eo\\")\\n")
      {:rejected, "the proof contains a command that is not allowed: (include \\"mine.eo\\")"}
  """
  @spec scan(String.t()) :: :ok | {:rejected, String.t()}
  def scan(proof) do
    lines = String.split(proof, "\n", trim: true)

    case Enum.find(lines, &(not allowed?(&1))) do
      nil when lines == [] ->
        {:rejected, "the proof is empty"}

      nil ->
        :ok

      line ->
        {:rejected,
         "the proof contains a command that is not allowed: " <> String.slice(line, 0, 80)}
    end
  end

  # One balanced command for each line, so that nothing can hide behind an allowed one.
  defp allowed?("(" <> rest = line) do
    [command | _] = String.split(rest, [" ", ")"], parts: 2)
    command in @commands and balanced?(line, 0)
  end

  defp allowed?(_), do: false

  defp balanced?("(" <> rest, depth), do: balanced?(rest, depth + 1)
  defp balanced?(")", 1), do: true
  defp balanced?(")" <> rest, depth) when depth > 1, do: balanced?(rest, depth - 1)
  defp balanced?(")" <> _, _), do: false
  defp balanced?("\"" <> rest, depth), do: rest |> after_string() |> balanced?(depth)
  # Quoted symbols and comments do not occur in these proofs, and could hide a bracket.
  defp balanced?(<<sign, _::binary>>, _) when sign in [?|, ?;], do: false
  defp balanced?(<<_, rest::binary>>, depth), do: balanced?(rest, depth)
  defp balanced?("", _), do: false

  defp after_string(text) do
    case String.split(text, "\"", parts: 2) do
      [_, rest] -> rest
      _ -> ""
    end
  end

  @doc "A digest of all rules that the checker knows. They are part of this library, so it is computed once."
  @spec rules_digest() :: binary()
  def rules_digest do
    Command.once(:rules_digest, fn ->
      files = rules() |> Path.join("**/*.eo") |> Path.wildcard()

      :crypto.hash(
        :sha256,
        for(file <- files, do: [Path.relative_to(file, rules()), 0, File.read!(file), 0])
      )
    end)
  end

  defp rules, do: Command.once(:rules, fn -> Application.app_dir(:sequent, "priv/cpc") end)

  defp verify(ethos, reference, proof_file, opts) do
    args = [
      "--include=#{Path.join(rules(), "Cpc.eo")}",
      "--require-proof-of-false",
      "--reference=#{reference}",
      proof_file
    ]

    case Command.run(ethos, args, Keyword.get(opts, :guard, @default_guard)) do
      {:ok, "correct\n", 0} -> :accepted
      {:ok, output, _} -> {:rejected, output |> String.trim() |> String.slice(0, 500)}
      {:error, :timeout} -> {:failed, :timeout}
    end
  end

  # Files are written and deleted `:raw`, which means without the one process of the VM that does this for everybody.
  defp write(folder, name, text) do
    file = Path.join(folder, name)
    :ok = :file.write_file(file, text, [:raw])
    file
  end

  defp in_folder(fun) do
    name = "sequent-#{System.pid()}-#{System.unique_integer([:positive])}"
    folder = Path.join(Command.temporary(), name)
    File.mkdir!(folder)
    File.chmod!(folder, 0o700)

    try do
      fun.(folder)
    else
      {:rejected, reason} ->
        {:rejected, "#{reason}. The files that show it are in #{folder}"}

      verdict ->
        delete(folder)
        verdict
    catch
      kind, reason ->
        delete(folder)
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp delete(folder) do
    for name <- @files, do: :file.delete(Path.join(folder, name), [:raw])
    # Only what is in the way of that takes longer.
    with {:error, _} <- File.rmdir(folder), do: File.rm_rf!(folder)
  end
end
