# Compile each Elixir cell separately, with the variables and environment of its predecessor.
[path] = System.argv()
env = Code.env_for_eval(file: Path.expand(path))
cells = Regex.scan(~r/^```elixir\n(.*?)^```$/ms, File.read!(path))

{result, _, _} =
  Enum.reduce(cells, {nil, [], env}, fn [_, cell], {_, binding, env} ->
    Code.eval_quoted_with_env(Code.string_to_quoted!(cell), binding, env)
  end)

IO.inspect(result)
