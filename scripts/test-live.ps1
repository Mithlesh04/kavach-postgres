# Runs the live tests (tests/live) against throwaway servers in Docker, as
# tests/README.md describes: PostgreSQL in each version given, a TLS server,
# an expired one, PostgreSQL 16 with TLS, one signed with SHA-384, PgBouncer
# and Toxiproxy. Every container is removed at the end, even after a failure.
# Twin: scripts/test-live.sh (keep both in sync). Needs openssl on the PATH
# (Git for Windows has one).
#
#   powershell -File scripts/test-live.ps1                  # PostgreSQL 17
#   powershell -File scripts/test-live.ps1 13 14 15 16 17 18
#   $env:NATIVE = "1"; powershell -File scripts/test-live.ps1 17
#   $env:KAVACH = "E:\path\kavach.exe"; powershell -File scripts/test-live.ps1
#
# It uses only containers it names kavach-pg-*, kavach-pgbouncer and
# kavach-toxiproxy, and the network kavach-pg-net. Never point it at a
# database that matters: the tests create and drop tables.

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$kavach = if ($env:KAVACH) { $env:KAVACH } else { "kavach" }
$versions = if ($args.Count -gt 0) { $args } else { @("17") }
$names = @("kavach-pg-test", "kavach-pg-tls", "kavach-pg-expired", "kavach-pg-old", "kavach-pg-384", "kavach-pgbouncer", "kavach-toxiproxy")
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("kavach-pg-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $work | Out-Null

# Windows PowerShell 5.1 turns what a program writes to stderr into an
# error, even under 2>$null, so these functions go by the exit code alone.
function Invoke-Checked([string]$what, [scriptblock]$block) {
    $ErrorActionPreference = "Continue"
    & $block
    if ($LASTEXITCODE -ne 0) { throw "$what failed" }
}

function Remove-Servers {
    $ErrorActionPreference = "Continue"
    foreach ($n in $names) { docker rm -f $n 2>$null | Out-Null }
    docker network rm kavach-pg-net 2>$null | Out-Null
}

function Start-TlsServer([string]$name, [string]$certs, [string]$image, [int]$port) {
    $cmd = 'cp /certs/server.* /tmp/ && chown postgres /tmp/server.* && chmod 600 /tmp/server.key && exec docker-entrypoint.sh postgres -c ssl=on -c ssl_cert_file=/tmp/server.crt -c ssl_key_file=/tmp/server.key'
    Invoke-Checked "starting $name" { docker run --rm -d --name $name --network kavach-pg-net -p "127.0.0.1:${port}:5432" -p "[::1]:${port}:5432" -e POSTGRES_USER=kv -e "POSTGRES_PASSWORD=$env:PG_TEST_PASSWORD" -e POSTGRES_DB=kv -v "$(Join-Path $work $certs):/certs:ro" $image sh -c $cmd | Out-Null }
}

function Wait-Ready([string]$name) {
    $ErrorActionPreference = "Continue"
    for ($i = 0; $i -lt 60; $i++) {
        docker exec $name pg_isready -U kv -d kv -h 127.0.0.1 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { return }
        Start-Sleep -Seconds 1
    }
    throw "$name did not start"
}

try {
    # A password for this run only; it is never printed.
    $env:PG_TEST_PASSWORD = (openssl rand -hex 16)

    # Certificates: an authority, another one, the server's (for localhost
    # only), an expired one, and one signed with SHA-384.
    Push-Location $work
    "subjectAltName=DNS:localhost`nextendedKeyUsage=serverAuth`n" | Set-Content -Encoding ascii -NoNewline ext.cnf
    # Its own settings file: some builds of openssl come without one.
    "[req]`ndistinguished_name=dn`nx509_extensions=ca`n[dn]`n[ca]`nbasicConstraints=critical,CA:true`nsubjectKeyIdentifier=hash`n" | Set-Content -Encoding ascii -NoNewline openssl.cnf
    $env:OPENSSL_CONF = Join-Path $work "openssl.cnf"
    Invoke-Checked "the authority" { openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 2 -subj "/CN=test-ca" 2>$null }
    Invoke-Checked "the other authority" { openssl req -x509 -newkey rsa:2048 -nodes -keyout other.key -out other.crt -days 2 -subj "/CN=other-ca" 2>$null }
    foreach ($kind in @("server", "expired", "sha384")) {
        New-Item -ItemType Directory -Path $kind | Out-Null
        Invoke-Checked "the $kind key" { openssl req -newkey rsa:2048 -nodes -keyout "$kind/server.key" -out "$kind/server.csr" -subj "/CN=localhost" 2>$null }
    }
    Invoke-Checked "the server certificate" { openssl x509 -req -in server/server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out server/server.crt -days 2 -extfile ext.cnf 2>$null }
    Invoke-Checked "the SHA-384 certificate" { openssl x509 -req -sha384 -in sha384/server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out sha384/server.crt -days 2 -extfile ext.cnf 2>$null }
    # Expired: valid for one day in 2020, through `openssl ca`.
    New-Item -ItemType Directory -Path db | Out-Null
    "" | Set-Content -Encoding ascii -NoNewline db/index.txt
    "01" | Set-Content -Encoding ascii db/serial
    $dir = $work.Replace("\", "/")
    @"
[ca]
default_ca = test
[test]
dir = $dir
database = $dir/db/index.txt
serial = $dir/db/serial
new_certs_dir = $dir/db
default_md = sha256
policy = any
copy_extensions = none
[any]
commonName = supplied
[ext]
subjectAltName = DNS:localhost
extendedKeyUsage = serverAuth
"@ | Set-Content -Encoding ascii ca.cnf
    Invoke-Checked "the expired certificate" { openssl ca -batch -config ca.cnf -cert ca.crt -keyfile ca.key -extensions ext -startdate 20200101000000Z -enddate 20200102000000Z -in expired/server.csr -out expired/server.crt 2>$null }
    Pop-Location

    foreach ($v in $versions) {
        Write-Output "== PostgreSQL $v"
        Remove-Servers
        docker network create kavach-pg-net | Out-Null
        # PostgreSQL 13 stores passwords as MD5, which pg refuses, unless it
        # is set up with SCRAM.
        Invoke-Checked "starting PostgreSQL $v" { docker run --rm -d --name kavach-pg-test --network kavach-pg-net -p 127.0.0.1:55432:5432 -e POSTGRES_USER=kv -e "POSTGRES_PASSWORD=$env:PG_TEST_PASSWORD" -e POSTGRES_DB=kv -e POSTGRES_INITDB_ARGS=--auth-host=scram-sha-256 -e POSTGRES_HOST_AUTH_METHOD=scram-sha-256 "postgres:$v-alpine" | Out-Null }
        Start-TlsServer kavach-pg-tls server postgres:17-alpine 55433
        Start-TlsServer kavach-pg-expired expired postgres:17-alpine 55434
        Start-TlsServer kavach-pg-old server postgres:16-alpine 55435
        Start-TlsServer kavach-pg-384 sha384 postgres:17-alpine 55436
        foreach ($n in @("kavach-pg-test", "kavach-pg-tls", "kavach-pg-expired", "kavach-pg-old", "kavach-pg-384")) { Wait-Ready $n }
        Invoke-Checked "starting PgBouncer" { docker run --rm -d --name kavach-pgbouncer --network kavach-pg-net -p 127.0.0.1:56432:5432 -p "[::1]:56432:5432" -v "$(Join-Path $work server):/certs:ro" -e "DATABASE_URL=postgres://kv:$($env:PG_TEST_PASSWORD)@kavach-pg-test:5432/kv" -e POOL_MODE=transaction -e AUTH_TYPE=scram-sha-256 -e MAX_PREPARED_STATEMENTS=200 -e CLIENT_TLS_SSLMODE=allow -e CLIENT_TLS_CERT_FILE=/certs/server.crt -e CLIENT_TLS_KEY_FILE=/certs/server.key edoburu/pgbouncer:latest | Out-Null }
        Invoke-Checked "starting Toxiproxy" { docker run --rm -d --name kavach-toxiproxy --network kavach-pg-net -p 127.0.0.1:8474:8474 -p 127.0.0.1:56666:6666 -p 127.0.0.1:56667:6667 ghcr.io/shopify/toxiproxy:2.12.0 | Out-Null }
        Start-Sleep -Seconds 2

        $env:PG_TEST_ROOTS = Join-Path $work "ca.crt"
        $env:PG_TEST_TLS_PORT = "55433"
        $env:PG_TEST_EXPIRED_PORT = "55434"
        $env:PG_TEST_OLD_PORT = "55435"
        $env:PG_TEST_SHA384_PORT = "55436"
        $env:PG_TEST_BOUNCER_PORT = "56432"
        $env:PG_TEST_BOUNCER_ROOTS = Join-Path $work "ca.crt"
        $env:PG_TEST_TOXIPROXY = "http://127.0.0.1:8474"
        Push-Location (Join-Path $root "tests/live")
        try {
            if ($env:NATIVE -eq "1") {
                $exe = Join-Path $work "live.exe"
                Invoke-Checked "the native build" { & $kavach build src/main.kav -o $exe }
                Invoke-Checked "the live tests on PostgreSQL $v" { & $exe }
            } else {
                Invoke-Checked "the live tests on PostgreSQL $v" { & $kavach run src/main.kav }
            }
        } finally {
            Pop-Location
        }
    }
    Write-Output "live tests passed: PostgreSQL $($versions -join ' ')"
} finally {
    Remove-Servers
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
