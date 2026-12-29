# What the benchmarks share: what a score was measured with, and the floors that it may not fall below. See docs/specs/SQ.12.

defmodule Sequent.Bench.Score do
  alias Sequent.Engine.Pinned
  alias Sequent.Trial

  # A floor may only rise. A commit that lowers one has to give the reason in docs/specs/SQ.12.
  @floors %{"isaplanner" => 76, "prod" => 62, "history" => 51}

  @doc "The floors, by set."
  def floors, do: @floors

  @doc """
  What a number is worth nothing without: the set and its commit, all versions, the limits, and the machine.
  """
  def heading(set, commit, options \\ []) do
    """
    set      #{set}, #{commit}
    with     Sequent #{version()}, Elixir #{System.version()}, Erlang/OTP #{System.otp_release()}, #{engines()}
    limits   #{options[:runs] || Trial.default_runs()} runs, #{options[:steps] || "the usual number of"} steps for a question
    machine  #{:erlang.system_info(:system_architecture)}, #{System.schedulers_online()} cores, #{options[:jobs] || "one engine for each core"}#{if options[:jobs], do: " engines"}
    """
  end

  defp engines do
    for({name, title} <- [cvc5: "cvc5", ethos: "Ethos"], do: "#{title} #{Pinned.version(name)}")
    |> Enum.join(", ")
  end

  # The version alone does not say much between two releases.
  defp version do
    {:ok, version} = :application.get_key(:sequent, :vsn)

    case System.cmd("git", ["describe", "--always", "--dirty", "--exclude", "*"],
           stderr_to_stdout: true
         ) do
      {commit, 0} -> "#{version} (#{String.trim(commit)})"
      _ -> "#{version}"
    end
  end

  @doc "The median, the ninth decile and the largest of some times."
  def times([]), do: %{median: 0, ninth: 0, slowest: 0}

  def times(times) do
    sorted = Enum.sort(times)
    at = &Enum.at(sorted, min(trunc(length(sorted) * &1), length(sorted) - 1))
    %{median: at.(0.5), ninth: at.(0.9), slowest: List.last(sorted)}
  end

  @doc """
  Compares a score with its floor. A set without one has none to fall below.
  """
  def check(set, score) do
    case @floors[set] do
      nil ->
        :ok

      floor when score < floor ->
        {:error, "#{set}: #{score}, but the floor is #{floor}."}

      floor when score > floor ->
        {:ok, "#{set}: #{score} is more than the floor of #{floor}. Raise it in bench/score.exs."}

      _ ->
        :ok
    end
  end

  @doc """
  Every reason why this result cannot stand: something false that was proved, and a score below its floor.
  """
  def failures(set, score, wrongly_proved) do
    wrong =
      if wrongly_proved == [],
        do: [],
        else: ["#{set}: these are false, and were proved: #{Enum.join(wrongly_proved, ", ")}"]

    case check(set, score) do
      {:error, text} -> [text | wrong]
      _ -> wrong
    end
  end

  @doc "Prints what `check/2` and `failures/3` say, and ends the program with 1 if there is a failure."
  def finish(set, score, wrongly_proved \\ []) do
    with {:ok, text} <- check(set, score), do: IO.puts(text)

    case failures(set, score, wrongly_proved) do
      [] ->
        :ok

      failures ->
        Enum.each(failures, &IO.puts/1)
        System.halt(1)
    end
  end
end
