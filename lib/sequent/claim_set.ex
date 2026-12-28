defmodule Sequent.ClaimSet do
  @moduledoc """
  Identifies the declarations reviewed for a contract check.

  Two implementations can answer the same questions. A digest covers the selected
  claim names and the project's compiled contracts, options, specs, named types and any model bindings.
  It excludes verdicts and source locations. By default an implementation can
  change without changing the digest. Use `--pin-module` to include the functions
  and exports of a reference module. Pin each module separately, including any
  helpers that define the reference policy.

  Keep the expected digest outside the change under review. It can change when
  you upgrade the compiler or Sequent. It cannot authenticate a build or a proof.
  """

  alias Sequent.Answer
  alias Sequent.Index

  @opaque pins :: [{module(), [{Sequent.Reader.name(), binary()}], [Sequent.Reader.name()]}]

  @doc "Resolves reference modules against the project, without creating atoms from command-line names."
  @spec pin(Index.t(), [String.t()]) :: {:ok, pins()} | {:error, String.t()}
  def pin(_, []), do: {:ok, []}

  def pin(index, names) do
    modules =
      Map.new(index.modules, fn {module, about} -> {Atom.to_string(module), {module, about}} end)

    names = names |> Enum.uniq() |> Enum.sort()

    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, pins} ->
      case modules["Elixir." <> name] do
        {module, %{problem: nil, rows: rows}} ->
          {:cont, {:ok, [reference(module, rows) | pins]}}

        _ ->
          {:halt,
           {:error,
            "--pin-module requires a readable project module. Cannot pin #{inspect(name)}."}}
      end
    end)
  end

  defp reference(module, rows) do
    clauses = for {{:clauses, name}, {digest, _, _}} <- rows, do: {name, digest}
    exports = for {{:public, name}, _} <- rows, do: name
    {module, Enum.sort(clauses), Enum.sort(exports)}
  end

  @doc "Returns the reviewed digest, or nil for an empty run. Pass the references returned by `pin/2`."
  @spec digest(Index.t(), [Answer.t()], pins()) :: String.t() | nil
  def digest(index, answers, pins \\ [])
  def digest(_, [], _), do: nil

  def digest(index, answers, pins) do
    declarations =
      for {module, about} <- index.modules,
          {{kind, name}, {digest, _, _}} <- about.rows,
          kind in [:contracts, :spec, :type],
          do: {module, kind, name, digest}

    claims = Enum.map(answers, & &1.claim)
    declarations = {:sequent_claims_v1, Enum.sort(declarations), Enum.sort(claims)}
    declarations = with_bindings(declarations, index.bindings)
    data = if pins == [], do: declarations, else: {:sequent_pinned_v1, declarations, pins}
    bytes = :erlang.term_to_binary(data, [:deterministic])
    Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
  end

  defp with_bindings(declarations, []), do: declarations
  defp with_bindings(declarations, bindings), do: {:sequent_models_v1, declarations, bindings}

  @doc "Compares a digest with the reviewer's expectation. Without an expectation there is no comparison."
  @spec matches?(String.t() | nil, String.t() | nil) :: boolean() | nil
  def matches?(_, nil), do: nil
  def matches?(digest, expected), do: digest == expected

  @doc "Explains a missing or changed set of declarations in a text report."
  @spec message(String.t() | nil, boolean() | nil) :: iodata()
  def message(nil, false), do: "No claims were checked. Expected the reviewed claims.\n"

  def message(digest, false),
    do: [
      "The claims or pinned modules differ from those reviewed. Current digest: ",
      digest,
      "\n"
    ]

  def message(_, _), do: []
end
