defmodule Sequent.Engine.Pinned do
  @moduledoc """
  The exact programs that Sequent uses, and where to find them.

  cvc5 answers questions and writes proofs. Ethos checks those proofs. Both are separate
  programs, pinned by version and by the SHA-256 digest of the program file. A program with
  another digest is never started, wherever it comes from.

  A program is looked up in this order:

    1. the environment variable `SEQUENT_CVC5` or `SEQUENT_ETHOS`, for a copy that you manage;
    2. the cache that `mix sequent.setup` fills: `SEQUENT_CACHE`, or a `sequent` folder in the user's
       cache directory.
  """

  @typedoc "`:cvc5` searches and writes proofs. `:ethos` checks them."
  @type program :: :cvc5 | :ethos
  @typedoc "A system for which there is an official release."
  @type target :: {:macos | :linux, :arm64 | :x86_64}
  @typedoc "Where a release is, which file in it is the program, and the digests of both."
  @type release :: %{
          url: String.t(),
          archive: String.t(),
          member: String.t(),
          digest: String.t()
        }
  @typedoc "Why a program cannot be used. `explain/1` puts it into words."
  @type problem ::
          {:missing, program()}
          | {:wrong_digest, program(), Path.t()}
          | {:unsupported_system, String.t()}

  @versions %{cvc5: "1.5.0", ethos: "0.3.0"}

  @cvc5 "https://github.com/cvc5/cvc5/releases/download/cvc5-1.5.0/"
  @ethos "https://github.com/cvc5/ethos/releases/download/ethos-0.3.0/"

  @releases %{
    {:cvc5, {:linux, :arm64}} => %{
      url: @cvc5 <> "cvc5-Linux-arm64-static.zip",
      archive: "c45433d352b5ca1af8ccbccd222cc2e2fa4e7b0d83a7a86372e02e2d49883f7e",
      member: "cvc5-Linux-arm64-static/bin/cvc5",
      digest: "6436b0db44c983c671137059e35eace44b744095d0a0ae9953f936300103e85d"
    },
    {:cvc5, {:linux, :x86_64}} => %{
      url: @cvc5 <> "cvc5-Linux-x86_64-static.zip",
      archive: "1627d6a1debbb64d1f7ae3659233d8e14e1ac53db22c1f4e5663da8972ddd6a6",
      member: "cvc5-Linux-x86_64-static/bin/cvc5",
      digest: "f8ddc08a292b0d21ff0ec68371c742c14abe09df3a118ba913ec7e47459b602c"
    },
    {:cvc5, {:macos, :arm64}} => %{
      url: @cvc5 <> "cvc5-macOS-arm64-static.zip",
      archive: "6958a0816f2dffda05ba1fa576e4614fceeaf58651132c5e5100860f304694de",
      member: "cvc5-macOS-arm64-static/bin/cvc5",
      digest: "01df574e56dd007d8752fc493c1a0297f72e999d56310592e3537ca6b04f476a"
    },
    {:cvc5, {:macos, :x86_64}} => %{
      url: @cvc5 <> "cvc5-macOS-x86_64-static.zip",
      archive: "5eafe31654d60024bc8c125241a21ed815acffcf996cbadb894530773e9637c1",
      member: "cvc5-macOS-x86_64-static/bin/cvc5",
      digest: "c78474dc9f93b7611dfa32ebf5f62c2881f3a70ada72278a5e56c888872c0354"
    },
    {:ethos, {:linux, :arm64}} => %{
      url: @ethos <> "ethos-linux-arm64.zip",
      archive: "c70e073689ab985086a15d102a136a836dfc6e5b23324be90bd3ee0c3b971165",
      member: "ethos",
      digest: "8f50e7e83f5ebd3ef17dca2d35a2f40bb4c4def56a1e3089570794136441c4e7"
    },
    {:ethos, {:linux, :x86_64}} => %{
      url: @ethos <> "ethos-linux-x86_64.zip",
      archive: "b275223b2823b30117c9ad8a8080470634d48920c13d5b807f338c919242dcf8",
      member: "ethos",
      digest: "9aa25970c7a894a6fe9a6c0696c6d4c646e82bafd43548992e726a21bafffe63"
    },
    {:ethos, {:macos, :arm64}} => %{
      url: @ethos <> "ethos-macOS-arm64.zip",
      archive: "676c89c4fefb9ae9d70ca21794c9e2e9f3eaa17548092c6c53f4262280f6cc18",
      member: "ethos",
      digest: "f62fb52f6964e03a31ba2058b6a1383ae0502648288879acb06b35352099baf3"
    },
    {:ethos, {:macos, :x86_64}} => %{
      url: @ethos <> "ethos-macOS-x86_64.zip",
      archive: "a2ca4de6d28c04973e1a50ff63520246fd4019ad2d809526b208e792bb2bd19a",
      member: "ethos",
      digest: "254a896429062b2be1979a1e400475ce4f92363e27d6f1b8bc03f48021a70a7b"
    }
  }

  @variables %{cvc5: "SEQUENT_CVC5", ethos: "SEQUENT_ETHOS"}

  @doc "The pinned version of a program."
  @spec version(program()) :: String.t()
  def version(program), do: Map.fetch!(@versions, program)

  @doc "Every program that Sequent needs."
  @spec programs() :: [program()]
  def programs, do: [:cvc5, :ethos]

  @doc "The systems for which releases are pinned."
  @spec targets() :: [target()]
  def targets, do: @releases |> Map.keys() |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()

  @doc "The release of a program for a system."
  @spec release(program(), target()) :: release()
  def release(program, target), do: Map.fetch!(@releases, {program, target})

  @doc "The system that this VM runs on."
  @spec target() :: {:ok, target()} | {:error, problem()}
  def target do
    architecture = :system_architecture |> :erlang.system_info() |> List.to_string()
    target(:os.type(), architecture)
  end

  @doc "The system with this operating system and architecture, as the VM reports them."
  @spec target({atom(), atom()}, String.t()) :: {:ok, target()} | {:error, problem()}
  def target(os, architecture) do
    with {:ok, system} <- system(os), {:ok, cpu} <- cpu(architecture) do
      {:ok, {system, cpu}}
    else
      :error -> {:error, {:unsupported_system, architecture}}
    end
  end

  defp system({:unix, :darwin}), do: {:ok, :macos}
  defp system({:unix, :linux}), do: {:ok, :linux}
  defp system(_), do: :error

  defp cpu("aarch64" <> _), do: {:ok, :arm64}
  defp cpu("arm64" <> _), do: {:ok, :arm64}
  defp cpu("arm-apple" <> _), do: {:ok, :arm64}
  defp cpu("x86_64" <> _), do: {:ok, :x86_64}
  defp cpu("amd64" <> _), do: {:ok, :x86_64}
  defp cpu(_), do: :error

  @doc "The file in the cache where `mix sequent.setup` puts a program."
  @spec cached_path(program(), target()) :: Path.t()
  def cached_path(program, {system, cpu}) do
    folder = "#{program}-#{version(program)}-#{system}-#{cpu}"
    root = System.get_env("SEQUENT_CACHE") || :filename.basedir(:user_cache, ~c"sequent")
    Path.join([root, folder, "#{program}"])
  end

  @doc """
  Finds a program and checks its digest.

  The digest is computed once for each file in a VM, and again when the file changes.
  """
  @spec locate(program()) :: {:ok, Path.t()} | {:error, problem()}
  def locate(program) do
    with {:ok, target} <- target() do
      path = System.get_env(@variables[program]) || cached_path(program, target)
      expected = release(program, target).digest

      case digest_of_file(path) do
        nil -> {:error, {:missing, program}}
        ^expected -> {:ok, path}
        _ -> {:error, {:wrong_digest, program, path}}
      end
    end
  end

  @doc "Describes what is wrong, and what to do about it."
  @spec explain(problem()) :: String.t()
  def explain({:missing, program}) do
    "#{program} #{version(program)} is not installed. Run `mix sequent.setup` once"
  end

  def explain({:wrong_digest, program, path}) do
    "#{path} is not the pinned build of #{program} #{version(program)}. " <>
      "Run `mix sequent.setup`, or unset #{@variables[program]}"
  end

  def explain({:unsupported_system, architecture}) do
    "There is no pinned prover for #{architecture}. Supported: macOS and Linux on arm64 and x86_64"
  end

  @doc "SHA-256 of some bytes, in lower-case hexadecimal."
  @spec digest(iodata()) :: String.t()
  def digest(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  # `nil` when there is no such file.
  defp digest_of_file(path) do
    with {:ok, info} <- :file.read_file_info(path, [:raw, time: :posix]),
         %File.Stat{type: :regular} = stat <- File.Stat.from_record(info),
         do: digest_of_file(path, {__MODULE__, path, stat.size, stat.mtime, stat.inode}),
         else: (_ -> nil)
  end

  defp digest_of_file(path, key) do
    case :persistent_term.get(key, nil) do
      nil ->
        digest = path |> File.read!() |> digest()
        :persistent_term.put(key, digest)
        digest

      digest ->
        digest
    end
  end
end
