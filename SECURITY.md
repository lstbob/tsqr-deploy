# Security & secret rotation

All runtime secrets are now read from environment variables via an untracked
`.env` file (see `.env.example`). No secrets should live in committed source or
config. This document lists the secrets that were **previously committed in
plaintext** and therefore **must be rotated** — they are in git history and must
be treated as compromised.

## Secrets to rotate

| Secret | Was hardcoded in | Now sourced from | Action |
|---|---|---|---|
| JWT signing key (HMAC, retired) | `tsqr-gateway` `appsettings.json`, `tsqr-tool-lib` `appsettings.json`, `docker-compose.yml` | Replaced by RS256: `JWT_PRIVATE_KEY_FILE` (a file secret, autheo only) and `JWT_PUBLIC_KEY_BASE64` (all verifiers) | The old HMAC key is no longer used. The old value `ThisIsASecretKeyForTsqrIdentity_...` (and the compose `dev-key-not-for-production-use-32chars!`) are burned and must not be reused. |
| Postgres credentials | `docker-compose.yml`, `tsqr-tool-lib` `appsettings.json` | `POSTGRES_USER` / `POSTGRES_PASSWORD` / `TOOL_LIB_CONNECTION` env (`.env`) | Set a strong DB password in `.env`. Each service connects with its own least-privilege role and password (`<SERVICE>_DB_PASSWORD`); rotate the DB role's password if the old `postgres/postgres` was ever used on a real instance. |
| RabbitMQ credentials | none (new) | `RABBITMQ_USER` / `RABBITMQ_PASSWORD` (management admin only) and one user per service: `tsqr-tool-lib`, `tsqr-autheo`, `tsqr-identity` with `RABBITMQ_TOOL_LIB_PASSWORD`, `RABBITMQ_AUTHEO_PASSWORD`, `RABBITMQ_IDENTITY_PASSWORD` (`.env`) | The broker is not reachable from outside the Docker network except the management UI on `127.0.0.1:15672`. Each service user has no tags, topic permissions that limit the routing keys it may publish directly to `tsqr.integration-events` (a direct publish of `UserEmailChanged` is refused except for identity), and permissions limited to its own queues. A service user can still bypass the routing key limit through an exchange-to-exchange binding (see 'Remaining RabbitMQ risk'). Compose stops when a password is empty. Rotate a service password by changing `.env` and restarting `rabbitmq`; the entrypoint sets it again. |

Autheo holds the only private key. Every other service validates with the public
key and accepts only the `kid` values listed in `JWT_PUBLIC_KEYS` (or the single
`JWT_PUBLIC_KEY_BASE64` when no ring is configured).

## Audience model and token exchange

Each token is scoped to exactly one audience:

- Login and refresh issue **user access tokens** with `aud=tsqr-gateway`. Only
  the gateway validates them.
- The gateway exchanges a user token for a short-lived **service token** with
  `aud=tsqr-<service>` before forwarding a protected request. Each downstream
  service validates only its own audience, so a token minted for service A is
  rejected by service B.
- The exchange endpoint is `POST /internal/auth/exchange` on autheo, outside
  `/api` so it cannot be reached through a public gateway catch-all route. It
  requires the credential of the calling service in `X-Service-Credential` and
  accepts source tokens for `tsqr-gateway` and `tsqr-identity` by default.
- The gateway credential (`GATEWAY_SERVICE_CREDENTIAL`) gets tokens for every
  service. The identity credential (`IDENTITY_SERVICE_CREDENTIAL`) gets tokens
  for autheo only, and it is the only one that can change an email. To replace
  one, set a new value and restart autheo and that service together.
- The gateway requires `Autheo__ServiceCredential` and fails fast without it.
  Identity uses the same exchange endpoint before calling autheo's internal
  change-email endpoint, preserving the user's `sub` and claims without
  forwarding an identity-audience token to autheo.

The service-token lifetime defaults to five minutes and is capped by the source
token's remaining lifetime. The gateway caches exchanged tokens in memory until
shortly before expiry. Do not forward a gateway user token directly to a
downstream service; that bypasses audience isolation.

## Generating a JWT signing key pair

```sh
mkdir -p secrets && chmod 700 secrets
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out secrets/jwt-private.pem
chmod 444 secrets/jwt-private.pem
openssl rsa -in secrets/jwt-private.pem -pubout -out secrets/jwt-public.pem
base64 -w0 secrets/jwt-public.pem
```

Paste the base64 public key into `JWT_PUBLIC_KEY_BASE64` in `.env`. The private
key is a file at `secrets/jwt-private.pem` (the folder is ignored by git). Compose
mounts it at `/run/secrets/jwt_private_key` in autheo only, and autheo reads it
through `Jwt__PrivateKeyPath`. `docker inspect tsqr-autheo` shows no key material.

The file needs mode 0444, because Compose bind-mounts a file secret with its host
mode and ignores `uid`, `gid` and `mode`. The `secrets/` folder with mode 0700
keeps other host users out. For a real deployment, set `JWT_PRIVATE_KEY_FILE` to
a file that the secret store writes. `up.sh` stops if the file is missing.

To upgrade an `.env` that has `JWT_PRIVATE_KEY_BASE64`, write the decoded value to
the key file and remove the variable:

```sh
mkdir -p secrets && chmod 700 secrets
grep '^JWT_PRIVATE_KEY_BASE64=' .env | cut -d= -f2- | base64 -d > secrets/jwt-private.pem
chmod 444 secrets/jwt-private.pem
```

## Rotating the JWT signing key

