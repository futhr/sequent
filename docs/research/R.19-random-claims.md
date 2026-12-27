---
sequent:
  id: "R.19"
  topic: "Random claims against the prover"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["soundness", "generator", "compiler", "measurement"]
---

# R.19 - Random claims against the prover

## Summary

We let a program write claims and tried to catch the prover with them. It worked twice. Among more than 300,000 random claims there was one that
was false and that Sequent had proved: we had believed the documented types of Elixir's own library a little too much. That is fixed,
and there is now a test for all of those types.

The second time was about conditions. When a function with a `@requires` was handed to `Enum.map/2`, nobody looked whether the condition holds
for the elements. We had written this part of the generator because of another mistake with conditions, found by hand shortly before. The old
code makes that one 17 times in 80 programs. Both are fixed.

The third time was about lists. We had just taught Sequent what the functions of `Enum` do with a list, and it proved nearly every
ordinary example. Then a generator wrote pipelines of such functions, and 3 of 14,400 claims were proved and false. Two were
one mistake, and the third another. The examples that we had written ourselves had shown neither.

Five more proofs did not agree with what the VM did. There the prover was right about the code as it is written, and the Erlang
compiler had made something else of it. We also found code with which Sequent never finished, and code with which it took almost
three minutes for one claim. New claims are tried every night.

## The question

Each mistake that we had found in the evaluator so far was one that somebody had thought of. A person who writes a trap knows
the code, and tries what the code was written for. What about the rest?

A program that writes code knows nothing. It writes `max([], false) ++ -0.0`, and it does so a hundred thousand times.

## What was built

**Claims.** The generator in `test/support/random_code.ex` writes an expression with two variables using numbers, texts, lists, tuples, maps, `case`, `with`, `try`,
comprehensions, anonymous functions and calls of small helpers. Then it makes a copy and changes one thing in it. The claim is that both are equal.
About half of these claims are false, and nearly all false ones are nearly true. That is what makes them useful: two unrelated
expressions differ at first sight, and refuting them teaches nothing.

**Loops.** The other half of the generator writes pairs of functions that call themselves, over a list or down to zero. The second one is a changed copy of the
first, and the claim is that they agree. These proofs need induction, and often an equation that is found by running the code.

**Conditions.** The third part came last. It writes functions with a random `@requires` that they really need, and callers that check the
condition in some branches and forget it in others, or that pass the function on. The claims are that the caller never raises and keeps
its `@spec`. For the run, each condition is checked by the code itself, so that a broken one is seen even where nothing raises.

**Pipelines.** The fourth part writes what most Elixir code looks like: a list that goes through up to four functions of `Enum` and
then becomes a number, a map or a pair of lists. The types in the `@spec` are close to the truth, such as `pos_integer()` where a zero is
possible.

Each claim is looked at in two ways:

1. The evaluator reads it with twelve pairs of arguments, and the VM runs it with the same ones. Both have to say the same. In half of the
   runs one argument is hidden from the evaluator, because with known arguments it would only call the real library function, and
   our own model of that function would never be tried.
2. The prover gets the claim without any runs. What it proves is then run with 2,304 pairs of arguments, or for a loop with 300, or for a
   pipeline with 400. If one
   of them breaks the claim, the prover was wrong.

The second way matters most. In normal use the claim is run first, and most false ones are gone before the prover sees them. That is good
for users and bad for a test, because it would hide the very mistakes we are looking for.

## What we saw

| Set | Claims | False | Proved | Proved, but false |
|-----|-------:|------:|-------:|------------------:|
| Expressions, both arguments known to the evaluator | 206,670 | 112,501 | 80,951 | 3, all by the compiler |
| Expressions, one argument hidden in half of the comparisons | 104,730 | 56,740 | 41,256 | 2, both by the compiler |
| Loops, after the repair below | 4,692 | 1,919 | 2,457 | 0 |
| Conditions, before both repairs | 2,840 | 883 | | 17 |
| Conditions, after the first one | 3,960 | 1,219 | | 6 |
| Conditions, after both, the same claims again | 3,960 | 1,219 | | 0 |
| Conditions, after both, new claims | 8,080 | 2,390 | 3,945 | 0 |
| Pipelines, before the repair | 14,400 | 2,189 | 5,027 | 3 |
| Pipelines, after it, the same claims again | 14,400 | 2,189 | 5,020 | 0 |
| Pipelines, after it, new claims | 9,600 | 1,434 | 3,293 | 0 |

Before the repair, loops had given the one false proof. In the expressions the evaluator and the VM were compared on 3,736,800 calls. For
3,627,600 of them the evaluator knew the whole result, and it was the right one each time.

### The false proof

