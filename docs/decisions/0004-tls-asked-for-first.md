# 0004. TLS is asked for first, as libpq does; direct TLS is a setting

- **Status:** Accepted
- **Date:** 2026-11-13

## Context

A PostgreSQL client can start TLS two ways:
- **Asked for first:** the client sends `SSLRequest` in plain text, the server answers one byte (`S` or `N`), and TLS begins on the same connection. Every PostgreSQL version and every common pooler takes it.
- **Direct:** TLS begins at once, with the protocol name `postgresql` (ALPN). Only PostgreSQL 17 and later take it, and many poolers and cloud proxies don't yet. It saves one round trip on connecting.

Until Kavach had `conn.start_tls` (T2, a01c7fd), pg could only start TLS directly. So programs on PostgreSQL 13 to 16, or behind a pooler, had to turn TLS off.

Asking first reads one byte in plain text. Two libpq flaws came from that step: bytes slipped in after the `S` were read as if TLS protected them ([CVE-2021-23222](https://www.postgresql.org/support/security/CVE-2021-23222/)), and an error in answer was shown to the user ([CVE-2024-10977](https://www.postgresql.org/support/security/CVE-2024-10977/)).

## Decision

TLS is asked for first by default. `Settings.direct_tls: true` starts it directly, for PostgreSQL 17 and later.

```kavach
const s = Settings(address: "db.internal:5432", user: "shop", password: try env("DB_PASSWORD"), database: "shop", direct_tls: true)
```

When asking first, pg:
- accepts exactly one byte, `S`, and refuses anything more before TLS;
- refuses `N`: with `tls: true` it never falls back to plain text;
- never shows an error sent in answer, since nothing protects it yet;
- still offers `postgresql` as the protocol name, and refuses a server that agrees to another one.

## Rejected

- **Direct TLS by default.** One round trip faster, but it fails on every server older than 17 and behind most poolers, which pushes people to turn TLS off.
- **Trying direct TLS, then asking first.** A failed attempt costs a connection and a timeout, and the error from the first attempt hides the real one.
- **Falling back to plain text** when the server says `N`, as libpq's `sslmode=prefer` does. Someone in the middle can always answer `N`.

## Consequences

Connecting takes one round trip more than direct TLS, unless a program sets `direct_tls`. pg works over TLS with PostgreSQL 13 to 18 and through poolers.
