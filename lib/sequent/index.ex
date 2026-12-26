defmodule Sequent.Index do
  @moduledoc """
  What a module of the project can reach, so that it is known which answers a change can touch.

  A module reaches the modules that it names, and those that these name. Names in the code, in `@spec`s and in types all
  count, also inside constants. That is more than a module uses, so an answer may be looked for again without need. It is never
  taken for current when something below it changed.

  Two things need care:

    * Nobody names the implementation of a protocol. It runs only for its own type, so one for a struct of the project
      belongs to what this struct reaches. Every other one belongs to what every module reaches.
    * A program can put a name together while it runs. Sequent reads a call of such a module as an unknown, and never runs
      code that makes one. No answer depends on what is behind it.

  What is known about a module is kept in a `Sequent.Store` under the digest of its `.beam` file. A file that did not
  change is not read again.
  """

  alias Sequent.Contract
  alias Sequent.Reader
  alias Sequent.Store

  @enforce_keys [:modules, :beams, :base, :implementations]
  defstruct [:modules, :beams, :base, :implementations]

  @typedoc """
  About one module: a digest of its `.beam` file, its source file, all atoms in its code, the type for which it implements a
  protocol, whether it says `use Sequent`, and whether it has a `@requires`.
  """
  @type about :: %{
          digest: binary(),
          file: String.t() | nil,
          atoms: [atom()],
          implements: {:for, module() | nil} | nil,
          written: boolean(),
          requires: boolean()
        }

  @typedoc """
  The modules of the project, the contents of their `.beam` files, and a digest of all that does not belong to the project:
  packages, languages, and Sequent. `implementations` has those for each struct of the project, and all others under `nil`.
  """
  @type t :: %__MODULE__{
          modules: %{module() => about()},
          beams: %{module() => binary()},
          base: binary(),
          implementations: %{(module() | nil) => [module()]}
        }

  @doc """
  Looks at the compiled modules of a project. `beams` are the contents of their files, and `folders` have the compiled packages.
  """
  @spec new([binary()], [Path.t()], Store.t() | nil) :: t()
  def new(beams, folders, store) do
    found =
      beams
      |> Task.async_stream(&about(&1, store), timeout: :infinity)
      |> Enum.zip(beams)
      |> Enum.flat_map(fn {{:ok, found}, beam} ->
        for {module, about} <- found, do: {module, about, beam}
      end)

    modules = Map.new(found, fn {module, about, _} -> {module, about} end)

    implementations =
      for {module, %{implements: {:for, type}}} <- modules,
          do: {if(is_map_key(modules, type), do: type), module}

    %__MODULE__{
      modules: modules,
      beams: Map.new(found, fn {module, _, beam} -> {module, beam} end),
      base: base(folders),
      implementations: Enum.group_by(implementations, &elem(&1, 0), &elem(&1, 1))
    }
  end

  defp about(beam, store) do
    digest = Store.key(beam)
    key = Store.key(["module ", digest])

    with :error <- Store.fetch_term(store, key),
         {:ok, read} <- Reader.beam(beam) do
      about = %{
        digest: digest,
        file: read.file,
        atoms: atoms(read),
        implements: implements(read.clauses[{:__impl__, 1}]),
        written: Contract.written?(read),
        requires: Contract.requires?(read)
      }

      Store.put_term(store, key, {read.module, about})
      [{read.module, about}]
    else
      {:ok, known} -> [known]
      {:error, _} -> []
    end
  end

  defp implements(nil), do: nil

  defp implements(clauses) do
    {:for,
     Enum.find_value(clauses, fn {_, arguments, _, body} ->
       if arguments == [:for] and is_atom(body), do: body
     end)}
  end

  # The digest says when a module changed. This is only about names, so what holds them does not matter.
  defp atoms(read) do
    {read.clauses, read.specs, read.types} |> collect(%{}) |> Map.keys() |> Enum.sort()
  end

  defp collect(atom, found) when is_atom(atom), do: Map.put(found, atom, true)
  defp collect([head | tail], found), do: collect(tail, collect(head, found))
  defp collect(tuple, found) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> collect(found)
  defp collect(map, found) when is_map(map), do: map |> :maps.to_list() |> collect(found)
  defp collect(_, found), do: found

  @doc "A digest of all that an answer depends on and that is not code of the project. `folders` have the compiled packages."
  @spec base([Path.t()]) :: binary()
  def base(folders) do
    own = Application.app_dir(:sequent, "ebin")

    files =
      [own | folders]
      |> Enum.uniq()
      |> Task.async_stream(&folder/1, timeout: :infinity)
      |> Enum.map(fn {:ok, digest} -> digest end)
      |> Enum.sort()

    languages = for app <- [:elixir, :stdlib, :kernel], do: Application.spec(app, :vsn)
    vm = for item <- [:version, :otp_release, :system_architecture], do: :erlang.system_info(item)
    Store.key(:erlang.term_to_binary({files, languages, vm, System.build_info()}))
  end

  defp folder(folder) do
    files = folder |> Path.join("*.beam") |> Path.wildcard() |> Enum.sort()
    Store.key(for file <- files, do: [Path.basename(file), 0, Store.key(File.read!(file))])
  end

  @doc "The modules of the project that these can reach, themselves included, in alphabetical order."
  @spec reach(t(), [module()]) :: [module()]
  def reach(index, modules),
    do: reach(index, modules ++ Map.get(index.implementations, nil, []), %{})

  defp reach(_, [], seen), do: seen |> Map.keys() |> Enum.sort()

  defp reach(index, [module | rest], seen) do
    if is_map_key(seen, module) or not is_map_key(index.modules, module) do
      reach(index, rest, seen)
    else
      named = for atom <- index.modules[module].atoms, is_map_key(index.modules, atom), do: atom
      implementations = Map.get(index.implementations, module, [])
      reach(index, implementations ++ named ++ rest, Map.put(seen, module, true))
    end
  end

  @doc """
  A digest of everything that an answer about a module can depend on, as far as it is code. `question` is what else it
  depends on, such as the options.
  """
  @spec key(t(), module(), term()) :: Store.key()
  def key(index, module, question) do
    reached =
      for name <- reach(index, [module]), do: {name, index.modules[name].digest}

    Store.key(:erlang.term_to_binary({:about, question, module, reached, index.base}))
  end
end
