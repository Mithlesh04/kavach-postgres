# Rules for Working on pg

These rules apply to everyone who changes this repository: people, AI assistants and AI agents. `CLAUDE.md` imports this file, so Claude Code sessions load it automatically.

If a rule here conflicts with a request, follow the request and say which rule it breaks.

## 1. Where things stand

- `pg` is a PostgreSQL client written in [Kavach](https://github.com/mithlesh04/kavach), as a package any Kavach program can use. What comes next is in the [to-do list](docs/todo.md).
- Test everything: `kavach test` at the root.
- Test against real servers: `sh scripts/test-live.sh 17` (Windows: `powershell -File scripts/test-live.ps1 17`); see [tests/README.md](tests/README.md).
- Check the repository: `sh scripts/check-repo.sh` (Windows: `powershell -File scripts/check-repo.ps1`).
- The Kavach language spec is the source of truth for the language. This package's own are its [decision records](docs/decisions/README.md) and the [PostgreSQL protocol documentation](https://www.postgresql.org/docs/current/protocol.html).

## 2. Where things go

| I am adding… | Put it in |
|---|---|
| Package code | `src/<topic>.kav`, one responsibility per file |
| A test of a story across several calls | `src/<topic>.test.kav` |
| A test that needs a running PostgreSQL | `tests/live/` |
| A big or hard-to-undo choice | `docs/decisions/NNNN-short-title.md` + a row in its README |
| Plans and order of work | `docs/todo.md` |
| Something pg needs from Kavach | `docs/kavach-needs.md`, then tell the Kavach maintainers (section 7) |
| A repository script | `scripts/<verb>-<thing>.sh` **and** `.ps1` |

If nothing fits, stop and ask. Don't create a new top-level folder without a decision record.

**Search first.** If a file covers the topic, edit it. Never write the same thing in two places: write it once and link to it.

**Names:** lowercase `kebab-case` for files and folders, `snake_case` for Kavach module files. Numbers only where order matters (decisions).

**Connect it.** A new folder gets a `README.md` with a table of its contents. A new source file gets a row in the table at the end of [README.md](README.md).

## 3. What pg depends on

- **Kavach, its standard library and the copy of `sql` in `vendor/sql`.** Nothing is fetched, so any program can install pg alone. Never edit the copy: [decision 0005](docs/decisions/0005-a-copy-of-sql.md) says how to refresh it.
- Every `pub` function declares the capabilities it uses. Database calls say `uses Net`; users grant it with `can = ["Net"]`.

## 4. Security rules

pg is "secure by default". Keep it.

- **Never weaken a default** (TLS on, SCRAM-SHA-256 only, the server must prove itself, values sent apart from the SQL, size limits) without a decision record.
- **Never hand-write cryptography.** Use `std.crypto`.
- **Never put a value or a secret in an error.** Errors may hold the SQL's position, codes and schema names. Never the server's `detail` or `where` fields (they can echo values), never query parameters, never the password.
- **Refuse, don't repair.** A message that is malformed or too large is refused.
- **Every security rule has a test** that shows the attack being refused.

## 5. File length: 500 lines maximum

No file we write may be longer than 500 lines. Near 400, split it by responsibility. The check script enforces it.

## 6. Testing

- Prefer `example` clauses, `require`/`ensure` and `invariant` over `test` blocks: `kavach test` generates tests from them.
- Write a `test` block for a story across several calls, such as a recorded server exchange.
- A change to how pg talks to the server is also run against a live server (`tests/live/`), PostgreSQL 17 at least.
- Every bug fix comes with a test that fails before the fix.
- Never call work done with failing tests. If you could not run something, say so.

## 7. Working with Kavach

When pg needs something the language or standard library should give:

1. Check that it doesn't exist already: the Kavach spec, and `kavach query find`.
2. Add a row to [docs/kavach-needs.md](docs/kavach-needs.md): what, why, a minimal repro for bugs.
3. Tell the Kavach maintainers. Until it lands, use a workaround, and mark it in the code and in the to-do.
4. Never copy Kavach's own code into pg, and never build or edit inside a Kavach checkout another session works in.

## 8. Writing style

Plain, simple English with short sentences: many readers are not native speakers. Every rule gets a short code example. Say what is not decided yet.

## 9. Before you finish

1. `kavach test` at the root: everything passes.
2. `kavach fmt --check` on what you changed.
3. `sh scripts/check-repo.sh`: no long files, no broken links.
4. Indexes and READMEs list exactly what exists.
5. Report what you changed, what you checked, and what you could not check.

## 10. Commits

- Only when asked. Subject: at most 60 characters, imperative ("Add", "Fix"), no period. Optional body: why, at most 8 lines of 72 characters.
- One logical change per commit. Never commit secrets, `.env` files, `kavach_modules/` or `.kavach/`.
- `scripts/hooks/commit-msg` checks these rules. Install it once per clone: `sh scripts/install-hooks.sh` (Windows: `powershell -File scripts/install-hooks.ps1`). Never bypass it with `--no-verify`.
