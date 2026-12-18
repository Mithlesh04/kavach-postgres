# What pg Needs from Kavach

pg asks the Kavach maintainers for these. Each has a workaround until it lands. The names (B1, D2, …) are the Kavach to-do's. All are on it.

| # | What | Effect on pg | Workaround |
|---|---|---|---|
| S2 | A cheaper way from a row to a record: `json.of` of a fresh `[String: Json]` map costs about 0.6 µs natively, 2–3 times building the map | Most of the cost of reading many rows (about 250,000 rows/s natively on Kavach 1c4ad5b) | None. `json.decode_fields` has landed; pg adopts it next ([to-do](todo.md) item 4) |
| GD | A fetched package's own git dependency: refused on Kavach 1.0.1, though spec 10.12 allows it | A program that names pg by its URL didn't build while pg named kavach-sql by its own | A copy of `sql` in `vendor/sql` ([decision 0005](decisions/0005-a-copy-of-sql.md)). Fixed for Kavach 1.0.2, not released yet |
| SF | A tag's schema file that may be missing: decision 0187 makes a missing `db/schema.sql` a compile error, so a package can't declare `schema` for programs that keep no schema file | `sql` can't check tables and columns while compiling | `db.check<T>` checks them against a live server. Decided 2026-12-08: a tag may write `schema? "…"`, and a missing file reaches the checker as `""`. Landed in round 7 (33eea8436); `sql` uses it (`check_query`, [src/schema.kav](../src/schema.kav)) |

## Landed

| # | What | Kavach | Used in pg for |
|---|---|---|---|
| B1 | Generic methods get their type arguments in the interpreter | 4aceba7 | `db.query<T>` and `db.check<T>`; the function forms are gone |
| B6 | Decoding refuses unknown fields unless `unknown: JsonUnknown.Ignore` | 4aceba7, decision 0096 | Rows skip columns the record lacks |
| B8 | A package's modules name its root by the package's name | 4aceba7, spec 10.12 | Splitting `src/lib.kav` becomes possible |
| D2 | `Shared.update` gives the new value; `update_with` gives a result | 4aceba7, decision 0095 | Not needed yet: pool slots open lazily |
| S1 | Secrets stay secret through `-> secret T` | 4aceba7, decision 0094 | `Settings` can come from a helper |
| B64 | `std.base64`, native and strict | 7995bf9 | SCRAM; pg's private copy is gone |
| X1 | An outer `catch` no longer receives a `fail` raised inside an argument | 7995bf9, spec 5.3 | — |
| C2 | `take()` gives `Taken<T>`, so a channel of optionals can carry `none` | 1eb9e6e, decision 0097 | The pool's slots are plain optionals again |
| C3 | `take().timeout(d)` | 1eb9e6e | `p.take(within:)` and `p.ping(within:)`, failing with `PgError.Busy` |
| ST | Calling a built-in type like a function (`Set(list)`) is a compile error with a hint; it passed the check and panicked before | 1df8cc9 | A batch counts its distinct statements with `Set.with_capacity` and `add` |
| N2 | Natively, a failure inside `try f((try g()).field)` is kept; it was lost (a wrong value, or a crash) | 1044c5e | `db.query<T>` is one line again, and fails cleanly when a row doesn't fit `T` |
| N3 | Natively, a failed `start_tls` is an error; it crashed | 1044c5e | The TLS checks run natively |
| N1 | The native compiler builds pg (maps, generic types, functions and errors as values) | a809ee8 (K28, S-6) | The live suite and its speed run natively; pg's generic transaction helper became concrete |
| T3 | `.timeout(d)` on `start_tls`, and its `key` a secret | a809ee8, spec 14.10 | The TLS handshake bounded by `connect_timeout`; the key passed without `reveal` |
| T2 | `conn.start_tls(host)` | a01c7fd, spec 14.10 | TLS asked for first (`SSLRequest`), so every server and pooler takes it |
| P4 | `crypto.sha384` | a01c7fd, spec 14.19 | Channel binding for certificates signed with SHA-384 |
| P1 | `conn.peer_certificate()` | 8cdded9, spec 14.10 | SCRAM-SHA-256-PLUS (certs.kav) |
| J1 | `std.time` values in JSON (ISO 8601) | 8cdded9, spec 2.12 | Date, time and timestamp columns into `Date`, `Time`, `DateTime` |
| T1 | Tagged literals: `literal sql: Query check check_sql`, raw text, checked when compiled; `audited fn` | 1df8cc9, spec 10.15, decision 0100 | `sql"…"` and `script"…"`; `pg.dynamic`, `pg.dynamic_script` |
| P2 | `Drop` runs when a task is cancelled (spec 9.6); a maintainer chose it over new syntax | e0b4559 | `Pool.using` holds the connection in a `Drop` lease: a cancelled task's connection is closed and its slot freed. Checked live, interpreted and natively |
| P3 | Unicode normalisation: `text.nfkc` and the other forms | 06e8485, spec 14.9, decision 0102 | SASLprep (`saslprep.kav`): a non-ASCII password signs in as PostgreSQL stored it |
| N4 | Natively, in a program that calls `task.cancel()`, a failing call whose operands are expressions lost its error and went on with a null value | 06e8485 (test 09-concurrency/cancel-keeps-errors-of-calls.kav) | The live suite runs natively again |
| N5 | Natively, a task cancelled while it waits on the network runs its `drop`s as it stops; they waited for the network | 217b8f0 (test 09-concurrency/cancelled-tasks-drop-at-once.kav) | The `using` cancel check passes natively, on PostgreSQL 13–18 |
| F1 | `kavach fmt` no longer indents the line after a field whose type ends in `>>` too deep | Fixed by 1c4ad5b (checked with `fmt --check`) | `>>` may end a field's type again |
| TB | A generated case that runs too long is stopped at its `time_budget` and named, with its loop | Checked on 1ac7966 (spec 11.9): a loop as long as a generated `size` is stopped and named | `pool.make` keeps `require size <= 10_000` as a rule: no pool needs more |
| J2 | `Bytes` in JSON is base64 text | 9535a26, spec 2.12 | `bytea` columns fill `Bytes` fields; `json.of(bytes)` parameters |
| E2 | An `extend` of a type in another file of its package reads and builds its private fields (this was K-R1; re-exports are no longer needed) | a8bd773, spec 10.1 | `src/lib.kav` split: methods live in `queries.kav`, `notifications.kav`, `copy.kav`, `pooling.kav` |
