# Decision Records

One file per important decision: what was decided, why, and what was rejected.

## Index

| # | Decision | Status |
|---|---|---|
| [0001](0001-own-repository.md) | pg lives in its own repository | Accepted |
| [0002](0002-queries-checked-early.md) | Queries are checked as early as possible, and errors point at the SQL | Accepted |
| [0003](0003-bounded-by-default.md) | Time, size and session are bounded by default | Accepted |
| [0004](0004-tls-asked-for-first.md) | TLS is asked for first, as libpq does; direct TLS is a setting | Accepted |
| [0005](0005-a-copy-of-sql.md) | pg carries a copy of `sql`, until Kavach installs dependencies of dependencies | Accepted |

## Template

```markdown
# NNNN. Title

- **Status:** Proposed | Accepted | Replaced by NNNN
- **Date:** YYYY-MM-DD

## Context
What problem, and what constraints.

## Decision
What we chose, with a short example.

## Rejected
What else we looked at, and why not.

## Consequences
What follows, good and bad.
```
