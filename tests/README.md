# Tests

pg is tested at two levels. Offline tests need nothing but Kavach. Live tests need running servers, which a script starts in Docker.

| Where | What | How to run |
|---|---|---|
| `src/*.kav` | `example` clauses and contracts on the functions; `kavach test` also generates cases from them | `kavach test` at the root |
| `src/*.test.kav` | Stories and tables of cases, next to the module they test (below) | `kavach test` at the root |
| [found/](found) | Cases `kavach test` found that failed once; generated, never edited | Run with the rest |
| [live/](live/README.md) | The same package against real servers: PostgreSQL 13–18, TLS, PgBouncer, network cuts | `sh scripts/test-live.sh 13 14 15 16 17 18` (Windows: `powershell -File scripts/test-live.ps1 13 14 15 16 17 18`) |

## Offline tables

Each test file holds tables: a list of cases, checked in a loop, so that a failure names its case. One table covers every combination of the inputs it is about.

| File | What it covers |
|---|---|
| [src/values.test.kav](../src/values.test.kav) | Every column type pg reads, at its edge values, into JSON; NULL for every type; number columns with text that isn't a number; rows with repeated names; parameters of every kind as the server's text; values read and written back; which values need their parameter's type; every command tag's row count |
| [src/arrays.test.kav](../src/arrays.test.kav) | Every array type's element type; array text in every form (empty, NULL, quoted, escaped, nested, with bounds); text that isn't an array; elements read by their type; pg's arrays read back |
| [src/syntax.test.kav](../src/syntax.test.kav) | Queries PostgreSQL takes (every command, quoting form, operator and comment); each mistake, where it is and what it says; typo hints; several mistakes at once; parameter counts; scripts; token kinds and positions; text the lexer can't read |
| [src/schema.test.kav](../src/schema.test.kav) | What a schema file creates (tables, views, added columns, quoted and qualified names); queries that fit; each missing table or column, where it is, with its hint; functions, subqueries, `with` names and system schemas left alone |
| [src/shape.test.kav](../src/shape.test.kav) | Every column type's JSON kind, name and text form; `uuid`, `date`, `timestamp` and `interval` fields against every column type that could fill them; every kind of value against every kind of parameter type; boolean and special-number text; too few or too many values; values never shown in problems |
| [src/dial.test.kav](../src/dial.test.kav) | Settings taken and refused before connecting: keepalive at and past its limits, socket paths, timeouts, sizes |
| [src/saslprep.test.kav](../src/saslprep.test.kav) | Every class of character RFC 3454 names: mapped to nothing, to a space, prohibited, unassigned; ASCII; NFKC; right-to-left text; passwords that map to nothing |
| [src/read.test.kav](../src/read.test.kav) | Recorded server messages; every message kind whole, cut at every byte, and with extra bytes; lengths below 4; rows claiming more than they hold; bytes no server would send |
| [src/scram.test.kav](../src/scram.test.kav) | The RFC 7677 exchange; a server that doesn't know the password |
| [src/auth.test.kav](../src/auth.test.kav) | Signing in as a story, and each attack on it refused |

## Live combinations

| What varies | Values | File |
|---|---|---|
| Server version | PostgreSQL 13, 14, 15, 16, 17, 18 | [scripts/test-live.sh](../scripts/test-live.sh) |
| Type × form | 29 types × value, NULL, arrays with NULL, empty, nested, as parameters, stored and read back | [live/src/matrix.kav](live/src/matrix.kav) |
| Kavach's own types | `Uuid`, `Period`, `IpAddress`, `Cidr`: alone, optional, in lists, sent back | [live/src/matrix.kav](live/src/matrix.kav) |
| Session time zone × moment | 10 zones (half and quarter hours, old offsets with seconds, daylight saving time) × 11 moments | [live/src/zones.kav](live/src/zones.kav) |
| Statement cache × operation | 0, 1, 3, 256 × queries, batches, transactions, failures, `check` | [live/src/combos.kav](live/src/combos.kav) |
| Pool size × tasks | 1, 2, 5 connections × 1, 4, 16 tasks | [live/src/combos.kav](live/src/combos.kav) |
| TLS settings × server | TLS on or off × asked for first or direct × channel binding × authority given × host name, against servers with and without TLS | [live/src/tls_matrix.kav](live/src/tls_matrix.kav) |
| Column type changed under a prepared query | 5 types × 5 types: an insert and a comparison; in a batch and a transaction | [live/src/outdated.kav](live/src/outdated.kav) |
| Keepalive | off, 3 s, 10 s, 60 s, 1 h, 9 h; 1 ms, just under 3 s and just over 9 h refused | [live/src/sockets.kav](live/src/sockets.kav) |
| Unix socket (Linux only) | a password over SCRAM; no password where the server trusts the socket; a password there refused; a client and a pool; a socket nobody listens at | [live/src/sockets.kav](live/src/sockets.kav) |
| Interpreted or native | `kavach run`, or `NATIVE=1` to build first | [scripts/test-live.sh](../scripts/test-live.sh) |

## Last full run

On Kavach 1.0.1, 2026-12-18, everything passed:

- the offline tests, on Windows;
- the live tests on Windows, built natively against PostgreSQL 13 to 18 and interpreted against 17;
- the live tests on Linux, interpreted against PostgreSQL 17, with the Unix socket and without the TLS, PgBouncer and network-cut parts.
