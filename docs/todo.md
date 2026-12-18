# To-do

In order. Remove an item when it is done.

1. **Rows through `json.decode_fields`** (Kavach S2): measure against today's ~250k rows/s, swapping the order of the two builds.
2. **Types:** binary formats where they are faster.
3. **pg without a copy of `sql`**, once a Kavach release installs dependencies of dependencies ([decision 0005](decisions/0005-a-copy-of-sql.md)).

## From the audit

The [audit](audit.md) lists what is still open. Work for pg itself, in order:

1. **Speed:** measured natively (2026-11-13), most of a row's cost is Kavach's `json.of` of the row's map (0.6 µs), then `json.decode_value` (0.5 µs); pg's value decoding is 0.2 µs, so choosing decoders once at prepare would save under a tenth. Item 1 above is the fix; one query at a time is bound by the network.

## Noted for later

- **Unix sockets off Linux:** `scripts/test-live.sh` tests the socket on Linux only, as Docker on Windows and macOS can't share one with the machine. A test there needs a PostgreSQL installed on the machine itself.
- **Checking who the server is on a socket** (libpq's `requirepeer`): `conn.peer_user()` gives the server's user id on Linux. Add a setting when someone needs it.
