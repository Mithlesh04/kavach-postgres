# 0002. Queries are checked as early as possible, and errors point at the SQL

- **Status:** Accepted
- **Date:** 2026-11-12

## Context

A maintainer asked (2026-11-12) for query syntax support: queries checked as far as possible, clear errors for a wrong database, table, column or query, and SQL words highlighted. A query is text, so most drivers only find mistakes when the query runs in production.

## Decision

A query is checked at four moments. Each one catches what it can, and every problem points at a place in the SQL.

| When | What runs | What it catches |
|---|---|---|
| 1. Compiling | `pg.check_sql`, run by the compiler on `sql"…"` literals, and `pg.check_script` on `script"…"` (Kavach spec 10.15, since 1df8cc9) | Unclosed strings, quoted names and comments; unbalanced brackets; a statement that starts with no command PostgreSQL knows; `{` or `}` outside text; two statements in one query; `$1` numbering gaps; `?` written for a parameter |
| 2. Before sending | The same `check_sql`, once per SQL text and connection | The same, for SQL made with `pg.dynamic` at run time |
| 3. Preparing | The server parses the query and describes it (Parse, Describe), once per SQL text and connection | Every mistake the server knows: syntax, a missing table, column or function, a wrong type. Then the result's columns against the record `T` (names and types, from `json.schema<T>()`), and the number of parameters |
| 4. On demand | `db.check<T>(sql)` | Steps 2 and 3 without running the query, plus notes: columns that may be NULL for a field that isn't optional, columns `T` doesn't read, and the closest names for a missing table. A test can check every query of a program against a database built from its migrations |

Errors show the SQL with the problem marked, like the compiler's errors:

```
error 42P01 (undefined_table): relation "ordrs" does not exist
  select id, item from ordrs where owner = $1
                       ^^^^^
  hint: did you mean "orders"?
```

`pg.tokens(sql)` gives the SQL as tokens (keywords, names, strings, numbers, parameters, operators, comments) for tools that colour it. Editors colour `sql"…"` literals, which declare `language "sql"`.

### Safe errors

An error holds the server's code, message, hint, position and the names of the schema, table, column, type and constraint. It never holds the server's `detail` or `where` fields, which can repeat values (`Key (email)=(a@b.c) already exists`), and never the query's parameters. `pg.explain(error, sql)` shows the SQL text, which the caller already has; parameters are never shown.

## Rejected

- **Checking only when the query runs:** the mistake shows up in production, and only for the code path that ran.
- **A schema file kept beside the code** (as some ORMs do): it goes stale. The database itself is the truth, checked in step 3 and in tests.
- **Rewriting `?` into `$1`:** two spellings for one thing. pg points at the `?` and says to write `$1`.

## Consequences

- Each connection keeps its prepared statements (a bounded cache), so steps 2 and 3 cost one round trip per SQL text, and later runs are faster than before: Bind and Execute only.
- Step 1 came with Kavach's tagged literals (1df8cc9): `query` takes a `Query`, which outside pg only a literal or the audited `pg.dynamic` makes, so a query can't be built from user input by mistake.
