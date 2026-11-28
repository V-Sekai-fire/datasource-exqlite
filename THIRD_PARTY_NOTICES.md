# Third-party notices

This repository is a fork of [exqlite](https://github.com/elixir-sqlite/exqlite) v0.41.0
(MIT, Copyright (c) 2021 Matthew A. Johnston, see `LICENSE`). It adds the code below. How to build and use the additions is in `FORK.md`; `README.md` is unchanged from upstream. Each
component keeps its own licence; the full texts sit next to the sources.

| Path | What | Licence | Source |
|---|---|---|---|
| `c_src/weft/` | `weft_fdb`, a SQLite VFS whose pages live in FoundationDB (`fdb_vfs.c`, `fdb_keys.h`, `weft_fdb_vfs.h`) | Apache-2.0 OR MIT, Copyright (c) 2026 K. S. Ernest (iFire) Lee (`c_src/weft/LICENSE-APACHE`, `c_src/weft/LICENSE-MIT`) | V-Sekai-fire/datasource-store at `495d87b`, plus the change that delegates `xDlOpen`, `xDlSym`, `xDlClose` and `xDlError` to the base VFS |
| `c_src/vec/` | sqlite-vec 0.1.9 (`sqlite-vec.c`; `sqlite-vec.h` generated from `sqlite-vec.h.tmpl` with the version filled in) | Apache-2.0 OR MIT, Copyright (c) 2024 Alex Garcia (`c_src/vec/LICENSE-APACHE`, `c_src/vec/LICENSE-MIT`) | https://github.com/asg017/sqlite-vec |
| `c_src/sqlite3.c`, `c_src/sqlite3.h` | the SQLite amalgamation | public domain | https://sqlite.org |

Linking the `weft_fdb` build (`WEFT_FDB=1`) also needs the FoundationDB client library
(`libfdb_c`, Apache-2.0), which is not included here.
