# 0003. Time, size and session are bounded by default

- **Status:** Accepted
- **Date:** 2026-11-12

## Context

The audit ([audit.md](../audit.md)) found three ways a running program could be hurt by default:
- **Time.** A statement longer than Kavach's 30-second network deadline failed on the client but still committed on the server.
- **Size.** An answer of any size was held in memory.
- **Session.** A pooled connection passed its session state to the next task.

## Decision

- `Settings.timeout` (default 30 seconds) is sent to the server as `statement_timeout`, so the server cancels a statement that runs longer. The client waits 5 seconds more before it gives up. A longer job asks for it:

```kavach
const report = try pg.connect(Settings(address: a, user: u, password: p, database: d, timeout: 10.minutes))
```

- `Settings.max_result` (default 256 MB) caps one answer. Past it, the call fails and the connection is closed.
- A pool resets each connection's session before another task gets it. The reset does what `DISCARD ALL` does, but keeps the prepared queries. It is sent with the connection's next request, so it costs no extra round trip. `Settings.reset: false` turns it off, for a program whose tasks share one identity and set nothing.
- `connect` refuses `Settings` out of range.

## Rejected

- **No timeout, as libpq has.** One stuck query then holds a connection forever.
- **`DISCARD ALL` on every return to the pool.** It throws away the prepared queries, so each later query needs an extra round trip.
- **Resetting only what a task changed.** Telling what a statement changed would mean reading every statement; a missed case leaks a role or a `search_path`.

## Consequences

Long reports and migrations must set a longer `timeout`. A program that sets session state on purpose and relies on it across `take` and `give` must turn `reset` off.
