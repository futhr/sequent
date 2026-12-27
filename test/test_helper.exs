# A rejected proof leaves its files behind for whoever looks into it. Those of the tests go away together.
temporary = Path.join(System.tmp_dir!(), "sequent-tests-#{Sequent.Engine.Command.unused_name()}")
File.mkdir!(temporary)
System.put_env("TMPDIR", temporary)
ExUnit.after_suite(fn _ -> File.rm_rf!(temporary) end)

# This limit is only for a test that is stuck. Many tests are large, and a slow machine needs longer for them.
ExUnit.start(exclude: [:slow], capture_log: true, timeout: 300_000)
