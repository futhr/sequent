---
sequent:
  id: "R.21"
  topic: "What can be said about a regular expression"
  category: research
  status: complete
  created: "2026-12-27"
  updated: "2026-12-27"
  decision: adopted
  tags: ["regular expressions", "soundness", "measurement", "versions"]
---

# R.21 - What can be said about a regular expression

## Summary

Nearly every Elixir program has regular expressions, and Sequent does not look into which texts they match. It still says two things about
them: that `Regex.run/2` and the others return, and that the same expression gives the same result. Both turned out to be wrong in some
cases. This note says how that was found, and what is promised now.

## Two expressions are never equal

Since Erlang/OTP 28 a compiled expression is a reference. So `~r/a/ == ~r/a/` is false, and it was true before. We found this by putting
the real result of 582 library functions in the place of the unknown one and looking for contradictions
([SQ.12](../specs/SQ.12-benchmarks-and-conformance.md)). Until then Sequent proved `~r/a/ == ~r/a/`, although it is false.

Now each expression is something new each time that it is made, on every version of Erlang/OTP.

## The same expression has different bytes

On OTP 27 an expression is a tuple with the bytes that PCRE made. When the groups have names of different length, PCRE leaves the rest of
each shorter name as it was in memory. Measured with 20,000 random expressions, each compiled twice: 248 pairs differ, and only in these places.

So a module that was compiled again, without any change, looked edited: in 29 of 30 attempts. These bytes are now left out.

## Not every expression comes to an end

PCRE counts its steps and gives up after ten million. Up to Elixir 1.20.4 this counted as "no match", without a word. Since 1.20.5 it raises a
`SystemLimitError`. We measured how long a text has to be, on OTP 27 and on OTP 29:

| Expression | Text | Shortest length, of those tried |
|------------|------|--------------------------------|
| `^(a+)+$` | `aaa…a!` | 30 |
| `^\s*(.*?)\s*$` | spaces, then `x`, a new line and `y` | 1,000 |
| `^[^@\s]+@[^@\s]+\.[^@\s]+$` | `a@a.a.a…a.` and a space | 10,000 |
| `^\w+$`, `\s+`, `^\d+-\d+-\d+$`, `(ab)*c` | the hardest that we know | never, up to 10,000 |

The second and the third are not exotic. The third is how many programs check an e-mail address.

### Which ones do

An expression is safe if the next character decides, at each repetition and at each choice, which way to go. Then PCRE goes through the
text once, and going back costs one step for each character. This is decided from the expression alone:

- `^\d+-\d+$` is safe. After a digit comes another digit or a `-`, never both.
- `^(\w+)=(.*)$` is safe too. `(.+)@(.+)$` is not: each `@` can be the one in the middle, and for each of them the rest is read again.
- One such open repetition is fine, if none follows after which something can fail: `(.*): (.*)`.
- What we do not understand is not safe. That is look-around, `\1`, `(?i)` inside of the expression, and the options `x` and `u`.

### How sure is that?

PCRE lets us set the limit. So the claim can be measured: a safe expression never needs more than 100 steps for each character.

| Random expressions | PCRE of | Called safe | More than 100 steps for each character |
|--------------------|---------|-------------|-----------------------------------------|
| 953,999 | OTP 29 | 379,522 | 0 |
| 1,065,999 | OTP 27 | 424,027 | 0 |

Each was tried with 20 texts of up to 400 characters. Most of them are written from the expression: it matches as much as possible, in as many
ways as possible, and then something comes that does not fit. More than half of the expressions that are not called safe did need more
steps, so the texts are hard enough.

They have to be. With simpler texts the first version of the rule passed 300,000 expressions. Then one in 73,000 failed,
`^a{0,4}a+?(?:(a){2,},+)+`: its last group has to come once, and can fail after a repetition inside of it. The harder texts found a second one within
two minutes. The rule had counted in how many ways a text can be read, and not what each way costs. Now it counts steps. New
expressions are tried each night: `bench/expressions.exs`.

Of 24 expressions that are common in programs, 21 are safe. All expressions inside of the functions that Sequent believes to return are
safe as well: there are two, both behind `URI.parse/1`.

## Decision

- A call with a safe expression returns. With 100 steps for each character it takes a text of 100,000 characters to get to the limit, and
  that counts as a limit of the VM, like running out of memory.
- For all others the answer is `proved_if`, with the condition that this call returns. The guide says what to do.
- The answer is the same for all versions of Elixir. A silent "no match" for a text that does match is no better than an error.
