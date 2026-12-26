# This limit is only for a test that is stuck. Many tests are large, and a slow machine needs longer for them.
ExUnit.start(exclude: [:slow], capture_log: true, timeout: 300_000)
