# Live tests

These run pg against a real PostgreSQL, one check for each finding of the [audit](../../docs/audit.md) that needs a server. They print each error as `pg.explain` shows it, and panic at the first check that fails.

**The quick way:** `sh scripts/test-live.sh 13 14 15 16 17 18` at the repository's root (Windows: `powershell -File scripts/test-live.ps1 …`) starts every server below in Docker, runs the tests against each PostgreSQL version, and removes the containers. `NATIVE=1` builds the tests natively first. The rest of this page says what it does, for running a part by hand.

It needs PostgreSQL 13 or later, reachable at `127.0.0.1:55432`, with the user `kv` and the database `kv`. A throwaway one in Docker:

```
docker run -d --name kavach-pg-test -p 127.0.0.1:55432:5432 \
    -e POSTGRES_USER=kv -e POSTGRES_PASSWORD=<a test password> -e POSTGRES_DB=kv postgres:17-alpine
```

Then, from this folder:

```
PG_TEST_PASSWORD=<the same password> kavach run src/main.kav     # Linux, macOS, Git Bash
$env:PG_TEST_PASSWORD = "<the same password>"; kavach run src/main.kav   # PowerShell
```

The TLS checks run when `PG_TEST_ROOTS` names a certificate authority's PEM file; otherwise they are skipped. They need a second server with TLS on, at `localhost:55433` (both `127.0.0.1` and `::1`), whose certificate that authority signed for `localhost` only, and `other.crt`, another authority, beside `ca.crt`:

```
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 30 -subj "/CN=test-ca"
openssl req -x509 -newkey rsa:2048 -nodes -keyout other.key -out other.crt -days 30 -subj "/CN=other-ca"
openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj "/CN=localhost"
printf "subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n" > ext.cnf
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out server.crt -days 30 -extfile ext.cnf
docker run --rm -d --name kavach-pg-tls -p 127.0.0.1:55433:5432 -p "[::1]:55433:5432" \
    -e POSTGRES_USER=kv -e POSTGRES_PASSWORD=<the same password> -e POSTGRES_DB=kv -v "$PWD:/certs:ro" postgres:17-alpine \
    sh -c 'cp /certs/server.* /tmp/ && chown postgres /tmp/server.* && chmod 600 /tmp/server.key && exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/tmp/server.crt -c ssl_key_file=/tmp/server.key'
PG_TEST_ROOTS=$PWD/ca.crt PG_TEST_PASSWORD=<the same password> kavach run src/main.kav
```

Three more TLS checks run when their ports are set: `PG_TEST_EXPIRED_PORT`, a server whose certificate (from the same authority) has expired, made with `openssl ca -startdate 20200101000000Z -enddate 20200102000000Z`; `PG_TEST_OLD_PORT`, a PostgreSQL 16 server with TLS on, which takes TLS asked for first and refuses direct TLS; and `PG_TEST_SHA384_PORT`, a server whose certificate the authority signed with SHA-384 (`openssl x509 -req -sha384 …`), where signing in must bind the channel.

The forged-answer checks always run: a fake server on `127.0.0.1` answers pg's request for TLS with extra bytes, with `N` and with an error, and each is refused.

The PgBouncer checks run when `PG_TEST_BOUNCER_PORT` names a PgBouncer, in transaction mode, in front of the server:

```
docker network create kavach-pg-net      # and start the server with --network kavach-pg-net --name kavach-pg-test
docker run --rm -d --name kavach-pgbouncer --network kavach-pg-net -p 127.0.0.1:56432:5432 \
    -e DATABASE_URL=postgres://kv:<the same password>@kavach-pg-test:5432/kv -e POOL_MODE=transaction \
    -e AUTH_TYPE=scram-sha-256 -e MAX_PREPARED_STATEMENTS=200 edoburu/pgbouncer:latest
PG_TEST_BOUNCER_PORT=56432 PG_TEST_PASSWORD=<the same password> kavach run src/main.kav
```

