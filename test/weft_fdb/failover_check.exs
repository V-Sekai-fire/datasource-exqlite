# Failover check for the weft_fdb build: one writer commits rows while the FoundationDB cluster
# loses and regains processes. Run from outside the test suite (it needs a real cluster):
#
#   mix run test/weft_fdb/failover_check.exs writer <db name> <seconds> <ack file>
#   mix run test/weft_fdb/failover_check.exs verify <db name> <ack file>
#
# Rule being checked: a row the writer was told was committed (`:ok`) must be there afterwards.
# A row whose commit returned an error may or may not be there; the verifier counts those apart.
alias Exqlite.Sqlite3

now = fn -> System.monotonic_time(:millisecond) end

case System.argv() do
  ["writer", name, secs, ackfile] ->
    uri = "file:#{name}.v1?vfs=weft_fdb"
    {:ok, ack} = File.open(ackfile, [:write, :raw])
    {:ok, conn} = Sqlite3.open(uri)
    :ok = Sqlite3.execute(conn, "create table if not exists t(i integer primary key)")
    t0 = now.()
    deadline = t0 + String.to_integer(secs) * 1000

    # One line per second: acknowledgements in that second and the slowest commit in it.
    beat = fn st, lat ->
      sec = div(now.() - t0, 1000)

      st = %{
        st
        | sec_acks: st.sec_acks + 1,
          sec_max: max(st.sec_max, lat),
          max_lat: max(st.max_lat, lat)
      }

      if sec != st.sec do
        IO.puts("[w] s=#{st.sec} acks=#{st.sec_acks} slowest_commit_ms=#{st.sec_max}")
        %{st | sec: sec, sec_acks: 0, sec_max: 0}
      else
        st
      end
    end

    loop = fn loop, conn, i, st ->
      if now.() >= deadline do
        st
      else
        t = now.()

        case Sqlite3.execute(conn, "insert into t values(#{i})") do
          :ok ->
            IO.binwrite(ack, "#{i}\n")
            gap = t - st.last_ok

            st = %{
              st
              | acked: st.acked + 1,
                last_ok: now.(),
                max_gap: max(st.max_gap, gap),
                consec: 0
            }

            st = beat.(st, now.() - t)
            loop.(loop, conn, i + 1, st)

          {:error, e} ->
            msg = inspect(e) |> String.slice(0, 90)

            st = %{
              st
              | errors: st.errors + 1,
                consec: st.consec + 1,
                kinds: Map.update(st.kinds, msg, 1, &(&1 + 1))
            }

            Process.sleep(100)

            if st.consec >= 20 do
              IO.puts(
                "[w] t=#{div(now.() - t0, 1000)}s 20 errors in a row: reopening the connection"
              )

              _ = Sqlite3.close(conn)

              case Sqlite3.open(uri) do
                {:ok, c2} ->
                  loop.(loop, c2, i + 1, %{st | consec: 0, reopens: st.reopens + 1})

                {:error, e2} ->
                  IO.puts("[w] reopen failed: #{inspect(e2)}")
                  Process.sleep(1000)
                  loop.(loop, conn, i + 1, st)
              end
            else
              loop.(loop, conn, i + 1, st)
            end
        end
      end
    end

    st =
      loop.(loop, conn, 1, %{
        acked: 0,
        errors: 0,
        consec: 0,
        reopens: 0,
        last_ok: now.(),
        max_gap: 0,
        kinds: %{},
        sec: 0,
        sec_acks: 0,
        sec_max: 0,
        max_lat: 0
      })

    File.close(ack)

    IO.puts(
      "WRITER acked=#{st.acked} errors=#{st.errors} reopens=#{st.reopens} slowest_commit=#{st.max_lat}ms"
    )

    for {k, n} <- Enum.sort_by(st.kinds, fn {_, n} -> -n end) |> Enum.take(4),
        do: IO.puts("WRITER error x#{n}: #{k}")

  ["verify", name, ackfile] ->
    acked =
      ackfile
      |> File.read!()
      |> String.split("\n", trim: true)
      |> Enum.map(&String.to_integer/1)
      |> MapSet.new()

    {:ok, conn} = Sqlite3.open("file:#{name}.v1?vfs=weft_fdb&mode=ro")
    {:ok, st} = Sqlite3.prepare(conn, "select i from t")
    {:ok, rows} = Sqlite3.fetch_all(conn, st)
    stored = rows |> List.flatten() |> MapSet.new()
    missing = MapSet.difference(acked, stored) |> MapSet.size()
    extra = MapSet.difference(stored, acked) |> MapSet.size()

    IO.puts(
      "VERIFY acked=#{MapSet.size(acked)} stored=#{MapSet.size(stored)} acked_but_missing=#{missing} stored_but_not_acked=#{extra}"
    )

    if missing > 0, do: System.halt(1)

  other ->
    IO.puts(
      "usage: writer <db> <seconds> <ackfile> | verify <db> <ackfile>, got #{inspect(other)}"
    )

    System.halt(2)
end
