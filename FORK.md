# This fork: SQLite pages in FoundationDB, and vector search

A fork of Exqlite that can build the `weft_fdb` VFS (SQLite whose pages live in FoundationDB) and
[sqlite-vec](https://github.com/asg017/sqlite-vec) into the NIF. Plain-file SQLite is unchanged; the
extra code is compiled only with `WEFT_FDB=1`.

```bash
WEFT_FDB=1 FDB_INCLUDE=<dir holding foundationdb/fdb_c.h> FDB_LIB=<dir holding libfdb_c.so> \
  EXQLITE_FORCE_BUILD=1 mix compile
export WEFT_FDB_CLUSTER_FILE=/path/to/fdb.cluster
```

Open a database with a URI such as `file:name.v1?vfs=weft_fdb`. The VFS is registered under its own name, not
as the default. Two rules, both enforced by `Exqlite.Sqlite3.open/2`:

- A writer needs `PRAGMA journal_mode=MEMORY` and `PRAGMA locking_mode=EXCLUSIVE`. Without them SQLite creates
  and deletes a journal file inside FoundationDB on every transaction (measured 8 to 11 times slower). The
  library sets and verifies both, and refuses the connection otherwise. Read-only handles (`mode=ro`) keep
  normal locking and see other processes' commits.
- One writer per database. A second writer is refused by the VFS's ownership fence.

Status: work in progress. Against a throwaway FoundationDB 7.3.68 on tmpfs, the 10 tests in
`test/exqlite/weft_fdb_test.exs` pass (VFS registered and not the default, sqlite-vec and FTS5 built in, writer pragmas
set and enforced, a later open takes the fence and the earlier writer is refused, read-only handles see later commits,
8 owner processes on 8 databases from dirty schedulers). The rest of the suite (206 tests) passed in 9 of 10 runs; the
one failure was upstream's timing test `exceeding timeout`, in a run made while the scratch FoundationDB server was
running, and it did not reproduce in 8 further runs (pristine v0.41.0: 8 of 8 clean). Not tested: a multi-node
cluster, long runs, performance against the plain-file build. Licences and provenance of the vendored code are in
`THIRD_PARTY_NOTICES.md`. The code is offered under the licences stated there; this fork is not endorsed by the
upstream Exqlite or sqlite-vec projects.
