defmodule Sequent.Command.Options do
  @moduledoc """
  Validates the command line and its interaction with project settings.

  An expectation or a pinned reference requires a contract check without
  allowances, accepted claims or model substitutions.
  """

  alias Sequent.Settings

  @switches [
    against: :string,
    exact: :boolean,
    current_packages: :boolean,
    allow: :keep,
    sweep: :boolean,
    explain: :string,
    expect_claims: :keep,
    pin_module: :keep,
    watch: :boolean,
    strict: :boolean,
    lost_errors: :boolean,
    all: :boolean,
    fresh: :boolean,
    runs: :integer,
    jobs: :integer,
    format: :string
  ]

  @doc "Separates file paths from options and rejects incompatible checks."
  @spec parse([String.t()]) :: {:ok, keyword(), [String.t()]} | {:error, String.t()}
  def parse(arguments) do
    case OptionParser.parse(arguments, strict: @switches) do
      {options, files, []} ->
        with :ok <- review(options),
             :ok <- mode(options),
             :ok <- check(options),
             do: {:ok, options, files}

      {_, _, [{option, _} | _]} ->
        {:error, "Unknown or incomplete option #{option}. See `mix help sequent`."}
    end
  end

  @doc "Chooses whether a matching build can be reused."
  @spec build(keyword()) :: :force | :checked
  def build(options) do
    if options[:fresh] || reviewing?(options), do: :force, else: :checked
  end

  @doc "Checks project settings before any claims are run."
  @spec validate_settings(keyword(), Settings.t()) :: :ok | {:error, String.t()}
  def validate_settings(_, %Settings{allow: [], accept: [], models: []}), do: :ok

  def validate_settings(options, _) do
    if reviewing?(options),
      do:
        {:error, "Reviewed checks require empty allow, accept and models lists in .sequent.exs."},
      else: :ok
  end

  defp reviewing?(options),
    do: Keyword.has_key?(options, :expect_claims) or Keyword.has_key?(options, :pin_module)

  defp review(options) do
    expected = Keyword.get_values(options, :expect_claims)

    cond do
      not reviewing?(options) ->
        :ok

      Enum.any?([:against, :sweep, :explain, :watch, :allow], &options[&1]) ->
        {:error, "--expect-claims and --pin-module require a contract check without allowances."}

      length(expected) > 1 ->
        {:error, "Give --expect-claims only once."}

      expected == [] and options[:format] != "json" ->
        {:error, "Use --pin-module with --format json or --expect-claims."}

      expected != [] and not Regex.match?(~r/\A[0-9a-f]{64}\z/, options[:expect_claims]) ->
        {:error, "--expect-claims takes the 64 lowercase hexadecimal digits of claims_digest."}

      true ->
        :ok
    end
  end

  defp mode(options) do
    cond do
      Enum.count([:against, :sweep, :explain], &options[&1]) > 1 ->
        {:error,
         "Give one of --against REVISION, --sweep and --explain NAME. See `mix help sequent`."}

      options[:watch] && Enum.any?([:against, :explain, :format], &options[&1]) ->
        {:error, "--watch goes alone or with --sweep. See `mix help sequent`."}

      options[:lost_errors] && !options[:sweep] ->
        {:error, "--lost-errors goes with --sweep."}

      true ->
        :ok
    end
  end

  defp check(options) do
    allowable =
      if options[:against], do: ~w(open same_if), else: ~w(proved_if proved_if_returns unknown)

    cond do
      Keyword.get_values(options, :allow) -- allowable != [] ->
        {:error,
         "--allow takes #{Enum.map_join(allowable, " or ", &"`#{&1}`")} here, each of them once."}

      options[:format] not in [nil, "json"] ->
        {:error, "--format takes `json`."}

      Enum.any?([:runs, :jobs], &(is_integer(options[&1]) and options[&1] < 1)) ->
        {:error, "--runs and --jobs take a number above 0."}

      true ->
        :ok
    end
  end
end