```elixir
def one([], _), do: []

def one([h | t], y) do
  r = one(t, y)
  Enum.drop([r | h], rem(0, r))
end
```

This function always raises when its list has an element, because `r` is a list and `rem(0, r)` wants a number. A second function did the same in
other words, and the claim was that both agree. They raise, so the claim does not hold, and Sequent had proved it.

The trouble starts with `[r | h]`. That is an improper list: its end is a number and not `[]`. `Enum.drop/2` says in its `@spec` that it takes an
`Enumerable.t()` and returns a list. By the letter `Enumerable.t()` is any value at all, so an improper list is fine. But then
`Enum.drop([1 | 2], 1)` returns `2`, and that is no list.

Sequent took the `@spec` at its word. So it knew two things that cannot both be true: the result is the end of this list, and
the result is a list. From there everything can be proved, and it was.

We then called about 530 functions of the standard library with odd values: improper lists, functions where a list is expected, structs,
odd bitstrings. That gave 1.3 million calls. Eleven functions of `Enum` break their `@spec` when they meet an improper list, and more
of them do when they get a function to go through. `List.myers_difference/3` returns pairs that its `@spec` does not allow, and
`String.replace/4` can return an error where a text is promised.

Now `Enumerable.t()` means what the functions can really go through, the two others are on a list of exceptions, and a test calls the library with
the same odd values on every change ([SQ04-R21 and R22](../specs/SQ.04-values-types-and-problems.md)). With the new reading,
962,330 calls gave no contradiction.

Nobody writes `[r | h]` with a number behind the bar on purpose. A program does, and that is why it found this and we did not.

### What one branch knows

```elixir
@requires list != []
@spec last([integer()]) :: integer()
def last(list)
def last([]), do: :none
def last([number]), do: number
def last([_ | rest]), do: last(rest)

@spec report([integer()]) :: {integer(), integer()}
def report(list) do
  first = if list == [], do: 0, else: last(list)
  {first, last(list)}
end
```

`report([])` breaks the condition, and gives `{0, :none}`. Without a run, Sequent said that `report/1` keeps its `@spec` if `last/1` returns.

While it reads the first call, it knows that the list is not empty. So it told the engine that `last(list)` gives an integer, without repeating
"if the list is not empty", because at that place this was no news. But what the engine is told holds for the whole question, and the second
call is the same one. There the condition had silently become true. A run finds the mistake in this example, so the answer about the `@spec` was
right in normal use. The one about raising was not.

We found this by reading our own code with suspicion, and not with the generator. It had never written a `@requires`. So we taught it to, and with the
old code it now finds the mistake 17 times in 80 programs. What is known in one branch only is now kept apart, and can no longer be the ground
for something that is said to the engine ([SQ06-R23](../specs/SQ.06-soundness-gates-and-trust.md)).

### A function that is handed on

With that repaired, the generator still had six. All of them looked like this:

```elixir
@spec halves([integer()]) :: [integer()]
def halves(list), do: Enum.map(list, fn n -> half(n) end)
```

For `[-3]` the condition is broken. Nothing raises, and the answer was "proved, if `Enum.map/2` returns". It does return. But `Enum.map/2` was
not read, so nobody had looked at the function that it gets.

Now such a function is read once, for anything it can get at that place: here for an element of the list, which can be any integer. We then wrote down
all the other ways in which a function can leave the code that is read, 18 of them: in a comprehension, in a `Task`, in a message, inside a tuple, as
the result. Each was a hole, and each has a twin where the condition holds, so that the repair cannot simply refuse them all
([SQ06-R25](../specs/SQ.06-soundness-gates-and-trust.md)).

### A sum that fails, and a list with nothing in it

Two of the three false proofs about pipelines looked like this:

```elixir
def shares(list), do: Enum.sum_by(list, fn n -> div(12, n) end)
```

A sum is a reduction that adds. If each step is fine, the reduction is fine, and adding two integers always is. But the step
of `Enum.sum_by/2` has two parts, and the first is the given function, which fails for `0`. We had said of the second part what is only true of
both. Written alone, this function is refuted at once. It took a pipeline in front of it to hide the zero.

The other one was this, with a list from which two filters had taken everything:

```elixir
list |> Enum.map_reduce(0, fn n -> {n, n} end)
```

The function takes one argument and should take two. With an element in the list the call fails, and that was known. Without one nothing is called, so
nothing can fail. That sounds right and is wrong: `Enum.map_reduce/3` looks at the number of arguments first. Nearly all of these
functions do ([SQ04-R25](../specs/SQ.04-values-types-and-problems.md)).

### The compiler leaves out a zero

```elixir
def sum(x) when is_number(x), do: 0 + x
```

