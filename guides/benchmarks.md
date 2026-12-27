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
| Read the BEAM | 71079 | 41.0 µs | 46.5 µs | 2.28 ms |
| Evaluate available/1 | 565729 | 4.33 µs | 5.54 µs | 2.82 ms |
| Build the bound | 1000000 | 0.75 µs | 1.04 µs | 4.0 ms |
| Build the 100-step sum | 23735 | 124.71 µs | 142.5 µs | 558.21 µs |
| Ask cvc5 (warm session) | 2212 | 1.13 ms | 1.66 ms | 12.1 ms |
| Generate the proof (cvc5) | 267 | 11.22 ms | 12.2 ms | 13.52 ms |
| Check the proof (Ethos) | 117 | 25.25 ms | 28.31 ms | 30.05 ms |
| Sweep without cached answers | 64 | 45.56 ms | 54.02 ms | 55.65 ms |
| Sweep with cached answers | 39318 | 73.54 µs | 91.25 µs | 846.5 µs |

Each row measures one operation. P90 is the time by which 90% of samples finished.
Reading starts with a BEAM binary in memory. Evaluation uses a symbolic integer.
The longer construction case builds a separate question with 100 named additions.
Sequent also proves that the sum equals the input plus 100.

The warm session includes a round trip to its owner. Proof generation and checking each
start a new process with files prepared in advance.

The two sweep rows check for exceptions and verify the return type of `available/1` on
the same loaded program. Both checks must return `proved`. The second sweep reuses
solver and certificate answers from memory. Neither includes compilation, random
trials or loading a cache from disk. These timings cannot predict edit latency.

## Memory allocation

| Stage | Samples | Median per operation |
|:------|--------:|---------------------:|
| Read the BEAM | 12027 | 81184 B |
| Evaluate available/1 | 37582 | 9328 B |
| Build the bound | 61580 | 3016 B |
| Build the 100-step sum | 3195 | 224896 B |

Benchee samples allocations separately for 1 s per stage. The figures
include memory reclaimed by garbage collection. They cover only the calling process,
so we omit stages that delegate work to other processes.

## Run details

* 2026-12-27 · Sequent 0.1.0-dev · base `a7b6a9e` · source SHA-256 `2686d04243080b59` (prefix)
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
