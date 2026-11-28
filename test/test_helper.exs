# The weft_fdb tests need a build with WEFT_FDB=1 and a reachable FoundationDB cluster
# (WEFT_FDB_CLUSTER_FILE). Without both they are excluded, so the stock test run stays green.
weft_fdb_available? =
  System.get_env("WEFT_FDB_CLUSTER_FILE") not in [nil, ""] and
    Exqlite.Sqlite3NIF.weft_status() == 0

excluded = [:slow_test, :sanitizer] ++ if weft_fdb_available?, do: [], else: [:weft_fdb]

ExUnit.start(capture_log: true, timeout: 120_000, exclude: excluded)
