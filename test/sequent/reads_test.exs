defmodule Sequent.ReadsTest do
  use ExUnit.Case, async: true

  alias Sequent.Reads

  doctest Sequent.Reads

  test "notes from inside stay inside" do
    {_, notes} =
      Reads.collect(fn ->
        Reads.note({:file, Outside, nil})
        {_, inside} = Reads.collect(fn -> Reads.note({:file, Inside, nil}) end)
        assert inside == %{{:file, Inside, nil} => true}
      end)

    assert notes == %{{:file, Outside, nil} => true}
  end

  test "whoever catches something has looked at the same things" do
    {_, notes} =
      Reads.collect(fn ->
        catch_throw(Reads.collect(fn -> Reads.note(:ran) && throw(:out) end))
      end)

    assert notes == %{ran: true}
  end

  test "without a collection there is nothing to note" do
    assert Reads.note(:ran) == :ok
    assert Reads.collect(fn -> :nothing end) == {:nothing, %{}}
  end
end
