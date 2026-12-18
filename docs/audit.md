# Audit: Security, Correctness, Speed

On 2026-11-12, a maintainer asked for pg to be checked against other drivers, and every gap fixed:
- the tests that mature PostgreSQL drivers run;
- the security issues found in drivers and libpq;
- speed;
- error handling.

The audit had three parts:
- **A code review of pg**, done separately from the research.
- **Research into published issues:** official advisories from PostgreSQL, pgjdbc, pgx, Npgsql, RustSec and NVD.
- **Research into how drivers test and stay fast:** the test suites of libpq, pgjdbc, pgx, node-postgres, psycopg 3, asyncpg, Npgsql and rust-postgres.

Severity runs from **very critical** to **low**. **Fixed** means the fix is in the code and a test shows it.

## Findings

| # | Severity | Finding | Like | Fix | Test |
|---|---|---|---|---|---|
| 1 | Very critical | A fake server could skip signing in. ReadyForQuery with no authentication was accepted. So was AuthenticationOk without the server's SCRAM proof, or a proof that came before the server's first message. The server never had to know the password | pgx [GHSA-95fj-3fxw-g62g](https://github.com/jackc/pgx/security/advisories/GHSA-95fj-3fxw-g62g); pgjdbc [CVE-2025-49146](https://github.com/pgjdbc/pgjdbc/security/advisories/GHSA-hq9p-pm7w-8p54) | A strict state machine ([src/auth.kav](../src/auth.kav)): every step in order, and the proof before "signed in" | [auth.test.kav](../src/auth.test.kav): 8 stories |
| 2 | High | A statement running past 30 seconds failed on the client while it went on, and committed, on the server. A retry then applied it twice. Kavach's network reads give up after 30 s by default | node-postgres and pgjdbc test `statement_timeout` | `Settings.timeout` is sent as `statement_timeout`, so the server cancels first. The client waits 5 s longer | live: `timeouts` |
| 3 | High | A connection given back to a pool in the middle of a query passed its unread rows to the next task | asyncpg `test_adversity` | A busy flag. A pool closes a connection that isn't idle | live: `killed`, `pooled` |
| 4 | High | `transaction` reported success when the server had rolled back. This happened when a statement failed and the work caught its error | pgx and psycopg test COMMIT answering ROLLBACK | Checks the status and the COMMIT tag. Fails with `RolledBack` | live: `transactions` |
| 5 | High | A nested `transaction` committed the outer one early | — | Savepoints inside a transaction ([src/tx.kav](../src/tx.kav)) | live: `transactions` |
| 6 | High | Reading was quadratic. Each message copied the rest of the buffer, and each read copied it all. A 64 MB answer copied about 32 GB | — | One pass with an offset. A large message is gathered whole, then joined in pairs ([read.frames](../src/read.kav)) | examples in read.kav; live: `speed` |
| 7 | Medium | An answer of any size was held in memory | pgx and Npgsql size tests | `Settings.max_result` (256 MB). Past it, the connection is closed | live: `limits` |
| 8 | Medium | `COPY … FROM STDIN` hung until the timeout. `COPY … TO STDOUT` silently lost its data | psycopg refuses COPY in a pipeline | CopyFail and a Sync for COPY FROM; COPY TO runs through `copy_out` (and through `query` a clear error points there); replication is refused | live: `copy`, `copying_out` |
| 9 | Medium | Session state passed to the next user of a pooled connection: settings, role, temporary tables, advisory locks, LISTEN | PgBouncer's `server_reset_query` | The reset does what `DISCARD ALL` does, except forget prepared queries. It is sent with the connection's next request, so it costs no extra round trip (as Npgsql does) | live: `reset` |
| 10 | Medium | Data errors (class 22) quote the value, for example `invalid input syntax for type uuid: "<token>"` | — | The quoted value is cut from the message | live: `redacted`; examples in server.kav |
| 11 | Medium | Base64 decoding was quadratic in the trailing `=` signs of a text the server chooses. A hostile server could burn CPU before signing in | pgjdbc [CVE-2026-42198](https://github.com/pgjdbc/pgjdbc/security/advisories/GHSA-98qh-xjc8-98pq), CPU spent by a server's choice | Linear decoding, now Kavach's own `std.base64`. SCRAM messages are capped at 4 KB | auth story |
| 12 | Medium | A NUL character in the SQL or the `Settings` crashed the task. A NUL in a startup value could add startup parameters of its own | libpq's rule against NUL in strings | `check_sql` reports a NUL. `connect` refuses out-of-range `Settings` | live: `limits` |
| 13 | Medium | A value over 2 GB would fail a length contract and crash. It was never sent wrapped, unlike in pgx and Npgsql | pgx [CVE-2024-27304](https://github.com/jackc/pgx/security/advisories/GHSA-mrww-27vc-gghv), Npgsql [CVE-2024-32655](https://github.com/npgsql/npgsql/security/advisories/GHSA-x9vc-6hfv-hg8c), sqlx [RUSTSEC-2024-0363](https://rustsec.org/advisories/RUSTSEC-2024-0363) | The Bind size is computed first; over 1 GB, the call fails before any byte is sent | example in wire.kav |
| 14 | Medium | A float `NaN` or `±Infinity` became JSON null, so `Float?` read it as missing | psycopg and asyncpg type tests | Kept as text: a `String` field reads it, and a `Float` field fails loudly | live: `types` |
| 15 | Medium | Each cache hit copied the whole statement cache | — | The cache forgets the query prepared first and writes nothing on a hit | live: `speed` |
| 16 | Medium | `Settings` with a huge timeout overflowed and crashed. Kavach's generated tests found it | — | Ranges are checked in `connect` | generated tests |
| 17 | Low | A row with the wrong number of values was silently dropped | tokio-postgres [RUSTSEC-2026-0178](https://rustsec.org/advisories/RUSTSEC-2026-0178) | `Protocol` error | — |
| 18 | Low | A value length below −1 was read as NULL | — | Refused as malformed | — |
| 19 | Low | A stale prepared query left the old one open on the server. It was retried even inside a failed transaction | asyncpg `test_cache_invalidation` | The old query is closed. No retry inside a transaction | live: `statements` |
| 20 | Low | SCRAM accepted an empty salt, an unknown mandatory extension (`m=`), and repeated parts | RFC 5802 | Each is refused | examples in scram.kav |
| 21 | Low | `check_sql` refused valid SQL: `BEGIN ATOMIC … END`, `CREATE RULE … DO (a; b)`, and booleans written `yes`, `on` or `1`. It also missed `id=?` | pgx [CVE-2026-41889](https://github.com/jackc/pgx/security/advisories/GHSA-j88v-2chj-qfwx): a scanner that misreads SQL | All fixed | examples in syntax.kav |
| 22 | Low | A FATAL error was lost when the server closed right after sending it, for example an idle-in-transaction timeout or a shutdown | node-postgres `idle_in_transaction_session_timeout` test | The error is reported | live: `idle_timeout`, `killed` |
| 23 | Low | The TLS protocol the server chose (ALPN) wasn't checked | PostgreSQL 17 protocol rule | It must be `postgresql` | — |
| 24 | Low | Server text could hold control characters, which can forge log lines or move a terminal's cursor | libpq hardening | Turned into spaces | examples of `sql.clean` (kavach-sql) |
| 25 | Low | A switch away from UTF-8 (`SET client_encoding`) went unnoticed | libpq CVE-2006-2313/2314 (encodings) | Refused; the connection is closed | live: `encoding` |
| 26 | Low | `DISCARD ALL` or `DEALLOCATE` run by a user left the cache stale | psycopg, asyncpg | The cache is cleared | live: `statements` |
| 27 | High | pg couldn't connect through PgBouncer at all: it refuses the `statement_timeout` startup setting. Through a transaction-mode pooler, the pool's session reset and the migration lock would also misbehave (found 2026-11-13) | pgx's PgBouncer CI job | `Settings.via_pooler`: no server timeout, no reset, `migrate` refused. A pooler's refusal says to set it. `statements: 0` for poolers without prepared queries | live: `bouncer`, PgBouncer 1.26 |
| 28 | Medium | Two programs migrating at once deadlocked when a migration used `CREATE INDEX CONCURRENTLY`: the waiting program's `pg_advisory_lock` call was an open statement the index build waited for (found 2026-11-13) | — | The lock is polled with `pg_try_advisory_lock` | live: `features` |
| 29 | Medium | Sending several statements before reading can deadlock: the client blocks writing while the server blocks writing its answers back, which the client isn't reading (found while designing `batch`, 2026-11-13) | libpq's pipeline mode documentation warns of it; pgx reads while it writes | A batch sends at most 64 KB, which the server's receive buffer holds whole, so sending never waits on the server; more fails before anything is sent, pointing to `copy_in` | live: `batches` |
| 31 | High | After the server restarted (or closed idle sessions: a failover, an idle timeout, a PgBouncer restart), each idle pooled connection failed one request before it was replaced: with 10 idle connections, the next 10 requests failed. Reported by the Rath session, 2026-11-13 | pgxpool pings a connection idle over a second before handing it out | `take` asks a connection idle over a second with an empty query (at most 5 s) and replaces one that fails. A failed first query is not retried: the server may have run it | live: `server_closed` (failed before the fix with 57P01) |
| 32 | Medium | A query could be built from text at run time, so a value pasted into SQL went unnoticed until it caused an injection | pgjdbc [CVE-2024-1597](https://github.com/pgjdbc/pgjdbc/security/advisories/GHSA-24rp-q3w6-vc56): values put into SQL text | Queries are `sql"…"` literals, raw and checked when compiled; `{…}` in one is a compile error; `pg.dynamic` is an `audited fn` that `kavach audit` lists | compile-time checks of the live suite's literals; `kavach audit` |
| 33 | Medium | No channel binding: a man in the middle holding a certificate the client trusts could relay the sign-in | libpq's `channel_binding`, pgjdbc and Npgsql support SCRAM-SHA-256-PLUS | Bound to the certificate (`tls-server-end-point`) whenever the server offers it; `y,,` when it doesn't, so a stripped offer is caught; `require_channel_binding` | examples in auth.kav and certs.kav; live: `tls` (signing in with binding required) |
| 34 | Low | A `SET DateStyle` away from ISO would make dates read in the wrong order | — | Refused; the connection is closed, as for the encoding | — |
| 35 | Medium | A list given as a parameter went as JSON text (`[1,2]`), which an array parameter refuses: `where id = any($1)` failed (found 2026-11-13 by the new dates test) | Every mature driver encodes lists as arrays | A list goes as a PostgreSQL array literal, every element quoted and escaped, by the parameter's type; `json` and `jsonb` take JSON text. Unprepared queries ask the types first | examples in values.kav; live: `lists`, prepared and with `statements: 0` and 1 |
| 36 | Medium | TLS worked only with PostgreSQL 17 and later (direct TLS), so programs on older servers, and behind most poolers, had to turn TLS off | libpq asks for TLS first by default (`sslnegotiation=postgres`) | TLS is asked for first (`SSLRequest`), as libpq does; `direct_tls: true` for 17 and later; a server without TLS is refused, never used in plain text | examples in dial.kav; live: `tls` on 18 both ways, on 16, a server without TLS, `forged` |
| 37 | Low | No channel binding for a certificate signed with SHA-384 (common with P-384 keys) | — | Bound with SHA-384 too (Kavach a01c7fd) | examples in certs.kav |
| 30 | Low | `Pool.take` waited for ever when every connection stayed taken, so a leak hung every request | HikariCP's `connectionTimeout`, pgxpool's context deadline | `p.take(within: d)` and `p.ping(within: d)` fail with `PgError.Busy` | live: `busy` |
| 38 | Low | A non-ASCII password failed to sign in whenever SASLprep changes it (full-width letters, a no-break space, a soft hyphen): the server stores it prepared, pg sent it as typed | libpq and the server apply SASLprep (RFC 4013) | Prepared as PostgreSQL's `saslprep.c` does, with its RFC 3454 tables; a password SASLprep refuses is used as typed, as by libpq | examples in saslprep.kav; live: `prepared_password` |
| 39 | Medium | A task cancelled between taking a pooled connection and giving it back kept its slot for ever, so the pool shrank | pgxpool and HikariCP release on context cancel and on close | `using` holds the connection in a `Drop` lease, which closes it and frees the slot when the task is cancelled (Kavach spec 9.6). `take` and `give` stay plain, for a connection held across calls; the README says to use `using` where a task may be cancelled | live: `using` |
| 40 | Low | Arrays of `time`, `timetz`, `interval`, `name`, `char`, `inet`, `cidr`, `macaddr`, `macaddr8`, `money`, `bit`, `varbit`, `xml` and `tsvector` arrived as PostgreSQL's array text (`{PT1H,NULL}`), so a `[Time]` field couldn't be filled (found 2026-11-16 by the new intervals test) | Mature drivers decode every built-in array type | Each is read as a list, NULL elements as `none` | examples in arrays.kav; live: `types` |

## Checked, and pg is not open to these

- **Values put into the SQL text** ([CVE-2024-1597](https://github.com/pgjdbc/pgjdbc/security/advisories/GHSA-24rp-q3w6-vc56), [CVE-2024-27289](https://github.com/jackc/pgx/security/advisories/GHSA-m7wr-2xf7-cm9p), statements joined with `;`). pg never puts a value into SQL. Every value travels in Bind, and every statement is its own Parse.
- **Server data turned into code** ([CVE-2017-16082](https://nvd.nist.gov/vuln/detail/CVE-2017-16082)) or into SQL ([CVE-2022-31197](https://github.com/pgjdbc/pgjdbc/security/advisories/GHSA-r38f-c4h4-hqq2)). Column names are only used as JSON keys.
- **Bytes slipped in before TLS** ([CVE-2021-23222](https://www.postgresql.org/support/security/CVE-2021-23222/)) and **errors shown before TLS** ([CVE-2024-10977](https://www.postgresql.org/support/security/CVE-2024-10977/)). With direct TLS nothing is read in plain text. When pg asks for TLS first, it reads the server's one-byte answer and refuses anything more (live: `forged`). An error in answer is never shown: nothing protects it yet.
- **Host names not checked** ([CVE-2018-10936](https://nvd.nist.gov/vuln/detail/CVE-2018-10936)). Kavach always checks the certificate and the host name, and has no way to skip either.
- **Reconnecting without the security settings** ([CVE-2020-25694](https://www.postgresql.org/support/security/CVE-2020-25694/)). A pool opens every connection from the same `Settings`.
- **Weaker sign-in methods.** Only SCRAM-SHA-256 is accepted. There is no policy to parse, so nothing can "fail open".
- **SCRAM iteration counts** chosen by a server to burn CPU. They are capped at 100,000.
- **Leftover buffer contents sent** (pgjdbc, 2026). pg builds every message from its exact values and reuses no buffer.

## Still open

Nothing found is left open in pg itself. What waits on Kavach is in [kavach-needs.md](kavach-needs.md).

## Tests

**`kavach test`** runs:
- the examples of every function;
- the stories in `*.test.kav`;
- 200 generated cases per function, including random bytes for the message readers (`read.next`, `read.frames`).

**[tests/live](../tests/live/README.md)** runs against PostgreSQL 17:
- the early checks;
- a migration under a prepared query;
- transactions, including failed and nested ones;
- 8 tasks on a pool of 3;
- a killed backend;
- `statement_timeout` and `idle_in_transaction_session_timeout`;
- the pool's reset;
- COPY in and out;
- batches: one round trip, all or none, the 64 KB limit, without a statement cache, a stale prepared query, new statements prepared together (a refused one named by its step), a full cache making room;
- a pool that stays busy;
- a pool whose idle connections the server closed;
- values kept out of errors;
- NUL characters and size limits;
- error positions after emoji;
- stale and evicted prepared queries;
- an encoding switch;
- a 5 MB value;
- 19 value types.

Versions, TLS and PgBouncer, on 2026-11-13: the PgBouncer checks pass through PgBouncer 1.26 in transaction mode. the whole live suite passes on PostgreSQL 13, 14, 15, 16, 17 and 18. On 17 and 18 it also passes the TLS checks, through a private authority: signing in and querying succeed; an unknown authority, a different authority and a host name the certificate doesn't name are refused. PostgreSQL 13 needs `password_encryption = scram-sha-256`; with MD5, pg refuses to sign in, as it should.

Also tested since: an expired certificate is refused; a PostgreSQL 16 server, which can't speak direct TLS, gives a clear error, not a hang; 65,535 parameters arrive; another task cancels a running statement.

After the `lib.kav` split and the batch, COPY TO and busy-pool additions (Kavach a8bd773), the whole suite passed again on PostgreSQL 13 to 18, with TLS on 18, through PgBouncer 1.26 (batches with and without prepared queries) and through Toxiproxy.

With TLS asked for first (Kavach a01c7fd), on 2026-11-13: the whole suite passed on PostgreSQL 13, 14, 15, 16, 17 and 18. TLS worked on 18 both ways, and on 16 with channel binding required. It also worked through PgBouncer 1.26. A certificate signed with SHA-384 bound the channel, and the server checked it. A fake server's forged answers were refused, and so was a server without TLS.

Network cuts, through Toxiproxy: a connection cut in the middle of a query fails with an error and is marked broken; a pool replaces a connection cut while idle; a stalled network is stopped by pg's own timeout (6.3 s with a 1 s `timeout`). Nothing hangs.

These are in [todo.md](todo.md).

## Speed

These numbers were measured on Windows against PostgreSQL 17 in Docker, with Kavach 7995bf9, on a warm server, after the reading and row-building code was made faster (2026-11-13: a message's type compared as a number, data rows read where they lie, the column type checked without building tables). They come from Kavach's interpreter, because the native compiler can't build pg yet. After `lib.kav` was split into `extend` blocks and every query went through the batch path (Kavach a8bd773), the old and new code were run back to back, three rounds each: the same within the machine's noise.

| Measure | pg |
|---|---|
| Connecting, SCRAM included | 112 ms |
| `select 1`, one after another | 1,086 queries/s |
| A point lookup by id | 907 queries/s |
| 50,000 rows into records | 29,779 rows/s |
| Point lookups, 8 tasks on a pool of 3 | 2,094 queries/s |

Natively (Kavach a809ee8, 2026-11-13), the live suite builds and passes. Two runs against PostgreSQL 17 in Docker, the better one each:

| Measure | Interpreter | Native |
|---|---|---|
| Connecting, SCRAM included | 112 ms | 10 ms |
| `select 1`, one after another | 1,086 queries/s | 1,246 queries/s |
| A point lookup by id | 907 queries/s | 911 queries/s |
| 50,000 rows into records | 29,779 rows/s | 190,114 rows/s |
| Point lookups, 8 tasks on a pool of 3 | 2,094 queries/s | 2,894 queries/s |

The native floor, a loop that sends fixed bytes and decodes nothing, reached 1,214 to 1,382 queries/s in the same session. So one query at a time, pg runs at the speed of the network path (Docker Desktop's port forwarding on Windows), and only decoding many rows shows pg's own cost. Comparing with pgx or asyncpg needs a server reached without Docker Desktop, such as Linux.

The native build found two Kavach bugs, both fixed in 1044c5e: a failure lost in `try f((try g()).field)`, and a crash when `start_tls` fails. With 1044c5e the whole live suite passes natively on PostgreSQL 13 to 18, and so do the TLS checks: asked for first and direct, a forged answer, an expired certificate, PostgreSQL 16 and a certificate signed with SHA-384.

An older floor, measured in the interpreter before 4aceba7: a loop that sends fixed bytes and decodes nothing reached 918 queries/s, when pg reached 617. So most of each query's time is the interpreter and Docker Desktop's port forwarding, not pg. Mature native drivers (pgx, asyncpg) reach tens of thousands of queries per second over a fast local path.