`sum(-0.0)` should give `0.0`, because adding zero to minus zero gives zero. It gives `-0.0`. The compiler sees the zero and leaves out the
sum. That is fine for every number but this one. It does the same with a division by one, and there the result is easier to notice:

```elixir
def whole(x) when is_number(x), do: div(x, 1)
```

`whole(1.5)` should raise, and gives `1.5`. With the optimiser switched off both give what the documentation says.

| OTP | `0 + -0.0` | `div(1.5, 1)` | `([1.0] ++ x) === (y ++ x)`, see below |
|-----|-----------|---------------|-----------------------------------------|
| 27.3.4.18, 28.5.0.10, 29.0.4, 29.1.2 | `-0.0`, wrong | `1.5`, wrong | `false`, wrong |
| 29.2.1 | `0.0` | `1.5`, wrong | `false`, wrong |

A proof about the documentation is of no use to someone who runs the code. So at such a place both results are now possible for Sequent, unless
it knows that the number is an integer ([SQ03-R36](../specs/SQ.03-program-meaning.md)). This costs no proof about integers.

### Three more things about the compiler

- For the compiler, `list ++ x` is either a proper list or `x` itself. It forgets the third case, a list that ends in `x`. So
  `([1.0] ++ x) === (y ++ x)` is false when `y` is `[1.0]` and `x` is known to be a tuple, a number or anything else that is no list. Four
  of the five cases were of this kind.
- The fifth claim, about `min` and `max` of a number and a list, holds only without the optimiser. We tried to cut it down to a small
  function, and each smaller one was compiled correctly. So we do not know why.
- Some maps with large keys in a pattern stop the compiler with an error of its own.

Sequent does not follow the first two. They need an improper list, or a comparison between a number and a list, and a rule for them would
cost more than it is worth. When the generator meets one, it compiles the code again without the optimiser, sees that the claim holds, and
reports it apart as `compiler`. That is a decision about effort, and it is on the list of what has to be trusted
([SQ.06](../specs/SQ.06-soundness-gates-and-trust.md)).

### `:erlang.raise/3` can return

Called with a kind that does not exist, it does not raise. It returns `:badarg`. Our model said that it never returns. Nothing in the
documentation of Elixir would have led us there, and it is the kind of hole that makes false things provable: whatever
comes after a call that never returns is true.

### Values that are small and endless

A random loop contained `[r | r]`, where `r` is the result for the rest of the list. For a list with thirty elements this takes thirty small
pieces of memory. But whoever goes through the value goes through a thousand million parts, because each piece is used twice.

Sending such a value to another process copies it as if nothing were shared. Comparing it goes through all of it. Both are one native
operation, which the VM can neither interrupt nor kill. Our limits on time and memory did not help: they stop a process, and this
one could not be stopped. The run just hung.

| Doublings | Sending the value | Comparing two of them |
|----------:|------------------:|----------------------:|
| 20 | 16 ms | 3 ms |
| 24 | 514 ms | 71 ms |
| 26 | 2,253 ms | 266 ms |
| 60 | never | never |

Now a result is measured before it is sent, piece by piece, and counts as "too large" when it is. For a comparison inside the code of the
project there is no such way. There the whole second VM is ended from outside, and a new one takes over ([SQ05-R24](../specs/SQ.05-proof-search.md)).

One detail took a while. A VM with one blocked scheduler still answers simple questions, as long as another scheduler is free. We asked whether it was
alive, it said yes, and we waited forever. Now it gets a question that needs every scheduler.

### Slow claims

The search for equations ran every candidate with a large limit. For a function that takes long this added up to 27 seconds for a
single claim. The limit is now 5,000 reductions for each call, and a function that reaches it three times is left out. In two public sets
of induction problems the same 138 problems are proved as before, in 104 seconds instead of 126.

Then we met a claim that took 164 seconds. The reason was `[r | r]` once more, but this time inside of Sequent. It remembers which calls it
has seen, and compared them with everything that was known about their arguments. Each value has a short name, so now only the names are compared,
and the same claim takes 8 seconds.

## What this does not show

- Random code is not like real code. It has no names, no protocols and no processes. It tells us about mistakes, and nothing about how often Sequent
  will answer in a real project. That is measured in [R.17](R.17-comparing-versions-held-out.md).
- Both ways start from the same reading of the code. If the VM is asked with 2,304 pairs of arguments and none breaks a false claim, a
  wrong proof goes unnoticed.
- The generator writes what we taught it. A form that it does not know is not tried.
- Many claims without a false proof do not show that there is none. The one that we found came after more than 200,000
  claims that had shown nothing.

## Decision

Adopted. Fixed seeds run with every change and take about half a minute. New ones run each night, an hour in all. A seed always gives the same
code, so whatever the night finds can be looked at again in the morning.
