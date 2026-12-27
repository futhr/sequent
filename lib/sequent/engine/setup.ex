defmodule Sequent.Engine.Setup do
  @moduledoc """
  Downloads the pinned programs into the user's cache.

  This is the only part of Sequent that uses the network, and it runs only when someone calls
  `mix sequent.setup`. An archive is unpacked only after its digest was checked, and the program
  inside is checked again before it gets its final name.
  """

  alias Sequent.Engine
  alias Sequent.Engine.Command
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session
  alias Sequent.Message

  @type outcome :: {Pinned.program(), :already_there | :installed, Path.t()}
  @type fetch :: (String.t() -> {:ok, binary()} | {:error, term()})

  @doc """
  Installs every program that is missing.

  Pass `fetch:` to supply the archives in another way, for example from a mirror. Digests are checked
  all the same.
  """
  @spec run(keyword()) :: {:ok, [outcome()]} | {:error, String.t()}
  def run(opts \\ []) do
    fetch = Keyword.get(opts, :fetch, &download/1)

    with {:ok, target} <- target() do
      Pinned.programs()
      |> Enum.reverse()
      |> Enum.reduce_while({:ok, []}, fn program, {:ok, done} ->
        case install(program, target, fetch) do
          {:ok, outcome} -> {:cont, {:ok, [outcome | done]}}
          {:error, message} -> {:halt, {:error, message}}
        end
      end)
    end
  end

  @doc """
  Lets the engine prove something small, and the checker check that proof. The right program can still fail to start, for
  example because the system forbids it. Options are those of `Sequent.Engine.Session.new/1`.
  """
  @spec try_out(keyword()) :: :ok | {:error, String.t()}
  def try_out(opts \\ []) do
    problem = "(set-logic ALL)\n(declare-const x Int)\n(assert (< x x))\n(check-sat)\n"

    case Session.new(opts) do
      {:ok, session} ->
        {outcome, session} = Engine.prove(session, problem)
        Session.stop(session)
        worked(outcome)

      {:error, problem} ->
        {:error, Pinned.explain(problem)}
    end
  end

  defp worked(:proved), do: :ok
  defp worked(:open), do: {:error, "The prover does not find a proof that it should find."}
  defp worked(outcome), do: {:error, Message.failure(outcome)}

  defp target do
    with {:error, problem} <- Pinned.target(), do: {:error, Pinned.explain(problem)}
  end

  defp install(program, target, fetch) do
    path = Pinned.cached_path(program, target)
    release = Pinned.release(program, target)

    if File.regular?(path) and Pinned.digest(File.read!(path)) == release.digest do
      {:ok, {program, :already_there, path}}
    else
      with {:ok, archive} <- fetch(fetch, release.url),
           :ok <- expect(archive, release.archive, "the archive #{release.url}"),
           {:ok, bytes} <- unpack(archive, release.member),
           :ok <- expect(bytes, release.digest, "#{program} inside #{release.url}") do
        store(bytes, path)
        {:ok, {program, :installed, path}}
      end
    end
  end

  defp fetch(fetch, url) do
    case fetch.(url) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, reason} -> {:error, "could not download #{url}: #{reason(reason)}"}
    end
  end

  defp reason(:no_certificates) do
    "this system has no root certificates, so it cannot tell who it is talking to. " <>
      "Install them. The package is often called ca-certificates"
  end

  defp reason(other), do: inspect(other)

  defp expect(bytes, digest, what) do
    case Pinned.digest(bytes) do
      ^digest -> :ok
      other -> {:error, "#{what} has digest #{other}, expected #{digest}. Nothing was installed"}
    end
  end

  defp unpack(archive, member) do
    only = fn {:zip_file, name, _, _, _, _} -> List.to_string(name) == member end

    case :zip.unzip(archive, [:memory, file_filter: only]) do
      {:ok, [{_, bytes}]} -> {:ok, bytes}
      _ -> {:error, "#{member} was not found in the archive"}
    end
  end

  # Written under another name first, so that a half-written file never looks installed.
  defp store(bytes, path) do
    File.mkdir_p!(Path.dirname(path))
    temporary = "#{path}.#{Command.unused_name()}"
    File.write!(temporary, bytes)
    File.chmod!(temporary, 0o755)
    File.rename!(temporary, path)
  end

  @doc false
  @spec download(String.t()) :: {:ok, binary()} | {:error, term()}
  def download(url) do
    {:ok, _} = Application.ensure_all_started([:inets, :ssl])
    download(url, :public_key.cacerts_get())
  rescue
    ErlangError -> {:error, :no_certificates}
  end

  defp download(url, certificates) do
    tls = [
      verify: :verify_peer,
      cacerts: certificates,
      depth: 4,
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
    ]

    request = {String.to_charlist(url), [{~c"user-agent", ~c"sequent-setup"}]}
    options = [ssl: tls, timeout: 300_000, connect_timeout: 15_000, autoredirect: true]

    case :httpc.request(:get, request, options, body_format: :binary) do
      {:ok, {{_, 200, _}, _, body}} -> {:ok, body}
      {:ok, {{_, status, _}, _, _}} -> {:error, {:http_status, status}}
      {:error, reason} -> {:error, reason}
    end
  end
end
