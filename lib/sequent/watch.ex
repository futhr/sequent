defmodule Sequent.Watch do
  @moduledoc """
  Notices that files changed.

  It looks at them again and again. That needs no program for each operating system, and for the sources of a project one look
  takes a few milliseconds.

  The time of a file is only known to the second. So for a file that was written just now, the contents are compared too. Mix
  compares the time and the size, and would miss a second change within the same second when the size stays the same. `renew/3`
  helps it.
  """

  @typedoc "What is known about each file: when it was written, how long it is, and a digest of what is in it."
  @type seen :: %{Path.t() => {integer(), non_neg_integer(), binary()}}

  # Between two looks. When a look takes long, the pause grows, so that watching costs next to nothing.
  @pause 100
  @share 20
  # Several files are often written at once, for example by Git.
  @settle 30

  @doc "Looks at files, and at everything below folders. `before` is what was seen last."
  @spec look([Path.t()], seen()) :: seen()
  def look(paths, before \\ %{}) do
    now = System.os_time(:second)

    for path <- paths,
        file <- files(path),
        {:ok, %{type: :regular, mtime: time, size: size}} <- [File.stat(file, time: :posix)],
        digest = digest(file, before[file], {time, size}, now),
        into: %{},
        do: {file, {time, size, digest}}
  end

  defp files(path), do: if(File.dir?(path), do: Path.wildcard(path <> "/**/*"), else: [path])

  defp digest(_, {time, size, digest}, {time, size}, now) when time < now - 1, do: digest

  # A file that is gone again by now counts as changed.
  defp digest(file, _, _, _) do
    case File.read(file) do
      {:ok, contents} -> :crypto.hash(:sha256, contents)
      {:error, _} -> <<>>
    end
  end

  @doc """
  The files that are new, gone or have other contents.

      iex> before = %{"a.ex" => {1, 3, "x"}, "b.ex" => {1, 3, "y"}, "c.ex" => {1, 3, "z"}}
      iex> now = %{"a.ex" => {9, 3, "x"}, "b.ex" => {1, 3, "changed"}, "d.ex" => {9, 3, "z"}}
      iex> Sequent.Watch.changed(before, now)
      ["b.ex", "c.ex", "d.ex"]
  """
  @spec changed(seen(), seen()) :: [Path.t()]
  def changed(before, now) do
    before
    |> Map.merge(now)
    |> Map.keys()
    |> Enum.filter(&(contents(before[&1]) != contents(now[&1])))
    |> Enum.sort()
  end

  defp contents(nil), do: nil
  defp contents({_, _, digest}), do: digest

  @doc "Waits until something is different from what was seen last. Gives the names of these files, and what is seen now."
  @spec wait([Path.t()], seen()) :: {[Path.t()], seen()}
  def wait(paths, before) do
    {time, now} = :timer.tc(fn -> look(paths, before) end, :millisecond)

    case changed(before, now) do
      [] ->
        Process.sleep(max(@pause, @share * time))
        wait(paths, now)

      _ ->
        now = settled(paths, now)
        {changed(before, now), now}
    end
  end

  defp settled(paths, seen) do
    Process.sleep(@settle)
    now = look(paths, seen)
    if changed(seen, now) == [], do: now, else: settled(paths, now)
  end

  @doc """
  Gives a new time to the files whose change could not be seen from their time and size. This waits for the next second.
  """
  @spec renew([Path.t()], seen(), seen()) :: :ok
  def renew(changed, before, now) do
    hidden =
      for file <- changed,
          {{time, size, _}, {time, size, _}} <- [{before[file], now[file]}],
          do: {file, time}

    for {file, time} <- hidden do
      later(time)

      # Mix does the same when it needs a file compiled again. If the file is gone, that is the next change.
      _ = File.touch(file, System.os_time(:second))
    end

    :ok
  end

  defp later(time) do
    now = System.os_time(:millisecond)
    # A time in the future would never be reached, and Mix sets it to the present anyway.
    if div(now, 1000) == time, do: Process.sleep(1000 - rem(now, 1000))
  end
end
