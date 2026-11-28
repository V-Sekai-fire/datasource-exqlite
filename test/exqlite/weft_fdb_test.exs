defmodule Exqlite.WeftFdbTest do
  # Runs only when the NIF was built with WEFT_FDB=1 and a cluster file is reachable.
  use ExUnit.Case, async: false
  alias Exqlite.Sqlite3

  @moduletag :weft_fdb

  setup_all do
    case Exqlite.Sqlite3NIF.weft_status() do
      0 ->
        :ok

      rc ->
        raise "weft_fdb not available (weft_status=#{rc}); set WEFT_FDB_CLUSTER_FILE and build with WEFT_FDB=1"
    end
  end

  defp uri(name), do: "file:#{name}.v1?vfs=weft_fdb"

  defp unique(prefix),
    do: "#{prefix}-#{System.unique_integer([:positive])}-#{System.os_time(:second)}"

  defp one(conn, sql) do
    {:ok, stmt} = Sqlite3.prepare(conn, sql)
    {:row, row} = Sqlite3.step(conn, stmt)
    :ok = Sqlite3.release(conn, stmt)
    row
  end

  test "the VFS is registered and is not the default" do
    assert Exqlite.Sqlite3NIF.weft_status() == 0
    # a plain file database still works and does not touch FDB
    {:ok, conn} = Sqlite3.open(":memory:")
    assert :ok = Sqlite3.execute(conn, "create table t(a)")
    Sqlite3.close(conn)
  end

  test "writer connection gets journal_mode=MEMORY and locking_mode=EXCLUSIVE" do
    {:ok, conn} = Sqlite3.open(uri(unique("pragma")))
    assert ["memory"] = one(conn, "pragma journal_mode")
    assert ["exclusive"] = one(conn, "pragma locking_mode")
    Sqlite3.close(conn)
  end

  test "write, close, reopen, read back" do
    name = unique("rw")
    {:ok, w} = Sqlite3.open(uri(name))
    :ok = Sqlite3.execute(w, "create table t(id integer primary key, v text)")
    for i <- 1..50, do: :ok = Sqlite3.execute(w, "insert into t values(#{i}, 'x#{i}')")
    Sqlite3.close(w)
    {:ok, r} = Sqlite3.open(uri(name))
    assert [50] = one(r, "select count(*) from t")
    Sqlite3.close(r)
  end

  test "sqlite-vec is built in: vec0 cosine nearest neighbour, no load_extension" do
    {:ok, conn} = Sqlite3.open(uri(unique("vec")))
    assert [version] = one(conn, "select vec_version()")
    assert String.starts_with?(version, "v0.1")

    :ok =
      Sqlite3.execute(
        conn,
        "create virtual table v using vec0(id integer primary key, e float[3] distance_metric=cosine, chunk_size=64)"
      )

    :ok =
      Sqlite3.execute(
        conn,
        "insert into v(id,e) values (1,'[1,0,0]'),(2,'[0,1,0]'),(3,'[0.9,0.1,0]')"
      )

    {:ok, stmt} =
      Sqlite3.prepare(
        conn,
        "select id from v where e match '[1,0,0]' and k=2 order by distance"
      )

    {:ok, rows} = Sqlite3.fetch_all(conn, stmt)
    assert rows == [[1], [3]]
    Sqlite3.close(conn)
  end

  test "FTS5 trigram works over the VFS" do
    {:ok, conn} = Sqlite3.open(uri(unique("fts")))

    :ok =
      Sqlite3.execute(
        conn,
        "create virtual table f using fts5(name, tokenize='trigram')"
      )

    :ok =
      Sqlite3.execute(conn, "insert into f values('RTX_4090'),('Assets:Desk:Tower')")

    assert ["Assets:Desk:Tower"] = one(conn, "select name from f where f match 'wer'")
    Sqlite3.close(conn)
  end

  test "any-thread stress: 8 owner processes, 8 databases, run on dirty schedulers" do
    tasks =
      for k <- 1..8 do
        Task.async(fn ->
          {:ok, c} = Sqlite3.open(uri(unique("stress#{k}")))
          :ok = Sqlite3.execute(c, "create table t(i integer primary key)")
          for i <- 1..150, do: :ok = Sqlite3.execute(c, "insert into t values(#{i})")
          [n] = one(c, "select count(*) from t")
          Sqlite3.close(c)
          n
        end)
      end

    assert Enum.map(tasks, &Task.await(&1, 120_000)) == List.duplicate(150, 8)
  end

  test "a later open takes the fence: the earlier writer is refused, the later one commits, nothing is half-written" do
    name = unique("fence")
    {:ok, a} = Sqlite3.open(uri(name))
    :ok = Sqlite3.execute(a, "create table t(i integer primary key)")
    :ok = Sqlite3.execute(a, "insert into t values(1)")
    {:ok, b} = Sqlite3.open(uri(name))
    # b's open raised the fence, so a is stale
    assert {:error, _} = Sqlite3.execute(a, "insert into t values(2)")
    assert :ok = Sqlite3.execute(b, "insert into t values(3)")
    Sqlite3.close(a)
    Sqlite3.close(b)
    {:ok, r} = Sqlite3.open(uri(name))
    {:ok, stmt} = Sqlite3.prepare(r, "select i from t order by i")
    {:ok, rows} = Sqlite3.fetch_all(r, stmt)
    assert rows == [[1], [3]]
    Sqlite3.close(r)
  end

  test "the pragma check refuses a writer connection that skipped the guard" do
    # opened through the raw NIF: journal_mode is SQLite's default (delete), not memory
    {:ok, raw} =
      Exqlite.Sqlite3NIF.open(
        uri(unique("noguard")),
        Exqlite.Flags.put_file_open_flags([
          :sqlite_open_readwrite,
          :sqlite_open_create,
          :sqlite_open_uri
        ])
      )

    assert {:error, {:weft_fdb_pragma, "journal_mode", _}} =
             Sqlite3.verify_weft_fdb_pragmas(raw)

    Sqlite3.close(raw)
    # and the guarded open passes the same check
    {:ok, ok} = Sqlite3.open(uri(unique("guard")))
    assert :ok = Sqlite3.verify_weft_fdb_pragmas(ok)
    Sqlite3.close(ok)
  end

  test "weft_fdb is not the default VFS: plain files, temp tables and temp spill do not touch FDB" do
    dir = System.tmp_dir!()
    path = Path.join(dir, "exqlite-plain-#{System.unique_integer([:positive])}.db")
    {:ok, c} = Sqlite3.open(path)
    :ok = Sqlite3.execute(c, "pragma temp_store=file")
    :ok = Sqlite3.execute(c, "create table t(i integer primary key, v text)")

    :ok =
      Sqlite3.execute(
        c,
        "with recursive n(i) as (select 1 union all select i+1 from n where i<20000) insert into t select i, hex(randomblob(32)) from n"
      )

    :ok = Sqlite3.execute(c, "create temp table s as select * from t order by v")
    assert [20_000] = one(c, "select count(*) from s")
    Sqlite3.close(c)
    File.rm(path)
  end

  test "read-only handle sees later commits and needs no pragmas" do
    name = unique("ro")
    {:ok, w} = Sqlite3.open(uri(name))
    :ok = Sqlite3.execute(w, "create table t(i integer primary key)")
    :ok = Sqlite3.execute(w, "insert into t values(1)")
    {:ok, r} = Sqlite3.open("file:#{name}.v1?vfs=weft_fdb&mode=ro", mode: :readonly)
    assert [1] = one(r, "select count(*) from t")
    :ok = Sqlite3.execute(w, "insert into t values(2)")
    assert [2] = one(r, "select count(*) from t")
    Sqlite3.close(r)
    Sqlite3.close(w)
  end
end
