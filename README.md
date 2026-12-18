# pg

A PostgreSQL client for [Kavach](https://github.com/mithlesh04/kavach), written in Kavach on `std.net`. Rows come back as your record types, queries are checked before they run, and errors point at the SQL.

```toml
[dependencies]
pg = { git = "https://github.com/Mithlesh04/kavach-postgres", tag = "v1.0.0", can = ["Net"] }
```

pg needs the `Net` capability, granted with `can = ["Net"]`. It depends on Kavach and on `sql`, what every SQL driver shares (the pool, showing a problem under the SQL, checking a result against a record, migration plans), from [kavach-sql](https://github.com/Mithlesh04/kavach-sql), which pg carries a copy of. pg is tested with Kavach 1.0.1.

```kavach
use pg
use pg.{Settings, PgError, sql}
use std.json

type Order {
    id: Int
    item: String
    qty: Int
    note: String?
}

fn recent(db: pg.Client, owner: String) -> [Order] ! PgError uses Net {
    try db.query<Order>(sql"select id, item, qty, note from orders where owner = $1 order by id desc limit 20", [json.of(owner)])
}

fn main() ! Error uses Net, Env, Console {
    const db = try pg.connect(Settings(address: "db.internal:5432", user: "shop", password: try env("DB_PASSWORD"), database: "shop"))
    const n = try db.exec(sql"update orders set qty = $1 where id = $2", [json.of(3), json.of(42)])
    print(`{n} changed`)
    db.close()
}
```

## Queries checked when compiled

Queries are `sql"…"` literals, and scripts (several statements, no values) are `script"…"` literals. The compiler runs pg's checker on each one, so a typo is a compile error at its column ([Kavach spec 10.15](https://github.com/mithlesh04/kavach/blob/main/docs/spec/10-modules-and-packages/15-tagged-literals.md)):

```
error: sql: `selct` doesn't start a statement PostgreSQL knows (did you mean `select`?)
 --> src/main.kav:6:25
  |
6 |     const q = sql"selct id from orders"
  |                   ^^^^^
```

In quotes the text is raw: no escapes, and `{…}` puts no value in, so a value can't be pasted into SQL. Values go in `$1`, `$2`, …. In backticks, `` sql`… where owner = {owner}` `` writes each `{…}` as `$1`, `$2`, … and keeps its value apart, converted to `Json`; `query`, `exec` and `batch` send those values first, then any given in `params` (Kavach spec 10.15). `query`, `exec`, `batch`, `check` and `describe` take a `Query`, and `script` and migrations take a `Script`. Outside pg, only a literal makes one, or `pg.dynamic(text)` and `pg.dynamic_script(text)` for SQL known only when the program runs (migrations read from files, a column chosen from a fixed list). `kavach audit` lists every call of those two.

A mistake in a query is found as early as it can be ([decision 0002](docs/decisions/0002-queries-checked-early.md)):

| When | What is found |
|---|---|
| When compiled, and again before sending `dynamic` SQL | Text, quoted names or comments never closed; brackets that don't match; a statement that starts with no command PostgreSQL knows (with the closest one); `{` or `}` outside text; two statements in one query; `$1` numbering with a gap; `?` written for a parameter; a clause word with nothing after it (`where`, `from`, `set`, …); parameters in a script |
| When compiled, if the program keeps `db/schema.sql` | Tables the file doesn't create, and columns an `insert` or `update` names that their table lacks, with the closest name (below) |
| When the server prepares it (once per query and connection) | Syntax errors, and tables, columns, functions or types that don't exist |
| Before running | Too few or too many values; a value that can't fit its parameter's type |
| `db.check<T>(sql)`, on demand | All of the above without running the query, plus how the result fits `T`: missing fields, wrong types, columns nothing reads, NULLs a field can't hold, and the closest table name for a typo |

Errors point at the SQL, like the compiler's:

```
error: 42P01 (undefined_table): relation "ordrs" does not exist
  select id, item from ordrs where qty > $1
                       ^^^^^
  hint: did you mean "orders"? check the table's name and schema, and that the migration creating it has run
```

`pg.explain(error, sql)` gives that text (`pg.explain(error)` for an error with no query). `db.describe(sql)` gives the columns a query's result will have, without running it. `pg.tokens(sql)` gives the SQL as tokens (keywords, names, text, numbers, parameters, operators, comments) for colouring it. A program's tests can run `db.check` on each of its queries against a test database, so a wrong column fails a test, not production; [tests/live](tests/live/README.md) does this.

### A schema file

A program can keep its tables in `db/schema.sql`, next to its `kavach.toml`. Then each `sql"…"` literal is checked against it when compiled, with no database (Kavach spec 10.15, `schema?`):

```sql
-- db/schema.sql
create table orders (id bigint primary key, item text, owner text);
```

```
error: sql: no table "ordrs" in db/schema.sql (did you mean "orders"?)
error: sql: no column "colour" in table "orders" of db/schema.sql (add it in db/schema.sql, or check its name)
```

The file is read for `create table`, `create view` and `alter table … add column`. Names fold to lower case unless quoted, as in PostgreSQL. A query's `with` names, table functions (`generate_series(…)`), `pg_catalog` and `information_schema` are never flagged. A program with no `db/schema.sql`, or one that creates no tables, gets the syntax checks only. The file is not run: migrations still make the tables.

## Pools and transactions

A server answers requests on every core at once, so it shares a pool, never one `Client`:

```kavach
const db_pool = try pg.pool(settings, size: 10)    // one connection opened now: wrong settings fail at start

fn handle(p: pg.Pool, id: Int) -> [Order] ! PgError uses Net {
    // A connection for the work, given back after it, on failure too;
    // PgError.Busy if all 10 stay taken for 2 seconds.
    try p.using(db => try db.query<Order>(sql"select id, item, qty, note from orders where id = $1", [json.of(id)]), within: 2.seconds)
}
```

`p.take()` and `p.give(db)` do the same in two steps, for a connection held across several calls; `using` can't forget to give it back. A task cancelled inside `using` closes its connection and frees the slot; one cancelled between `take` and `give` loses the slot, so a task that may be cancelled uses `using`. `take` and `using` with no `within` wait for as long as it takes. A connection that sat idle over a second is asked first, with an empty query, whether it still works: one the server closed meanwhile (a restart, an idle timeout) is replaced, and the task never sees it. `p.ping(within: 1.seconds)` checks that the database answers, for a readiness probe. `give` rolls back a transaction left open and resets the session (settings, role, temporary tables, locks), so nothing of one request reaches the next. A broken connection, or one given back in the middle of a query, is closed, and a new one is opened in its place when needed.

```kavach
const added = try pg.transaction(db, tx => {
    const _ = try tx.exec(sql"update stock set qty = qty - $1 where item = $2", [json.of(n), json.of(item)])
    try tx.exec(sql"insert into orders (item, qty) values ($1, $2)", [json.of(item), json.of(n)])
})
```

The transaction is committed when the work succeeds and rolled back when it fails, even when the work caught a failed statement's error (`PgError.RolledBack`). Inside another transaction it is a savepoint, so only its own work is undone.

## Migrations

`pg.migrate` applies the migrations the database doesn't have yet, in order of version, and records each in the table `kavach_migrations`. Call it when the program starts:

```kavach
use pg.migrations.{Migration}

const applied = try pg.migrate(db, [
    Migration(version: 1, name: "orders", sql: script"create table orders (id bigserial primary key, item text not null)"),
    Migration(version: 2, name: "orders by item", sql: script"create index concurrently orders_item on orders (item)", transaction: false),
])
```

- `p.migrate(list)` does the same through a pool, taking a connection and giving it back.
- Each migration runs in its own transaction, so a failure leaves nothing of it. The error shows the failing statement with the problem marked. `transaction: false` is for statements that can't run inside one.
- Programs starting at the same time take turns, through an advisory lock.
- Changing a migration after it was applied, running an older program on a newer database, or adding a migration below the newest applied version (say 2, when 3 is applied: it would run against a database it wasn't written for), is refused before anything runs, with every reason listed. Give a late migration a version above the newest.
- `db.script(script"…")` runs several statements with no parameters.

## Several statements in one round trip

`db.batch` sends several statements at once and reads all their answers, so the network's delay is paid once:

```kavach
const answers = try db.batch([
    Step(sql: sql"update stock set qty = qty - 1 where item = $1", params: [json.of(item)]),
    Step(sql: sql"insert into orders (item, qty) values ($1, 1)", params: [json.of(item)]),
    Step(sql: sql"select qty from stock where item = $1", params: [json.of(item)]),
])
const left = try answers[2].rows_as<Stock>()      // answers[1].changed() == 1
```

- The statements form one transaction: when one fails, none is kept. Inside a transaction, the batch fails as one statement would.
- The error is `PgError.Step(index, error)`, with the failed statement's index from 0. `pg.explain(e, steps[index].sql)` marks the problem in its SQL.
- Each statement is checked before anything is sent, as a single query is.
- The first time a batch uses statements, pg prepares them all together, in one more round trip; after that, they are kept prepared.
- A batch sends at most 64 KB of SQL and values. More could make both sides wait on each other; load many rows with `copy_in` instead.

## Loading and reading many rows

`copy_in` loads rows with `COPY`, PostgreSQL's fast way to load data, and `copy_out` reads them back. The table and column names are quoted; the values travel as data, never as SQL:

```kavach
const loaded = try db.copy_in("orders", ["item", "qty"], [[json.of("pen"), json.of(2)], [json.of("ink"), json.of(none)]])
const rows = try db.copy_out("orders", ["item", "qty"])   // [["pen", "2"], ["ink", none]]
```

`copy_out` gives each value as the server writes it, as text, and `none` for NULL. The answer is bounded by `max_result`. A `COPY … TO STDOUT` sent through `query` or `exec` is refused, with a pointer to `copy_out`.

## Notifications

`LISTEN` and `NOTIFY` send messages between programs through the database:

```kavach
try listener.listen("orders")                      // a connection of its own, not from a pool
try other.notify("orders", "order 42 paid")        // channel and text travel as values
for note in try listener.wait(5.seconds) {         // what came, waiting up to 5 s for one
    print(`{note.channel}: {note.payload}`)
}
```

Notifications that arrive during other queries are kept for the next `wait`. A pool's reset stops all listening, so a listener keeps its own connection.

## Through PgBouncer

A connection pooler in transaction mode, such as PgBouncer, hands each transaction to any of its server connections. Set `via_pooler: true` when connecting through one:

```kavach
const s = Settings(address: "pgbouncer:6432", user: "shop", password: try env("DB_PASSWORD"), database: "shop", via_pooler: true)
```

- The server's `statement_timeout` isn't sent, since PgBouncer refuses startup settings it doesn't track. The client's own timeout still applies.
- A pool doesn't reset sessions: the pooler shares server connections between transactions.
- `migrate` refuses: run migrations over a direct connection.
- Prepared queries need PgBouncer 1.21 or later, with `max_prepared_statements` above 0. Otherwise set `statements: 0`, and each query is sent whole every time.

Connecting through PgBouncer without `via_pooler` fails, and the error says to set it.

## TLS

TLS is on by default. pg asks the server for TLS first (`SSLRequest`), as libpq does, so it works with every PostgreSQL and with poolers. A server that doesn't offer TLS is refused: pg never falls back to plain text. The server's certificate must be valid for the host name in `address`. Kavach checks it, and there is no way to turn the check off ([decision 0004](docs/decisions/0004-tls-asked-for-first.md)).

For PostgreSQL 17 and later, `direct_tls: true` starts TLS at once, which saves a round trip on connecting. pg then offers the protocol name `postgresql` and refuses a server that doesn't agree to it.

A server whose certificate a company's own authority signed needs that authority's certificate, as PEM text:

```kavach
const s = Settings(address: "db.internal:5432", user: "shop", password: try env("DB_PASSWORD"), database: "shop", roots: try fs.read_text("/etc/ssl/company-ca.pem"))
```

For a server that asks the client to prove who it is (`clientcert` in `pg_hba.conf`), give `cert` (PEM) and `key`, which is a secret.

## Limits

Every wait and every answer is bounded ([decision 0003](docs/decisions/0003-bounded-by-default.md)):

| Setting | Default | What it does |
|---|---|---|
| `timeout` | 30 seconds | The server cancels a longer statement (`statement_timeout`); the client stops waiting 5 s later |
| `connect_timeout` | 10 seconds | The longest connecting may take |
| `max_result` | 256 MB | A larger answer fails, and the connection is closed |
| `statements` | 256 | Prepared queries kept per connection |
| `reset` | `true` | A pool resets each connection's session before another task gets it |
| `lifetime` | 30 minutes | A pool closes an older connection and opens a new one |
| `via_pooler` | `false` | `true` through PgBouncer in transaction mode: see above |
| `require_channel_binding` | `false` | `true` refuses to sign in unless the channel is bound to the server's certificate |
| `direct_tls` | `false` | `true` starts TLS at once (PostgreSQL 17 and later): one round trip less on connecting |
| `keepalive` | 60 seconds | After this long with nothing received, the system probes the server every third of it and drops the connection after 3 probes with no answer, so a server gone without a word is noticed; `0.ms` turns it off, else 3 seconds to 9 hours |
| `socket` | `""` | The path of the server's Unix socket on this machine: see below |

A query stays prepared while its tables change. When a migration changes a column or its type, pg notices and prepares the query again, once, and the program sees only the answer. Inside a transaction, an error the server gave has already failed the transaction, so there you get the error. One change gives no error to notice: a column altered from `real` or `double precision` to `numeric` keeps getting values rounded to the old type from connections opened before. Restart the program after such a migration.

A server on the same machine can be reached through its Unix socket, without TCP or TLS. The server can then sign the program in by who runs it (`peer` in `pg_hba.conf`), with no password. pg takes that only over a socket and only when `password` is `""`: a password given must be proven, as over TCP:

```kavach
const db = try pg.connect(Settings(address: "", user: "shop", password: "", database: "shop", socket: "/var/run/postgresql/.s.PGSQL.5432"))
```

When the client stops waiting, it also asks the server to cancel the statement. `db.cancel()` does the same from any task holding the client: the running statement fails with 57014, and the connection stays usable. `p.take(within: d)` bounds the wait for a pooled connection.

## Safe by default

| Risk | What pg does |
|---|---|
| SQL injection | Every query goes through the extended protocol: the SQL is sent alone, then the values (`$1`, `$2`, …). A value can't change the query, whatever it holds, and message lengths are checked before sending, so a huge value can't smuggle messages either |
| Passwords on the wire | Only SCRAM-SHA-256: the password never crosses the network. Cleartext and MD5 sign-in are refused |
| A fake server | Signing in is a strict state machine: every step in order, and the server must prove it knows the password (SCRAM's server signature) before it may say "signed in". The one exception is a Unix socket with no password given |
| Eavesdropping | TLS by default (`tls: true`), with the server's certificate checked by Kavach; turn it off only for a local socket |
| A man in the middle with a valid certificate | Over TLS, signing in is bound to the server's certificate (SCRAM-SHA-256-PLUS, RFC 5929) whenever the server offers it; a proxy that strips that offer is caught by the server. `require_channel_binding: true` refuses to sign in unbound |
| A hostile server | Messages over 64 MB, answers over `max_result`, SCRAM messages over 4 KB, iteration counts over 100 000, encodings other than UTF-8, and malformed messages are refused; a server that stops answering times out |
| Leaks in errors | Errors hold the SQLSTATE code, message, hint, position and schema names. Never the server's `detail` or `where` (they can repeat values), never the query's values, and a data error's quoted value is cut out; control characters are removed; the password is a `secret` field |
| One request reaching the next | A pool rolls back a transaction left open and resets the session before it reuses the connection |

## Rows into records

Columns are matched to the record's fields by name; columns the record has no field for are skipped, so a migration that adds one doesn't break `select *` (`db.check<T>` warns about them). Booleans, whole numbers, floats, exact numerics (all digits kept), JSON and JSONB become their JSON values. Arrays become lists (`[Int]`, `[[String?]]`, NULL elements as `none`). A `json` value with a key written twice can't be a JSON object in Kavach, so it arrives as its text; `jsonb` never has one. Dates, times of day and timestamps fill `std.time`'s `Date`, `Time` and `DateTime` fields; a `timestamptz` arrives in UTC, and `infinity` fails with a clear problem. `bytea` fills a `Bytes` field (it arrives as base64 text, the form Kavach gives `Bytes` in JSON), or a `String` field with the base64; `db.check<T>` refuses a text column for a `Bytes` field. Intervals arrive as ISO 8601 durations (`P1Y2M3DT4H5M6.5S`), since pg sets `IntervalStyle` to `iso_8601`, and fill a `time.Period` field. `uuid`, `inet` and `cidr` columns fill `Uuid`, `IpAddress` and `Cidr` fields. All of these can fill a `String` field too, and other types arrive as text.

Values go the other way the same: `json.of(day)` for a `Date`, and a list for an array parameter, so `sql"select id from orders where id = any($1)"` takes `[json.of(ids)]`. A list given for a `json` or `jsonb` parameter goes as JSON. A `bytea` parameter takes `json.of(bytes)` (base64 text) and sends those bytes; text that isn't base64 goes as written, so PostgreSQL's own `\x` hex works too. With `statements: 0`, pg asks the server for the parameters' types first when a statement is given a list or text that reads as base64, which costs one round trip. A row that doesn't fit the record fails with every problem listed (`PgError.Decode`); `db.check<T>` finds those before any row is read.

## Not yet

- Binary formats.
- PostgreSQL 13 servers must store passwords as SCRAM (`password_encryption = scram-sha-256`): pg refuses MD5.

The [audit](docs/audit.md) lists every issue found in pg and in other drivers, what was fixed, how it is tested, and the speed measured.

The order of work is in [docs/todo.md](docs/todo.md).

## Files

| File | What |
|---|---|
| [src/lib.kav](src/lib.kav) | The types (`Settings`, `PgError`, `Query`, `Script`, `Client`, `Pool`, `Step`, `Answer`), the `sql` and `script` tags, and the package's functions (`connect`, `pool`, `transaction`, `migrate`, `dynamic`, `check_sql`, `explain`) |
| [src/queries.kav](src/queries.kav) | `Client`'s queries: `query`, `exec`, `batch`, `check`, `describe`, `script`; prepared statements, re-prepared when stale |
| [src/preparing.kav](src/preparing.kav) | Preparing statements: one, or a batch's new ones together in one round trip; a statement's parameter types and columns |
| [src/notifications.kav](src/notifications.kav) | `listen`, `notify`, `wait` |
| [src/pooling.kav](src/pooling.kav) | `Pool`'s methods: `using`, `take`, `give`, `migrate`, `ping` |
| [src/link.kav](src/link.kav) | One connection's plumbing: reading answers, timeouts, limits, the busy flag, COPY data |
| [src/statements.kav](src/statements.kav) | The prepared queries a connection keeps |
| [src/errors.kav](src/errors.kav) | `PgError` from the parts' errors; `explain` |
| [src/auth.kav](src/auth.kav) | Signing in, as a strict state machine |
| [src/tx.kav](src/tx.kav) | Transactions and savepoints |
| [src/copy.kav](src/copy.kav) | `copy_in` and `copy_out`: the statements, and rows in COPY's text format both ways |
| [src/certs.kav](src/certs.kav) | The server certificate's hash for SCRAM channel binding (RFC 5929) |
| [src/dial.kav](src/dial.kav) | Opening a connection (settings checked, TLS, ALPN) and a CancelRequest |
| [src/checking.kav](src/checking.kav) | `db.check`: a query against the live database |
| [src/migrations.kav](src/migrations.kav) | `Migration`, and applying the plan (made by `sql.migrations`) under a lock |
| [src/arrays.kav](src/arrays.kav) | PostgreSQL arrays in text form as lists |
| [src/lex.kav](src/lex.kav) | SQL as tokens, as PostgreSQL reads it |
| [src/schema.kav](src/schema.kav) | A query against the program's `db/schema.sql`: tables it doesn't create, columns an `insert` or `update` names that its table lacks |
| [src/syntax.kav](src/syntax.kav) | `check_sql` and `check_script`, the literals' checkers: what can be seen wrong without a database |
| [src/server.kav](src/server.kav) | The server's errors: safe fields, condition names, advice |
| [src/shape.kav](src/shape.kav) | PostgreSQL's types for `sql.fit`, which tells whether a result fits a record; do values fit their parameters |
| [src/wire.kav](src/wire.kav) | The messages a client sends |
| [src/read.kav](src/read.kav) | Reading the server's messages |
| [src/scram.kav](src/scram.kav) | SCRAM-SHA-256 |
| [src/saslprep.kav](src/saslprep.kav) | SASLprep: a password prepared as PostgreSQL prepares it, so a non-ASCII one signs in |
| [src/stringprep.kav](src/stringprep.kav) | RFC 3454's tables, which SASLprep reads; generated, not edited by hand |
| [src/values.kav](src/values.kav) | Rows to JSON, parameters to text |
| `src/*.test.kav` | Tables of cases next to the modules: values, arrays, syntax, schema files, shapes, SASLprep, server messages, SCRAM, signing in ([tests/README.md](tests/README.md) lists them) |
| [tests/](tests/README.md) | How pg is tested, and every combination covered; [tests/live/](tests/live/README.md) runs the checks against real servers |
| [docs/](docs/README.md) | The audit, decisions, the to-do list, what pg needs from Kavach |
| `vendor/sql/` | A copy of kavach-sql's `sql` package ([decision 0005](docs/decisions/0005-a-copy-of-sql.md)), not edited here |
| [scripts/](scripts/README.md) | Repository checks and git hooks |

## Licence and contributing

[MIT](LICENSE): anyone may use, copy, change, publish and sell this code, in open or closed programs, as long as the licence text stays with it.

Contributions are welcome: open an issue or a pull request. What you send is published under the same licence. [AGENTS.md](AGENTS.md) holds the rules and the checks to run first.