With `PG_TEST_BOUNCER_ROOTS` naming `ca.crt`, pg also connects to the pooler over TLS, which it asks for first: give PgBouncer `-e CLIENT_TLS_SSLMODE=allow -e CLIENT_TLS_CERT_FILE=/certs/server.crt -e CLIENT_TLS_KEY_FILE=/certs/server.key -v "$PWD:/certs:ro"`, and publish its port on `[::1]` too.

The network-cut checks run when `PG_TEST_TOXIPROXY` names a Toxiproxy API in front of the server:

```
docker run --rm -d --name kavach-toxiproxy --network kavach-pg-net -p 127.0.0.1:8474:8474     -p 127.0.0.1:56666:6666 -p 127.0.0.1:56667:6667 ghcr.io/shopify/toxiproxy:2.12.0
PG_TEST_TOXIPROXY=http://127.0.0.1:8474 PG_TEST_PASSWORD=<the same password> kavach run src/main.kav
```

It ends with `live: all good`, after the speed numbers. Remove the container afterwards: `docker rm -f kavach-pg-test`.

The tests create and drop the tables `orders`, `visits`, `world`, `notes`, `combos`, `combos_pool` and `kavach_migrations`, set their own sessions' time zones, and kill one of their own connections: never point them at a database that matters.

| File | What |
|---|---|
| [kavach.toml](kavach.toml) | Uses pg from this repository, with `Net` |
| [src/main.kav](src/main.kav) | Runs the rest in order |
| [src/story.kav](src/story.kav) | Rows into records, the early checks, a migration, a pool shared by tasks, wrong database and password |
| [src/types.kav](src/types.kav) | Values of each common type, as they come back |
| [src/matrix.kav](src/matrix.kav) | Every type in every form: a value, NULL, arrays, as parameters, stored and read back; `uuid`, `interval`, `inet` and `cidr` into Kavach's `Uuid`, `Period`, `IpAddress` and `Cidr`; edge values |
| [src/zones.kav](src/zones.kav) | Timestamps read in sessions set to ten time zones, at eleven moments |
| [src/sockets.kav](src/sockets.kav) | Keepalive at every setting and its limits; on Linux, queries through the server's Unix socket (`PG_TEST_SOCKET`, set by the script) |
| [src/combos.kav](src/combos.kav) | Every operation under statement caches of 0, 1, 3 and 256; pools of 1, 2 and 5 under 1, 4 and 16 tasks |
| [src/outdated.kav](src/outdated.kav) | Prepared queries whose column changed its type: prepared again alone, in a batch and in a transaction; wrong values still refused; a `commit` in a batch never done twice |
| [src/tls_matrix.kav](src/tls_matrix.kav) | Every combination of the TLS settings against servers with and without TLS (run by `tls.kav`) |
| [src/safety.kav](src/safety.kav) | Timeouts, a killed connection, failed and nested transactions, the pool's reset, COPY, values kept out of errors, limits, positions, stale queries, the encoding, a 5 MB value |
| [src/features.kav](src/features.kav) | Migrations (once, in order, a broken one, a changed one, two programs at once), arrays into lists, notifications, loading rows with COPY, a pool's ping and lifetime, a password SASLprep changes |
| [src/batches.kav](src/batches.kav) | Batches (one round trip, all or none, checked first, the 64 KB limit, inside a transaction, no or a small statement cache, a stale query), COPY TO, a pool that stays busy, a pool whose idle connections the server closed, `using` giving the connection back after a failure and a cancel |
| [src/bouncer.kav](src/bouncer.kav) | Through PgBouncer: the refusal without `via_pooler`, prepared and unnamed queries, batches, transactions, a shared pool, migrations refused; TLS to the pooler |
| [src/cuts.kav](src/cuts.kav) | Through Toxiproxy: a cut in the middle of a query, a cut while idle, a stalled network |
| [src/tls.kav](src/tls.kav) | TLS through a private authority, asked for first and direct; an unknown authority, another authority, a wrong host name, a server without TLS and forged answers refused |
| [src/speed.kav](src/speed.kav) | Connecting, tiny queries, lookups, many rows, a pool under tasks |
