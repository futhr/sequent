# Benchmarks

How much time goes into checking a single integer bound? This run uses the following function.

```elixir
defmodule Sequent.Bench.Balance do
  @compile :debug_info
  @spec available(integer()) :: non_neg_integer()
  def available(cents) when cents < 0, do: 0
  def available(cents), do: cents
end
```

Sequent proves that the result is at least zero. The stricter claim that it is positive
stays open in the solver. You can see why by calling `available(0)`.
[Explore both questions in Livebook](../notebooks/inside-a-proof.livemd).

## Timings

| Stage | Samples | Median | P90 | Slowest |
|:------|--------:|-------:|----:|--------:|
| Read the BEAM | 85041 | 34.08 µs | 36.5 µs | 531.75 µs |
| Evaluate available/1 | 703151 | 3.75 µs | 4.17 µs | 1.46 ms |
| Build the bound | 1000000 | 0.71 µs | 0.88 µs | 4.84 ms |
| Build the 100-step sum | 26322 | 105.54 µs | 142.2 µs | 952.88 µs |
| Digest reviewed claims | 1000000 | 0.54 µs | 0.79 µs | 3.11 ms |
| Digest with one pinned module | 1000000 | 1.04 µs | 1.21 µs | 3.73 ms |
| Ask cvc5 (warm session) | 2610 | 984.79 µs | 1.2 ms | 26.37 ms |
| Generate the proof (cvc5) | 272 | 10.81 ms | 12.86 ms | 16.52 ms |
| Check the proof (Ethos) | 130 | 22.85 ms | 24.48 ms | 27.66 ms |
| Sweep without cached answers | 65 | 45.3 ms | 51.1 ms | 71.57 ms |
| Sweep with cached answers | 53127 | 52.58 µs | 63.25 µs | 425.38 µs |

Each row measures one operation. P90 is the time by which 90% of samples finished.
Reading starts with a BEAM binary in memory. Evaluation uses a symbolic integer.
The longer construction case builds a separate question with 100 named additions.
Sequent also proves that the sum equals the input plus 100.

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
| Read the BEAM | 13893 | 81184 B |
| Evaluate available/1 | 49089 | 9328 B |
| Build the bound | 71330 | 3016 B |
| Build the 100-step sum | 3867 | 224896 B |
| Digest reviewed claims | 119930 | 872 B |
| Digest with one pinned module | 104143 | 2584 B |

Benchee samples allocations separately for 1 s per stage. The figures
include memory reclaimed by garbage collection. They cover only the calling process,
so we omit stages that delegate work to other processes.

## Run details

* 2026-12-27 · Sequent 0.1.0-dev · base `4326fbe` · source SHA-256 `edaa567db43a2763` (prefix)
* macOS · Apple M5 Pro · 18 logical cores · 48 GB
* Elixir 1.20.4 · Erlang/OTP 29.0.4 · Benchee 1.5.1
* cvc5 1.5.0 · Ethos 0.3.0
* 6000 evaluation steps · 200000 search steps · 2000000 proof steps · 0 random trials
* One worker, 1 s warm-up and 3 s measurement per stage on a shared development machine.

## Reproduce this run

From the repository root, run `mix setup` and then `mix bench`. This rewrites
`guides/benchmarks.md`. Run `mix docs` to preview it in HexDocs.

See the [benchmark specification](../docs/specs/SQ.12-benchmarks-and-conformance.md)
for the separate tests of proof accuracy and performance on real edits.
