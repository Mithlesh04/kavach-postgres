# 0001. pg lives in its own repository

- **Status:** Accepted
- **Date:** 2026-11-12

## Context

pg was first written inside Rath, the web framework, as `rath/packages/pg`. A maintainer decided (2026-11-12) that database drivers are packages, not part of Kavach's standard library, so they can change and be released without a new Kavach version. A maintainer then asked that pg not be part of Rath either: a program that only needs PostgreSQL should not have to fetch a web framework.

## Decision

- pg has its own repository, with the package at its root. A program adds it like this:

```toml
[dependencies]
pg = { git = "https://…/kavach-postgres", can = ["Net"] }
```

- pg depends on Kavach and its standard library only. It keeps a private copy of Base64 (`src/base64.kav`) until Kavach has `std.base64`.
- Rath uses pg as any other program does.

## Rejected

- **pg inside Rath:** non-web programs would need Rath's repository to use PostgreSQL.
- **pg in Kavach's standard library:** drivers change faster than the language, and a maintainer wants them as packages.

## Consequences

pg has its own rules (AGENTS.md), checks and to-do list. Changes Rath needs from pg are asked for here, like any user's.
