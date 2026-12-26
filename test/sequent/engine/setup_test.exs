defmodule Sequent.Engine.SetupTest do
  use ExUnit.Case, async: false

  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Setup

  setup do
    folder = Path.join(System.tmp_dir!(), "sequent-setup-#{System.unique_integer([:positive])}")
    File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf!(folder) end)
    {:ok, folder: folder}
  end

  test "every supported system has both programs, with full digests" do
    assert length(Pinned.targets()) == 4

    for program <- Pinned.programs(), target <- Pinned.targets() do
      release = Pinned.release(program, target)
      assert release.url =~ Pinned.version(program)
      assert release.archive =~ ~r/^[0-9a-f]{64}$/ and release.digest =~ ~r/^[0-9a-f]{64}$/
    end
  end

  test "systems are recognised by what the VM reports" do
    assert Pinned.target({:unix, :darwin}, "aarch64-apple-darwin25.0.0") ==
             {:ok, {:macos, :arm64}}

    assert Pinned.target({:unix, :linux}, "x86_64-pc-linux-gnu") == {:ok, {:linux, :x86_64}}
    assert Pinned.target({:unix, :linux}, "aarch64-unknown-linux-gnu") == {:ok, {:linux, :arm64}}
    assert {:error, problem} = Pinned.target({:win32, :nt}, "win32")
    assert Pinned.explain(problem) =~ "Supported: macOS and Linux"
  end

  test "an archive or program with another digest is not installed", %{folder: folder} do
    System.put_env("SEQUENT_CACHE", folder)
    on_exit(fn -> System.delete_env("SEQUENT_CACHE") end)

    assert {:error, message} = Setup.run(fetch: fn _ -> {:ok, "not the archive"} end)
    assert message =~ "Nothing was installed"
    assert {:error, message} = Setup.run(fetch: fn _ -> {:error, :nxdomain} end)
    assert message =~ "could not download"
    assert {:error, message} = Setup.run(fetch: fn _ -> {:error, :no_certificates} end)
    assert message =~ "ca-certificates"
    assert File.ls!(folder) == []
  end

  test "a program with another digest is never used", %{folder: folder} do
    other = Path.join(folder, "cvc5")
    File.write!(other, "#!/bin/sh\necho unsat\n")
    System.put_env("SEQUENT_CVC5", other)
    on_exit(fn -> System.delete_env("SEQUENT_CVC5") end)

    assert {:error, {:wrong_digest, :cvc5, ^other} = problem} = Pinned.locate(:cvc5)
    assert Pinned.explain(problem) =~ "SEQUENT_CVC5"

    System.put_env("SEQUENT_CVC5", Path.join(folder, "nothing"))
    assert Pinned.locate(:cvc5) == {:error, {:missing, :cvc5}}
  end
end
