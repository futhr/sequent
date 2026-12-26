defmodule Sequent.PeerTest do
  use ExUnit.Case, async: true

  alias Sequent.Peer
  alias Sequent.Peer.Keeper
  alias Sequent.Test.Blocking

  @paths ["_build/test/lib/sequent/ebin"]
  @double {{Blocking, :double, 1}, [[1], [2], [3]]}
  @doubled [{:returned, 2}, {:returned, 4}, {:returned, 6}]
  @same {{Blocking, :same?, 1}, [[3], [60]]}

  setup do
    {:ok, peer} = Peer.start(@paths, patience: 1_500)
    on_exit(fn -> if Process.alive?(peer.keeper), do: Peer.stop(peer) end)
    %{peer: peer, os_pid: Keeper.os_pid(peer.keeper)}
  end

  test "a result that is small only because its parts are shared does not come back", %{
    peer: peer
  } do
    assert Peer.run(peer, [{{Blocking, :tree, 1}, [[2], [100]]}]) == [
             [{:returned, {{[], []}, {[], []}}}, :limit]
           ]
  end

  test "a VM that a call has blocked is ended, and the others get their answers", %{
    peer: peer,
    os_pid: first
  } do
    twin = Peer.add(peer, [{:peer_test_added, added()}])
    assert twin == [:peer_test_added]

    # Several use the VM at the same time, and one of them blocks it.
    answers =
      [[@double], [@same], [@double, @same, @double], [@double]]
      |> Enum.map(&Task.async(fn -> Peer.run(peer, &1) end))
      |> Task.await_many(:infinity)

    stopped = [:limit, :limit]
    assert Enum.at(answers, 0) == [@doubled]
    assert Enum.at(answers, 2) |> Enum.map(&length/1) == [3, 2, 3]
    assert [@doubled, _, @doubled] = Enum.at(answers, 2)
    assert Enum.at(answers, 3) == [@doubled]
    # If the VM could still say which call it was, the one before it keeps its result.
    assert Enum.at(answers, 1) in [[stopped], [[{:returned, true}, :limit]]]

    # The first one is gone, and what was loaded is there in the new one.
    assert Keeper.os_pid(peer.keeper) != first
    refute running?(first)
    assert Peer.run(peer, [{{:peer_test_added, :one, 0}, [[]]}]) == [[{:returned, 1}]]
  end

  test "a blocked VM is ended when it is stopped", %{peer: peer, os_pid: os_pid} do
    spawn(fn -> Peer.run(peer, [@same]) end)
    Process.sleep(300)
    Peer.stop(peer)
    refute running?(os_pid)
  end

  defp running?(os_pid) do
    # The system may need a moment to clean up.
    Enum.reduce_while(1..20, true, fn _, _ ->
      case System.cmd("/bin/sh", ["-c", "kill -0 $1", "sh", "#{os_pid}"], stderr_to_stdout: true) do
        {_, 0} -> Process.sleep(100) && {:cont, true}
        _ -> {:halt, false}
      end
    end)
  end

  defp added do
    forms = [
      {:attribute, 1, :module, :peer_test_added},
      {:attribute, 1, :export, [one: 0]},
      {:function, 1, :one, 0, [{:clause, 1, [], [], [{:integer, 1, 1}]}]}
    ]

    {:ok, _, binary} = :compile.forms(forms)
    binary
  end
end
