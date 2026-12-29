defmodule Sequent.ReadingTest do
  @moduledoc """
  Reads each function of the standard library and compares that with what it does. `bench/reading.exs` does the same with more calls.
  """
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Test.Reading

  @moduletag :soundness

  setup_all do
    program = Program.new()
    %{program: program, functions: Reading.functions(program)}
  end

  for part <- 0..3 do
    test "nothing that is read about the library contradicts it, part #{part}", %{
      program: program,
      functions: functions
    } do
      compared =
        for function <- functions |> Enum.drop(unquote(part)) |> Enum.take_every(4),
            one <- Reading.compare(program, function, 3, 1),
            do: {function, one}

      wrong = for {function, %{verdict: {:wrong, _}} = one} <- compared, do: {function, one}
      assert wrong == []

      # The comparison means something only if it would see a wrong result. For these shares it does.
      for {how, share} <- [model: 0.5, code: 0.3, known: 0.3] do
        noticed =
          for {_, %{how: ^how, noticed?: noticed?}} when noticed? != nil <- compared, do: noticed?

        assert length(noticed) > 100
        assert Enum.count(noticed, & &1) / length(noticed) > share
      end
    end
  end
end
