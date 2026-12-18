#!/bin/sh
# Runs the live tests (tests/live) against throwaway servers in Docker, as
# tests/README.md describes: PostgreSQL in each version given, a TLS server,
# an expired one, PostgreSQL 16 with TLS, one signed with SHA-384, PgBouncer
# and Toxiproxy. Every container is removed at the end, even after a failure.
# Twin: scripts/test-live.ps1 (keep both in sync).
#
#   sh scripts/test-live.sh                  # PostgreSQL 17
#   sh scripts/test-live.sh 13 14 15 16 17 18
#   NATIVE=1 sh scripts/test-live.sh 17      # build natively, then run
#   KAVACH=E:/path/kavach.exe sh scripts/test-live.sh
#
# It uses only containers it names kavach-pg-*, kavach-pgbouncer and
# kavach-toxiproxy, and the network kavach-pg-net. Never point it at a
# database that matters: the tests create and drop tables.

set -eu
cd "$(dirname "$0")/.."
root=$(pwd)
kavach=${KAVACH:-kavach}
versions=${*:-17}
names="kavach-pg-test kavach-pg-tls kavach-pg-expired kavach-pg-old kavach-pg-384 kavach-pgbouncer kavach-toxiproxy"
work=$(mktemp -d)

cleanup() {
    docker rm -f $names >/dev/null 2>&1 || true
    docker network rm kavach-pg-net >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT INT TERM

# A password for this run only; it is never printed.
PG_TEST_PASSWORD=$(openssl rand -hex 16)
export PG_TEST_PASSWORD

# Certificates: an authority, another one, the server's (for localhost
# only), an expired one, and one signed with SHA-384.
cd "$work"
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 2 -subj "/CN=test-ca" 2>/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -keyout other.key -out other.crt -days 2 -subj "/CN=other-ca" 2>/dev/null
printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' > ext.cnf
for kind in server expired sha384; do
    mkdir -p "$kind"
    openssl req -newkey rsa:2048 -nodes -keyout "$kind/server.key" -out "$kind/server.csr" -subj "/CN=localhost" 2>/dev/null
done
openssl x509 -req -in server/server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out server/server.crt -days 2 -extfile ext.cnf 2>/dev/null
openssl x509 -req -sha384 -in sha384/server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out sha384/server.crt -days 2 -extfile ext.cnf 2>/dev/null
# Expired: valid for one day in 2020, through `openssl ca`.
mkdir -p db && : > db/index.txt && echo 01 > db/serial
cat > ca.cnf <<EOF
[ca]
default_ca = test
[test]
dir = $work
database = $work/db/index.txt
serial = $work/db/serial
new_certs_dir = $work/db
default_md = sha256
policy = any
copy_extensions = none
[any]
commonName = supplied
[ext]
subjectAltName = DNS:localhost
extendedKeyUsage = serverAuth
EOF
openssl ca -batch -config ca.cnf -cert ca.crt -keyfile ca.key -extensions ext \
    -startdate 20200101000000Z -enddate 20200102000000Z \
    -in expired/server.csr -out expired/server.crt 2>/dev/null
# PgBouncer reads the key as a user of its own.
chmod a+r server/server.key
cd "$root"

# A server with TLS on, from the certificate folder `$2`, image `$3`, on port `$4`.
tls_server() {
    docker run --rm -d --name "$1" --network kavach-pg-net -p "127.0.0.1:$4:5432" -p "[::1]:$4:5432" \
        -e POSTGRES_USER=kv -e POSTGRES_PASSWORD="$PG_TEST_PASSWORD" -e POSTGRES_DB=kv \
        -v "$work/$2:/certs:ro" "$3" \
        sh -c 'cp /certs/server.* /tmp/ && chown postgres /tmp/server.* && chmod 600 /tmp/server.key && exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/tmp/server.crt -c ssl_key_file=/tmp/server.key' >/dev/null
}

wait_ready() {
    for _ in $(seq 1 60); do
        if docker exec "$1" pg_isready -U kv -d kv -h 127.0.0.1 >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
    done
    echo "$1 did not start" >&2
    return 1
}

for v in $versions; do
    echo "== PostgreSQL $v"
    docker rm -f $names >/dev/null 2>&1 || true
    docker network create kavach-pg-net >/dev/null 2>&1 || true
    # On Linux the server's Unix socket is shared with this machine, so
    # the socket tests run; Docker on Windows and macOS can't share one.
    socket_mount=""
    unset PG_TEST_SOCKET
    if [ "$(uname -s)" = Linux ]; then
        mkdir -m 777 "$work/sock-$v"
        socket_mount="-v $work/sock-$v:/var/run/postgresql"
        export PG_TEST_SOCKET="$work/sock-$v/.s.PGSQL.5432"
    fi
    # PostgreSQL 13 stores passwords as MD5, which pg refuses, unless it is
    # set up with SCRAM.
    # shellcheck disable=SC2086
    docker run --rm -d --name kavach-pg-test --network kavach-pg-net -p 127.0.0.1:55432:5432 $socket_mount \
        -e POSTGRES_USER=kv -e POSTGRES_PASSWORD="$PG_TEST_PASSWORD" -e POSTGRES_DB=kv \
        -e POSTGRES_INITDB_ARGS=--auth-host=scram-sha-256 -e POSTGRES_HOST_AUTH_METHOD=scram-sha-256 "postgres:$v-alpine" >/dev/null
    tls_server kavach-pg-tls server postgres:17-alpine 55433
    tls_server kavach-pg-expired expired postgres:17-alpine 55434
    tls_server kavach-pg-old server postgres:16-alpine 55435
    tls_server kavach-pg-384 sha384 postgres:17-alpine 55436
    for n in kavach-pg-test kavach-pg-tls kavach-pg-expired kavach-pg-old kavach-pg-384; do
        wait_ready "$n"
    done
    if [ -n "$socket_mount" ]; then
        # On the socket, kv signs in with its password and others without.
        docker exec -u postgres kavach-pg-test sh -c \
            'f=$PGDATA/pg_hba.conf && { echo "local all kv scram-sha-256"; cat "$f"; } > /tmp/hba && cat /tmp/hba > "$f" && pg_ctl reload' >/dev/null
    fi
    docker run --rm -d --name kavach-pgbouncer --network kavach-pg-net \
        -p 127.0.0.1:56432:5432 -p "[::1]:56432:5432" -v "$work/server:/certs:ro" \
        -e DATABASE_URL="postgres://kv:$PG_TEST_PASSWORD@kavach-pg-test:5432/kv" -e POOL_MODE=transaction \
        -e AUTH_TYPE=scram-sha-256 -e MAX_PREPARED_STATEMENTS=200 \
        -e CLIENT_TLS_SSLMODE=allow -e CLIENT_TLS_CERT_FILE=/certs/server.crt -e CLIENT_TLS_KEY_FILE=/certs/server.key \
        edoburu/pgbouncer:latest >/dev/null
    docker run --rm -d --name kavach-toxiproxy --network kavach-pg-net -p 127.0.0.1:8474:8474 \
        -p 127.0.0.1:56666:6666 -p 127.0.0.1:56667:6667 ghcr.io/shopify/toxiproxy:2.12.0 >/dev/null
    sleep 2

    export PG_TEST_ROOTS="$work/ca.crt" PG_TEST_TLS_PORT=55433 PG_TEST_EXPIRED_PORT=55434 \
        PG_TEST_OLD_PORT=55435 PG_TEST_SHA384_PORT=55436 PG_TEST_BOUNCER_PORT=56432 \
        PG_TEST_BOUNCER_ROOTS="$work/ca.crt" PG_TEST_TOXIPROXY=http://127.0.0.1:8474
    cd "$root/tests/live"
    if [ "${NATIVE:-}" = 1 ]; then
        "$kavach" build src/main.kav -o "$work/live"
        "$work/live"
    else
        "$kavach" run src/main.kav
    fi
    cd "$root"
done
echo "live tests passed: PostgreSQL $versions"
