# 0005. pg carries a copy of `sql`, for now

- **Status:** Accepted
- **Date:** 2026-12-18

## Context

pg uses `sql`, what every SQL driver shares, from [kavach-sql](https://github.com/Mithlesh04/kavach-sql). Kavach 1.0.1 refuses a fetched package that has a git dependency of its own, so a program naming pg by its URL didn't build.

## Decision

`vendor/sql` is a copy of kavach-sql's `packages/sql`, and pg depends on it by path, named `pg_sql`. It is never edited here. To refresh it, from a kavach-sql clone beside this one:

```
sh scripts/copy-sql.sh ../kavach-postgres/vendor/sql
```

When a Kavach release installs dependencies of dependencies, the copy goes and pg depends on kavach-sql again. The other choices are in [kavach-sql's decision 0004](https://github.com/Mithlesh04/kavach-sql/blob/main/docs/decisions/0004-drivers-carry-a-copy-of-sql.md).

## Consequences

- pg installs alone, with nothing else to fetch.
- A fix in `sql` reaches pg's users when the copy is made again and pg is released.