Autheo publishes every public key in the ring at
`https://<gateway>/.well-known/jwks.json`. Rotate without invalidating access
tokens that were issued just before the switch:

1. Generate the new key pair (`jwt-v2-private.pem` / `jwt-v2-public.pem`).
2. Add the new public key to `JWT_PUBLIC_KEYS` on every service, keeping the old
   one. Deploy the verifiers first:
   ```sh
   JWT_PUBLIC_KEYS="tsqr-autheo-v1=$(cat jwt-v1-public.b64);tsqr-autheo-v2=$(cat jwt-v2-public.b64)"
   ```
3. Write the new private key PEM to the file that `JWT_PRIVATE_KEY_FILE` names, set
   `JWT_KEY_ID=tsqr-autheo-v2`, and set `JWT_PUBLIC_KEY_BASE64` to the new public
   key. Keep both keys in `JWT_PUBLIC_KEYS`. Recreate autheo with
   `docker compose up -d autheo`.
4. Verify:
   - New logins carry `kid=tsqr-autheo-v2`.
   - A token captured before the switch still authenticates.
   - `/.well-known/jwks.json` lists both keys.
5. After the 15-minute access-token lifetime, remove the old key from
   `JWT_PUBLIC_KEYS` and deploy the verifiers and autheo again.

Docker Compose passes `JWT_PUBLIC_KEYS` to autheo and every verifier as
`Jwt__PublicKeys`. An empty value uses the single-key compatibility path.

## First-time setup

```sh
cp .env.example .env
# edit .env: replace every CHANGE_ME value (DB passwords, public key)
# make secrets/jwt-private.pem (see "Generating a JWT signing key pair")
docker compose up --build
```

`.env` is gitignored — never commit it.

## Environment policy

Every .NET service runs with `ASPNETCORE_ENVIRONMENT=Production`, and
`docker-compose.yml` sets it for each service. The gateway is the one exception.
It runs with `Docker`, because its `appsettings.Docker.json` holds the service
URLs. No service runs with `Development`. A new service sets `Production`.

## Secrets that are still environment variables

The database passwords (inside the connection strings), `GATEWAY_SERVICE_CREDENTIAL`, `IDENTITY_SERVICE_CREDENTIAL` and
`RABBITMQ_PASSWORD`, `RABBITMQ_TOOL_LIB_PASSWORD`, `RABBITMQ_AUTHEO_PASSWORD` and `RABBITMQ_IDENTITY_PASSWORD` are still environment variables. The services read them as
configuration values. A compose secret with `environment:` does not work on a
read-only service, and a file secret needs file support in the service.

Follow-up: each service repository adds `AddKeyPerFile("/run/secrets", optional: true)`
and then moves its values to file secrets.

## Database backups

The volume `pgbackups` holds a full copy of the sensitive guest, donor and member data, so it needs the same protection as the volume `pgdata`. The dumps are not encrypted. The service `backup` uses the PostgreSQL superuser from `.env`. Copy backup sets off the host, and protect each copy in the same way. `docker compose down -v` deletes `pgbackups`.

The volume `identity-avatars` holds user-uploaded profile images, which are personal data. `docker compose down -v` deletes it.

## Notes / known follow-ups (not addressed here)

- Autheo fails fast on startup if the RSA private key is missing or invalid;
  verifiers fail fast if the RSA public key is missing or invalid. Tool-lib also
  fails fast when its connection string is missing — all intentional (fail
  closed).
- The ports 5000, 3000 and 4200 bind to `127.0.0.1`. The networks are `edge`, `backend`, `data` (internal) and `admin`. The `ui` container cannot reach Postgres.
- Postgres is published on `127.0.0.1:5432` only (host-local admin access), not
  on all interfaces.
- Pre-existing, out of scope for this security pass: the compose file has a
  `depends_on` cycle (`gateway → ui → gateway`) that blocks `docker compose up`;
  drop one side of the dependency to resolve.
- nginx terminates plain HTTP; TLS is expected to be terminated by an upstream
  ingress. Add HSTS there.

## Remaining RabbitMQ risk: exchange-to-exchange bindings

The routing key limit holds only for direct publishes to `tsqr.integration-events`. RabbitMQ permission patterns match a resource name whether it is an exchange or a queue, and the two have separate namespaces. A service user can therefore declare an exchange named like any name in its own configure, write and read set (`<user>.integration-events`, `.dlx` or `.dlq`), bind that exchange to `tsqr.integration-events`, and publish to it with any routing key. RabbitMQ checks topic permissions only on the exchange that receives the publish, and this user has no topic permission on its own exchange, so the message is forwarded. A false `UserEmailChanged` can reach the consumers this way. The per-service users still limit the damage compared with one shared administrator, but they do not close this path.

Each service user also has configure permission on `tsqr.integration-events`, because publishers declare the exchange. Any of them can therefore delete the exchange. This removes the bindings of every consumer, and no event reaches a service until each consumer restarts and binds again.

Follow-up in `tsqr-common` (to be opened as an issue there). Do one of these:

- Give the service users an empty configure permission (`^$`). The provisioning step in `rabbitmq/entrypoint.sh` declares the exchange, `<user>.integration-events`, `.dlx`, `.dlq` and their bindings, and `tsqr-common` declares them passively. This closes the binding path and the exchange deletion.
- Have publishers set the AMQP `user_id` property, which the broker checks against the connection user, and have consumers reject any event whose `user_id` is not the expected publisher (`tsqr-identity` or `tsqr-autheo`).

Splitting publish and consume credentials alone does not close the path.
