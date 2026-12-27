defmodule Sequent.Bench.Performance do
  @moduledoc """
  Times each stage on a fixed function. Run with `mix bench` from the repository root.
  """

  alias Sequent.ClaimSet
  alias Sequent.Engine
  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Command
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Index
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.State
  alias Sequent.Store
  alias Sequent.Sweep
  alias Sequent.Term
  alias Sequent.Value

  @source """
  defmodule Sequent.Bench.Balance do
    @compile :debug_info
    @spec available(integer()) :: non_neg_integer()
    def available(cents) when cents < 0, do: 0
    def available(cents), do: cents
  end
  """
  @path "guides/benchmarks.md"
  @warmup 1
  @time 3
  @memory_time 1
  @fuel 6_000
  @steps 200_000
  @proof_steps 2_000_000
  @guard 20_000
  @additions 100

  @doc "Replaces the report only after the full run succeeds."
  @spec run() :: :ok
  def run do
    page =
      with_jobs(fn local, distributed ->
        measured = measure(local, @memory_time)
        timed = measure(distributed, 0)
        report(measured.system, local ++ distributed, measured.scenarios, timed.scenarios)
      end)

    File.write!(@path, page)
    IO.puts("Wrote #{@path}")
  end

  defp measure(jobs, memory_time) do
    Benchee.run(Map.new(jobs),
      warmup: @warmup,
      time: @time,
      memory_time: memory_time,
      parallel: 1,
      percentiles: [50, 90],
      formatters: []
    )
  end

  @typep job :: {String.t(), (-> term())}

  @doc "Checks the inputs, then passes local and multi-process stages to the measurement function."
  @spec with_jobs(([job()], [job()] -> result)) :: result when result: term()
  def with_jobs(measure) do
    case Engine.ready() do
      :ok -> :ok
      {:error, reason} -> Mix.raise(Pinned.explain(reason))
    end

    [{module, beam}] = Code.compile_string(@source)
    program = Program.new(new: [beam], own: [module])
    {x, state} = State.fresh(State.new(program, fuel: @fuel), :Int)
    args = [Value.new({:I, [x]})]
    function = {:new, module, :available, 1}
    evaluate = fn -> Call.read(state, function, args) end
    {value, %{raised: false} = evaluated} = evaluate.()
    result = Term.field(:i, value.term)
    question = Problem.holds(evaluated, {:>=, [result, 0]}).text
    false_bound = Problem.holds(evaluated, {:>, [result, 0]}).text
    {sum, large} = additions(x, state)
    build = fn -> Problem.holds(large, {:=, [sum, {:+, [x, @additions]}]}) end
    linear = build.()

    # Catch a changed verdict before a faster failure can become a published timing.
    {:ok, [:proved, :open, :proved]} =
      Engine.map(
        [question, false_bound, linear.text],
        [jobs: 1, steps: @steps],
        &Engine.prove(&2, &1, retry: false)
      )

    with_engines(question, fn solve, prove, verify, store ->
      sweep = fn cache ->
        {:ok, answers} =
          Sweep.run(program, [function], runs: 0, jobs: 1, steps: @steps, store: cache)

        [:proved, :proved] = Enum.map(answers, & &1.verdict)
        answers
      end

      answers = sweep.(nil)
      sweep.(store)
      sweep.(store)
      {digest, pinned_digest} = review_jobs(beam, answers)

      local = [
        {"Read the BEAM", fn -> {:ok, %{problem: nil}} = Reader.beam(beam) end},
        {"Evaluate available/1", evaluate},
        {"Build the bound", fn -> Problem.holds(evaluated, {:>=, [result, 0]}) end},
        {"Build the #{@additions}-step sum", build},
        {"Digest reviewed claims", digest},
        {"Digest with one pinned module", pinned_digest}
      ]

      distributed = [
        {"Ask cvc5 (warm session)", solve},
        {"Generate the proof (cvc5)", prove},
        {"Check the proof (Ethos)", verify},
        {"Sweep without cached answers", fn -> sweep.(nil) end},
        {"Sweep with cached answers", fn -> sweep.(store) end}
      ]

      measure.(local, distributed)
    end)
  end

  defp review_jobs(beam, answers) do
    index = Index.new([beam], [], nil)
    digest = fn -> ClaimSet.digest(index, answers) end

    pinned_digest = fn ->
      {:ok, pins} = ClaimSet.pin(index, ["Sequent.Bench.Balance"])
      ClaimSet.digest(index, answers, pins)
    end

    plain = digest.()
    pinned = pinned_digest.()

    unless is_binary(plain) and is_binary(pinned) and plain != pinned and
             plain == digest.() and pinned == pinned_digest.() do
      Mix.raise("Expected distinct, repeatable digests with and without a reference module.")
    end

    {digest, pinned_digest}
  end

  # Name each step so the next one has a dependency, as it would in a long function.
  defp additions(x, state) do
    Enum.reduce(1..@additions, {x, state}, fn _, {previous, state} ->
      {next, state} = State.fresh(state, :Int)
      {next, State.fact(state, {:=, [next, {:+, [previous, 1]}]})}
    end)
  end

  # One owner keeps the session and its reply counter across Benchee samples.
  defp with_engines(question, measure) do
    folder = Path.join(Command.temporary(), "sequent-#{Command.unused_name()}")
    File.mkdir!(folder)
    File.chmod!(folder, 0o700)
    {:ok, session} = Session.new(steps: @steps)
    {:ok, owner} = Agent.start_link(fn -> session end)

    try do
      solve = fn ->
        :closed = Agent.get_and_update(owner, &Session.ask(&1, question), :infinity)
      end

      {prove, verify} = proof_jobs(folder, question)
      measure.(solve, prove, verify, Store.open(Path.join(folder, "answers")))
    after
      Agent.update(owner, &Session.stop/1)
      Agent.stop(owner)
      File.rm_rf!(folder)
    end
  end

  # Time the two processes independently on the same files. Engine.prove/3 above
  # checks the complete production path, including the reference and the scan.
  defp proof_jobs(folder, question) do
    {:ok, cvc5} = Pinned.locate(:cvc5)
    {:ok, ethos} = Pinned.locate(:ethos)
    file = Path.join(folder, "problem.smt2")
    proof = Path.join(folder, "proof.cpc")
    rules = Application.app_dir(:sequent, "priv/cpc/Cpc.eo")
    File.write!(file, question)

    args = [
      "--safe-mode=safe",
      "--lang=smt2",
      "--rlimit=#{@proof_steps}",
      "--tlimit=#{@guard}",
      "--dump-proofs",
      "--proof-print-reference",
      file
    ]

    generate = fn ->
      {:ok, "unsat\n(\n" <> body, 0} = Command.run(cvc5, args, @guard + 2_000, folder: folder)
      body
    end

    body = generate.() |> String.trim_trailing() |> String.replace_suffix("\n)", "\n")
    :ok = Certificate.scan(body)
    File.write!(proof, body)
    check = ["--include=#{rules}", "--require-proof-of-false", "--reference=#{file}", proof]
    verify = fn -> {:ok, "correct\n", 0} = Command.run(ethos, check, @guard, folder: folder) end
    verify.()
    {generate, verify}
  end

  defp report(machine, jobs, local, distributed) do
    times = Map.new(local ++ distributed, &{&1.name, &1.run_time_data.statistics})
    memory = Map.new(local, &{&1.name, &1.memory_usage_data.statistics})

    rows =
      Enum.map_join(jobs, "\n", fn {stage, _} ->
        stats = Map.fetch!(times, stage)

        "| #{stage} | #{stats.sample_size} | #{duration(stats.median)} | #{duration(stats.percentiles[90])} | #{duration(stats.maximum)} |"
      end)

    allocations =
      for {stage, _} <- jobs, {:ok, stats} <- [Map.fetch(memory, stage)] do
        "| #{stage} | #{stats.sample_size} | #{round(stats.median)} B |"
      end

    """
    # Benchmarks

    How much time goes into checking a single integer bound? This run uses the following function.

    ```elixir
    #{String.trim(@source)}
    ```

    Sequent proves that the result is at least zero. The stricter claim that it is positive
    stays open in the solver. You can see why by calling `available(0)`.
    [Explore both questions in Livebook](../notebooks/inside-a-proof.livemd).

    ## Timings

    | Stage | Samples | Median | P90 | Slowest |
    |:------|--------:|-------:|----:|--------:|
    #{rows}

    Each row measures one operation. P90 is the time by which 90% of samples finished.
    Reading starts with a BEAM binary in memory. Evaluation uses a symbolic integer.
    The longer construction case builds a separate question with #{@additions} named additions.
    Sequent also proves that the sum equals the input plus #{@additions}.

    The [review](reviewing-agent-changes.md) rows use one module already in the
    index and the two claims from the sweep. The second row also resolves the
    module by name and includes its functions and exports in the digest.
    Neither row measures compilation, file reads or the cost of proving a claim.

    The warm session includes a round trip to its owner. Proof generation and checking each
    start a new process with files prepared in advance.

    The two sweep rows check for exceptions and verify the return type of `available/1` on
    the same loaded program. Both checks must return `proved`. The second sweep reuses
    solver and certificate answers from memory. Neither includes compilation, random
    trials or loading a cache from disk. These timings cannot predict edit latency.

    ## Memory allocation

    | Stage | Samples | Median per operation |
    |:------|--------:|---------------------:|
    #{Enum.join(allocations, "\n")}

    Benchee samples allocations separately for #{@memory_time} s per stage. The figures
    include memory reclaimed by garbage collection. They cover only the calling process,
    so we omit stages that delegate work to other processes.

    ## Run details

    * #{Date.utc_today()} · Sequent #{Application.spec(:sequent, :vsn)} · #{revision()}
    * #{machine.os} · #{machine.cpu_speed} · #{machine.num_cores} logical cores · #{machine.available_memory}
    * Elixir #{machine.elixir} · Erlang/OTP #{machine.erlang} · Benchee #{Application.spec(:benchee, :vsn)}
    * cvc5 #{Pinned.version(:cvc5)} · Ethos #{Pinned.version(:ethos)}
    * #{@fuel} evaluation steps · #{@steps} search steps · #{@proof_steps} proof steps · 0 random trials
    * One worker, #{@warmup} s warm-up and #{@time} s measurement per stage on a shared development machine.

    ## Reproduce this run

    From the repository root, run `mix setup` and then `mix bench`. This rewrites
    `guides/benchmarks.md`. Run `mix docs` to preview it in HexDocs.

    See the [benchmark specification](../docs/specs/SQ.12-benchmarks-and-conformance.md)
    for the separate tests of proof accuracy and performance on real edits.
    """
  end

  defp duration(ns) when ns >= 1_000_000, do: "#{Float.round(ns / 1_000_000, 2)} ms"
  defp duration(ns), do: "#{Float.round(ns / 1_000, 2)} µs"

  defp revision do
    {base, 0} = System.cmd("git", ["rev-parse", "--short", "HEAD"])
    files = ~w(mix.exs mix.lock bench/performance.exs) ++ Path.wildcard("lib/**/*.ex")
    digest = Pinned.digest(for path <- files, do: [path, 0, File.read!(path), 0])
    "base `#{String.trim(base)}` · source SHA-256 `#{String.slice(digest, 0, 16)}` (prefix)"
  end
end
