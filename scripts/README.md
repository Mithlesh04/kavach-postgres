# Scripts

Repository helpers. Each has a `.sh` and a `.ps1` twin, kept in step, so every script works on Linux, macOS and Windows.

| Script | What it does |
|---|---|
| `check-repo.sh` / `check-repo.ps1` | Fails on any file over 500 lines and on broken relative links in Markdown |
| `test-live.sh` / `test-live.ps1` | Starts throwaway servers in Docker (PostgreSQL in the versions given, TLS, PgBouncer, Toxiproxy), runs [tests/live](../tests/live/README.md) against each, and removes them |
| `install-hooks.sh` / `install-hooks.ps1` | Points git at `scripts/hooks/`, once per clone |
| `hooks/commit-msg` | Checks each commit message against [AGENTS.md section 10](../AGENTS.md#10-commits): a short subject, a short body (sh; Git for Windows runs it too) |
