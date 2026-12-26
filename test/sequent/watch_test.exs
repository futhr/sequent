defmodule Sequent.WatchTest do
  use ExUnit.Case, async: true

  alias Sequent.Watch

  doctest Watch

  @moduletag :tmp_dir

  # The time of a file is known to the second. This makes sure that the next writes fall into the same one.
  defp early_in_a_second do
    part = rem(System.os_time(:millisecond), 1000)
    if part > 500, do: Process.sleep(1000 - part)
  end

  test "notices new, changed and deleted files, also below folders", %{tmp_dir: folder} do
    [a, b, c] = for name <- ~w[a.ex deep/er/b.ex deep/c.ex], do: Path.join(folder, name)
    File.mkdir_p!(Path.dirname(b))
    for file <- [a, b], do: File.write!(file, "one")
    seen = Watch.look([folder])

    File.write!(a, "three")
    File.rm!(b)
    File.write!(c, "one")
    assert {changed, now} = Watch.wait([folder], seen)
    assert Enum.sort(changed) == Enum.sort([a, b, c])
    assert now |> Map.keys() |> Enum.sort() == Enum.sort([a, c])
  end

  test "a file that says the same as before did not change", %{tmp_dir: folder} do
    file = Path.join(folder, "a.ex")
    File.write!(file, "one")
    seen = Watch.look([file])
    File.touch!(file, System.os_time(:second) - 100)
    assert Watch.changed(seen, Watch.look([file], seen)) == []
  end

  test "a second change within a second is seen, and gets a time by which Mix sees it too", %{
    tmp_dir: folder
  } do
    file = Path.join(folder, "a.ex")
    early_in_a_second()
    File.write!(file, "x > 1")
    before = Watch.look([file])
    File.write!(file, "x < 1")
    now = Watch.look([file], before)
    {time, _, _} = now[file]
    assert {^time, 5, _} = before[file]
    assert Watch.changed(before, now) == [file]

    assert Watch.renew([file], before, now) == :ok
    assert File.stat!(file, time: :posix).mtime > time
    assert Watch.changed(now, Watch.look([file], now)) == []
  end

  test "a file that can be told apart keeps its time", %{tmp_dir: folder} do
    file = Path.join(folder, "a.ex")
    File.write!(file, "one")
    File.touch!(file, 1_700_000_000)
    now = Watch.look([file])
    assert Watch.renew([file], %{file => {1_600_000_000, 3, "other"}}, now) == :ok
    assert File.stat!(file, time: :posix).mtime == 1_700_000_000
  end
end
