# TSQR Platform — Local Deployment

Docker Compose orchestration for the full TSQR microservice architecture.

## Architecture

```
                              ┌──────────────────────────────────────────────┐
                              │           tsqr-gateway (port 5000)          │
                              │     YARP Reverse Proxy (single entry)       │
                              └──┬──────────┬──────────┬──────────┬────────┘
                                 │          │          │          │
                          ┌──────▼──┐  ┌────▼────┐  ┌─▼──────┐  ┌▼──────────┐
                          │ /api/auth │  │ /api/... │  │ /api/   │  │ /* (SPA)  │
                          │  autheo   │  │ tool-lib │  │ support │  │  tsqr-ui  │
                          └──────┬──┘  └────┬────┘  └─┬──────┘  └───────────┘
                                 │          │          │
                              ┌──▼──────────▼──────────▼──┐
                              │      postgres:19           │
                              │  tsqr_tool_library        │
                              │  tsqr_autheo              │
                              │  tsqr_support             │
                              └───────────────────────────┘

  Browser → tsqr-support-ui:4200 (Angular SPA + nginx, proxied to tsqr-support backend)
```

| Service | Tech | Host Port | Internal | Description |
|---------|------|-----------|----------|-------------|
| `gateway` | .NET 10 + YARP | **5000** (`127.0.0.1`) | 8080 | **Single entry point** — routes to autheo, tool-lib, support, UI |
| `ui` | Next.js 16 / React 19 | 3000 (`127.0.0.1`) | 3000 | Main user interface (internal, accessed via gateway) |
| `autheo` | .NET 10 / Dapper | — | 8080 | Authentication service — JWT issuance + refresh |
| `tool-lib` | .NET 10 / Dapper | — | 8080 | Tool library API (internal, not exposed) |
| `support` | .NET 10 / Dapper | — | 8080 | Support backend — tickets, uptime, contact (internal) |
| `learning` | .NET 10 / Dapper | — | 8080 | Learning API (internal, reached only through the gateway at `/api/learning`; port 5100 is for local runs only) |
| `support-ui` | Angular 20 / nginx | **4200** (`127.0.0.1`) | 80 | Support portal frontend (standalone, proxies /api to support backend) |
| `postgres` | PostgreSQL 19 | 5432 (`127.0.0.1`) | 5432 | Database — one database per service (exposed for admin tools only) |
| `backup` | PostgreSQL 19 client tools | — | — | Writes a `pg_dump -Fc` dump of every database to the `pgbackups` volume on a schedule. See [Backup and restore](#backup-and-restore) |
| `rabbitmq` | RabbitMQ 4.4 (management) | 15672 (loopback) | 5672, 15672 | Message broker for integration events. AMQP is reachable only as `rabbitmq:5672` on the `data` network; the management UI is at `http://localhost:15672` on the host only for local development |

Services that use RabbitMQ must declare `rabbitmq: condition: service_healthy` under `depends_on`. After an update, add `RABBITMQ_USER`, `RABBITMQ_PASSWORD`, `RABBITMQ_TOOL_LIB_PASSWORD`, `RABBITMQ_AUTHEO_PASSWORD`, `RABBITMQ_IDENTITY_PASSWORD` and `RABBITMQ_COMMUNITIES_PASSWORD` to your `.env`; compose stops without them.

#### RabbitMQ users

Each service connects with its own user. `rabbitmq/entrypoint.sh` declares the topology and sets these users from `rabbitmq/users.conf` on every broker start, and `rabbitmq` reports healthy only after that. The broker declares the durable topic exchange `tsqr.integration-events` and, for each user with consumed routing keys in `users.conf`, its queue `<user>.integration-events`, the dead-letter exchange `<user>.integration-events.dlx`, the dead-letter queue `<user>.integration-events.dlq` and the bindings. A user without a consumer (`-`) gets none of them. The services declare passively: `RabbitMq__DeclareTopology` is `false` for `tool-lib`, `autheo`, `identity` and `communities`.

A user has no tags. Its configure permission is `^$`, so it cannot declare, bind or delete an exchange. Its write permission is `^tsqr\.integration-events$`, and it can publish only the routing keys below. It can read only its own queue and dead-letter queue.

To upgrade an existing broker, first run a `tool-lib` image with `TSQR.Common.Messaging.RabbitMq` 1.2.0 or later, because an older version still tries to declare the exchange. Add `RABBITMQ_COMMUNITIES_PASSWORD` to an existing `.env` first, because compose stops without it. Keep the volume `rabbitmqdata`: the next start of `rabbitmq` adds what is missing and sets the new permissions. The entrypoint does not change or remove an existing queue or binding, and it does not report a queue with different arguments. Look at the queues with `docker compose exec rabbitmq rabbitmqctl list_queues name type arguments messages`. If a queue `<user>.integration-events` is not a quorum queue, delete it after its messages are handled, and restart `rabbitmq`.

| User | Password variable | May publish | Receives |
|---|---|---|---|
| `tsqr-tool-lib` | `RABBITMQ_TOOL_LIB_PASSWORD` | routing keys that start with `tool-library.` | `UserNameChanged`, `UserRegistered` |
| `tsqr-autheo` | `RABBITMQ_AUTHEO_PASSWORD` | `AccountConfirmed`, `UserEmailChangeRejected` | `MemberJoinedCommunity`, `MemberLeftCommunity`, `UserEmailChanged`, `UserNameChanged`, `UserRegistered` |
| `tsqr-identity` | `RABBITMQ_IDENTITY_PASSWORD` | `UserEmailChanged`, `UserNameChanged`, `UserRegistered` | `AccountConfirmed`, `UserEmailChangeRejected` |
| `tsqr-communities` | `RABBITMQ_COMMUNITIES_PASSWORD` | `MemberJoinedCommunity`, `MemberLeftCommunity` | nothing |

`RABBITMQ_USER` is the administrator for the management UI only, and no service uses it. A service sets `RabbitMq:Consumer:ServiceName` to its user name.

## Networks

The compose stack has four networks.

| Network | Internal | Members |
|---------|----------|---------|
| `edge` | no | `gateway`, `ui`, `support-ui` |
| `backend` | no | `gateway`, `support-ui` and the domain services |
| `data` | yes | the domain services, `postgres`, `rabbitmq`, `migrate`, `backup` |
| `admin` | no | `postgres`, `rabbitmq` (host admin ports only) |

The published ports 5000, 3000, 4200, 5432 and 15672 listen on `127.0.0.1` only. The `ui` container is on `edge` only, so it cannot reach `postgres:5432`. To reach the stack from another machine, use an SSH tunnel or a reverse proxy.

The domain services limit requests per user address. They read that address from the `X-Forwarded-For` header of the gateway, and they accept the header only from `172.16.0.0/12` (`ForwardedHeaders__TrustedNetworks`). If your Docker networks use another range, change it there and in the `ForwardedHeaders` section of the gateway.

## Request Flow

```
Browser → localhost:5000/             → gateway spa → tsqr-ui:3000  → serves HTML
Browser → localhost:5000/api/auth/*   → gateway → autheo:8080       → tsqr_autheo DB
Browser → localhost:5000/api/tools    → gateway → tool-lib:8080     → tsqr_tool_library DB
Browser → localhost:5000/api/bff/*    → gateway BffController (aggregation)
Browser → localhost:4200              → nginx → tsqr-support-ui SPA
Browser → localhost:4200/api/*        → nginx proxy → tsqr-support:8080 → tsqr_support DB
```

## Prerequisites

- [Docker](https://docs.docker.com/get-docker/)
- [Docker Compose](https://docs.docker.com/compose/install/) (v2+)

## Quick Start

```bash
cd tsqr-deploy
./up.sh        # creates .env from template, builds, starts all services
```

Or manually:

```bash
cp .env.example .env   # then edit CHANGE_ME values
docker compose up --build -d
```

## CI

Each repository has a small `.github/workflows/ci.yml` caller that invokes one
of the reusable workflows in this repository:

- `dotnet-ci.yml` — restores, builds, and tests a .NET solution, and
  optionally builds/pushes a Docker image. The optional input `pack-directory`
  packs every project under that directory into NuGet packages after the tests
  and fails when no package is produced. The workflow fails when a package in
  the solution, direct or transitive, has a known vulnerability, and when the
  build reports a compiler warning. Set the input `warnings-as-errors` to
  `false` to allow warnings. Restore and the Docker build read the shared
  `TSQR.*` NuGet packages from GitHub Packages.
- `node-ci.yml` — installs, optionally lints/tests, builds a Node app, and
  optionally builds/pushes a Docker image.
- `ci.yml` — validates this repository's Docker Compose configuration. The job `migrations` starts Postgres on a new volume, runs the `migrate` service twice with `scripts/migrate-twice.sh`, and fails if a run exits non-zero, if the second run applies a script, or if a script fails when it runs again.

- `release-tag.yml` — tags the merge commit with `v<version>` when a branch
  `release/<version>` or `hotfix/<version>` merges into `main`. It waits two
  minutes for the tag of bishop first. It does not change an existing tag, and
  it fails if the tag is on a different commit. The caller is
  `.github/workflows/tag-release.yml` in each repository.

Images are built on pull requests and pushed to GHCR only on pushes to each
repository's default branch for services that opt in with `push-image: true`.

### Supply chain

- Pin every image by digest (`name:tag@sha256:<64 hex>`) and every action by
  commit SHA (`owner/repo@<40 hex> # vX`). Get an image digest with
  `docker buildx imagetools inspect <image>` and use the digest of the index.
  Get an action SHA with `git ls-remote https://github.com/<owner>/<repo>.git <tag>`.
- `.github/dependabot.yml` opens weekly update PRs against `develop` for
  GitHub Actions, Docker Compose and NuGet. `templates/dependabot/dotnet.yml`
  and `templates/dependabot/node.yml` hold the same setup for the service
  repositories. Copy the file to `.github/dependabot.yml` in each repository.
- The reusable workflows run a `codeql` job and scan the built image with
  Trivy. The scan fails the job on a HIGH or CRITICAL vulnerability that has a fix.
- Jobs get `packages: read`. Only the job `publish-image` has `packages: write`,
  and it runs only for a push to the default branch with `push-image: true`.
- A caller workflow must give `actions: read` and `security-events: write` (for
  `codeql`) and `packages: write` (for `publish-image`) to the called workflow. Call the
  reusable workflows by a tag or a commit SHA, not `@main`.
- Rollout order: merge the caller PRs that add `actions: read` and
  `security-events: write` before you release this change to `main`.
- `bash e2e/checks/supply-chain.sh` checks these rules.

## Access

| URL | What |
|-----|------|
| http://localhost:5000 | **Landing page** — public marketing portal |
| http://localhost:5000/login | Login page (the admin from `TSQR_ADMIN_EMAIL`; see "Default admin account") |
| http://localhost:5000/portal | **Portal hub** — authenticated tool library management |
| http://localhost:5000/api/auth/health | Autheo health check |
| http://localhost:4200 | **Support Portal** — tickets, uptime, contact (standalone) |
| 127.0.0.1:5432 | PostgreSQL (direct, for admin tools) |

## Default admin account

The base scripts seed an admin user only when `TSQR_ADMIN_PASSWORD_HASH` is set in `.env`.

1. Run `python3 scripts/hash-password.py` and type a password.
2. Put the printed hash into `TSQR_ADMIN_PASSWORD_HASH` in `.env`. To use another email, set `TSQR_ADMIN_EMAIL` too.
3. Start with an empty database volume. The seed runs only on the first start.

Note: an existing database keeps its users. To change the password of an existing admin, update `Users.PasswordHash` in `tsqr_autheo` with a new hash.

## Upgrading an existing database volume

The files in `infra/` are PostgreSQL init scripts: they run only when the
`pgdata` volume is first created. If you already have a volume from an older
checkout, follow these steps after `docker compose up`. On a volume without `"_SchemaVersions"`, `migrate` fails and no service starts until step 3 (the baseline step) has run. The baseline step must run before `migrate`: start only `postgres`, run the steps, then start the stack. After step 3, `migrate` applies new scripts on every `./up.sh`.

1. Create any missing database:

```bash
docker compose exec -T postgres bash /docker-entrypoint-initdb.d/01-create-dbs.sh
```

   The script is safe to run again. It skips each database that exists and
   creates the service roles. It sets the role passwords from the environment
   again, so it also rotates a password after you change it in `.env`. The
   postgres container needs the `*_DB_PASSWORD` and `TSQR_OWNER_PASSWORD`
   variables from `.env.example`.

2. Apply the idempotent retrofit scripts:

```bash
docker compose exec -T postgres sh -c '
  for f in \
    /docker-entrypoint-initdb.d/29-service-roles.sql \
    /docker-entrypoint-initdb.d/08-tool-library-community.sql \
    /docker-entrypoint-initdb.d/10-tool-library-loans-latefee.sql \
    /docker-entrypoint-initdb.d/11-tool-library-policies.sql \
    /docker-entrypoint-initdb.d/12-tool-library-outbox.sql \
    /docker-entrypoint-initdb.d/13-support-community.sql \
    /docker-entrypoint-initdb.d/14-communities-hardening.sql \
    /docker-entrypoint-initdb.d/15-identity-audit.sql \
    /docker-entrypoint-initdb.d/16-support-incidents.sql \
    /docker-entrypoint-initdb.d/17-support-tickets.sql \
    /docker-entrypoint-initdb.d/18-identity-schema-hardening.sql \
    /docker-entrypoint-initdb.d/20-tool-library-schema-hardening.sql \
    /docker-entrypoint-initdb.d/21-soup-kitchen-volunteer-unique.sql \
    /docker-entrypoint-initdb.d/22-autheo-schema-hardening.sql \
    /docker-entrypoint-initdb.d/23-soup-kitchen-schema-hardening.sql \
    /docker-entrypoint-initdb.d/24-communities-slug-unique.sql \
    /docker-entrypoint-initdb.d/25-support-schema-hardening.sql \
    /docker-entrypoint-initdb.d/26-identity-role-permissions.sql \
    /docker-entrypoint-initdb.d/27-tool-library-member-accounts.sql \
    /docker-entrypoint-initdb.d/28-communities-natural-key-unique.sql \
    /docker-entrypoint-initdb.d/29-tool-library-lost-status.sql \
    /docker-entrypoint-initdb.d/30-learning.sql \
    /docker-entrypoint-initdb.d/31-tool-library-not-returned-status.sql \
    /docker-entrypoint-initdb.d/32-tool-library-member-access-request.sql \
    /docker-entrypoint-initdb.d/33-soup-kitchen-volunteer-subject.sql \
    /docker-entrypoint-initdb.d/34-tool-library-fine-accounts.sql \
    /docker-entrypoint-initdb.d/35-autheo-login-attempts.sql \
    /docker-entrypoint-initdb.d/36-tool-library-reminders.sql \
    /docker-entrypoint-initdb.d/41-autheo-community-membership.sql; do
    psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -f "$f"
  done
'
```

These scripts only add missing columns, constraints and tables, replace the
old non-unique geography indexes with unique ones, and seed missing default
policies; they never drop data and can be run more than once.

The script `34-tool-library-fine-accounts.sql` creates the fine ledger tables.
It also adds one Accrued entry in `EUR` for each existing fine, so each fine
stays owed. A second run adds no row.

The script `35-autheo-login-attempts.sql` creates the autheo table
`login_attempts`, which stores the sign-in failure counter. It adds no row.

The script `36-tool-library-reminders.sql` adds the columns
`Reservations.PickupReminderSentAt` and `Loans.ReturnReminderSentAt`. They record
that a reminder was sent, so each reminder is sent only one time. It adds no row.

The script `41-autheo-community-membership.sql` creates the autheo tables
`community_memberships` and `processed_integration_events`. autheo takes the
`community_id` claim from them. The script adds no row. To fill the tables from
the Tool Library, run `scripts/backfill-community-memberships.sh` in `tsqr-autheo`.

3. Record the legacy scripts as applied in the `"_SchemaVersions"` table of each
   database:

```bash
docker compose exec -T postgres bash /docker-entrypoint-initdb.d/99-schema-baseline.sh
```

   Run this step after the retrofit scripts. The script reads
   `migrations/<database>/baseline.txt`, adds the missing rows and changes no
   existing row, so a fresh stack and an existing stack end with the same rows.
   The runner is DbUp; see `docs/adr/0001-migration-runner.md`. A new script in
   `infra/` must also be added to a `baseline.txt`.

After the upgrade, change each `*_CONNECTION` in `.env` to the role and
password variable of `.env.example` and restart the services.

## Database migrations

The one-shot service `migrate` runs before `tool-lib`, `autheo`, `identity`, `support`, `soup-kitchen`, `communities` and `learning` start. Each of them depends on it with `service_completed_successfully`, so a failed migration stops the start. The runner uses DbUp. It connects as `tsqr_owner` and journals every script in `"_SchemaVersions"`.

To change a database, add `migrations/<database>/NNNN_name.sql`: four digits, an underscore, a name and `.sql`. Rules:

- The number is unique in the folder. Scripts run in file-name order.
- A script is idempotent and additive: `CREATE ... IF NOT EXISTS` or `CREATE OR REPLACE`, `ADD COLUMN IF NOT EXISTS`, and no `DROP`, `TRUNCATE` or `DELETE`. `e2e/checks/migrations.sh` checks this.
- Each script runs in one transaction, so it cannot use `CREATE INDEX CONCURRENTLY`.
- A name listed in `migrations/<database>/baseline.txt` is never run. Those are the legacy `infra/` scripts.
- A script can only change tables that `tsqr_owner` owns.

The runner prints `migrate: <database>: applied <N> scripts` for each database. It validates all names, databases and journal tables before it runs any script. When a script fails, the runner rolls it back, runs no later script, exits non-zero and names the database and the script.

One SQL command in a script can run for 600 seconds. To change this limit, set `MIGRATE_SCRIPT_TIMEOUT_SECONDS` in `.env`.

`./up.sh` on an existing volume applies only the scripts that have no row in `"_SchemaVersions"`. To check the procedure that CI uses, run `scripts/migrate-twice.sh` against a running `postgres`. It runs `migrate` twice, requires that the second run applies nothing, removes the journal rows of the `NNNN_name.sql` scripts and runs them a third time. If a run fails, it puts the removed journal rows back.

**Caution:** `scripts/migrate-twice.sh` applies every script to the databases of that `postgres` a second time. Do not run it on a stack that holds data you want to keep.

## Database roles

Each service connects with its own login role: `tsqr_tool_lib_app`,
`tsqr_autheo_app`, `tsqr_identity_app`, `tsqr_support_app`,
`tsqr_soup_kitchen_app`, `tsqr_communities_app` and `tsqr_learning_app`. A role
has CONNECT on its own database only, and SELECT, INSERT, UPDATE and DELETE on
its tables. It cannot create objects. CONNECT is revoked from PUBLIC on every
service database. The role `tsqr_owner` owns the databases and, after `29-service-roles.sql` runs, their tables. The schema scripts
run as `POSTGRES_USER` on the first start. Only the one-shot `migrate` service uses `tsqr_owner`. No application service uses `tsqr_owner` or
`POSTGRES_USER`.

The check `e2e/checks/service-roles.sh` reads the files and needs no stack.
`e2e/checks/service-roles-db.sh` needs a running stack.

## Container hardening

Every service container runs as a user that is not root. The settings are in `docker-compose.yml`.

| Service | User id | Memory limit | tmpfs paths |
|---|---|---|---|
| `postgres` | 999 | 1g | `/tmp`, `/var/run/postgresql` |
| `backup` | 999 | 256m | `/tmp` (64m) |
| `migrate` | 1654 | 256m | `/tmp` (64m) |
| `rabbitmq` | 999 | 512m | `/tmp` (64m) |
| `tool-lib`, `autheo`, `support`, `soup-kitchen`, `communities`, `learning`, `gateway` | 1654 | 512m | `/tmp` (64m) |
| `identity` | 1654 | 512m | `/tmp` (64m); volume `identity-avatars` at `/app/avatars` |
| `ui` | 1000 | 512m | `/tmp`, `/app/.next/cache` |
| `support-ui` | 101 | 128m | `/tmp`, `/var/cache/nginx`, `/run` |

Each tmpfs for a .NET service has a size limit of 64m, so a large write fails and does not use all container memory. All services have a read-only root filesystem. All services drop all capabilities. All services set `no-new-privileges`. All services set `restart: unless-stopped`, except the one-shot `migrate`, which sets `restart: "no"`.

The .NET health checks use a bash TCP probe to `/api/health`. The images do not need `curl` for it.

**Caution:** The identity avatars (profile pictures, which are personal data) are on the volume `identity-avatars` at `/app/avatars`. They survive a restart and `docker compose up --build`. `docker compose down -v` deletes them.

The service `support` has one persistent volume, `supportattachments`, at `/var/lib/tsqr-support/attachments`. See [Backup and restore](#backup-and-restore).

To make sure a user is not root, run `docker compose exec <service> id -u`.

Three checks test the hardening:

- `e2e/checks/compose-hardening.sh` reads the compose files and needs no stack.
- `e2e/checks/non-root-containers.sh` needs a running stack.
- `e2e/checks/dockerfile-non-root.sh` reads the `Dockerfile` of each service that `docker-compose.yml` builds. It fails if the last stage has no `USER` line or sets `USER root` or `USER 0`. It needs the service repos next to this repo, or in `BISHOP_RUN_DIR`. The user ids in the Dockerfiles must equal the `user:` values in `docker-compose.yml`.

## End-to-end stack

The scripts in `e2e/` start the full stack for an end-to-end (e2e) test run. Each service runs its own e2e tests against this stack.

1. Run `BISHOP_RUN_ID=<id> e2e/stack-up.sh`. The script builds and starts the services with Docker Compose. It uses ephemeral ports and no container names.
2. Read the lines that start with `BISHOP_ENV`. Export each `NAME=value` pair as an environment variable.
3. Run the e2e tests of the service.
4. Run `e2e/stack-down.sh`. It removes the containers and volumes, and it never fails.

The script prints these lines:

| Line | Meaning |
|---|---|
| `BISHOP_ENV TSQR_BASE_URL=...` | Gateway URL |
| `BISHOP_ENV TSQR_MAIL_URL=...` | Mail catcher URL. It holds every email of the run |
| `BISHOP_ENV TSQR_UI_URL=...` | UI URL. Printed only when `E2E_UI=1` or `BISHOP_GATE=e2e-ui` |
| `BISHOP_ENV BISHOP_COMPOSE_PROJECT=...` | Compose project name for `stack-down.sh` |
| `BISHOP_ENV BISHOP_DEPLOY_DIR=...` | Folder of this repo |
| `BISHOP_ENV BISHOP_DEPLOY_ENV=...` | The `.env` file in use |

Set `BISHOP_DEPLOY_ENV` to use another `.env` file. The default is `.env` in this repo. Set `BISHOP_RUN_DIR` to the folder that holds the service repos. The default is the parent folder of this repo.

`e2e/run-checks.sh` runs the own checks of this repo (`e2e/checks/*.sh`). It needs `TSQR_BASE_URL`.

To add e2e tests to a .NET service, copy `e2e/templates/dotnet/` and follow its `README.md`.

To run the e2e tests in the shared CI workflows, see `e2e/README.md`.

## Stopping

```bash
docker compose down       # stop services
docker compose down -v    # stop + delete database data AND the backups
```

**Caution:** `docker compose down -v` deletes the volume `pgbackups` with all backup sets, together with `pgdata`. To restore, remove only `pgdata`. See [Backup and restore](#backup-and-restore).

## Backup and restore

The service `backup` runs `pg_dump -Fc` for every database (except `postgres` and the templates) when it starts, and then every `BACKUP_INTERVAL_SECONDS`. Each run writes a folder named with the UTC time (for example `20261212T180000Z`) on the volume `pgbackups`. After a complete run, the job deletes the oldest folders until `BACKUP_RETENTION_COUNT` remain. If a dump fails, the job keeps no partial folder and deletes no older set. The health check of `backup` fails when the last success is older than twice the interval.

The volume `pgbackups` is on the same host and disk as `pgdata`. Copy a set off the host, because a host failure loses both.

List the sets:

```bash
docker compose exec backup ls -1 /var/lib/postgresql
```

Run a backup now:

```bash
docker compose exec backup bash /usr/local/bin/db-backup.sh --once
```

### Restore into an empty stack

**Caution:** `docker compose down -v` deletes the volume `pgbackups` and all backup sets. Remove only the volume `pgdata`. Copy a set off the host first.

1. Stop the stack: `docker compose down`
2. Find the volume with `docker volume ls`, and remove only the `pgdata` volume of the project: `docker volume rm <project>_pgdata`
3. Start only PostgreSQL. The init scripts create the roles, the databases, the schema and the admin: `docker compose up -d --wait postgres`
4. Choose a set `<stamp>`. Do not start the service `backup` yet: its first backup of the new empty databases deletes the oldest sets. Restore every dump of the set in a one-off container that runs no backup:

   ```bash
   docker compose run --rm --no-deps --entrypoint bash backup -c 'for f in /var/lib/postgresql/<stamp>/*.dump; do db=$(basename "$f" .dump); pg_restore --clean --if-exists --no-password -d "$db" "$f" || exit 1; done'
   ```

5. Start the stack: `docker compose up -d --wait`. The service `backup` starts and writes a first backup of the restored data.
6. Make sure `curl -sf http://localhost:5000/api/auth/health` returns status 200, and sign in as the admin.

### Upgrade PostgreSQL to a new major version

PostgreSQL 19 cannot read a `pgdata` volume that an older major version created. It stops with an error and does not change the volume. Move the data with a backup set.

**Caution:** do steps 1 and 2 before you update the checkout.

1. With the old stack, stop every service that writes data. Keep `postgres` and `backup` running. Then write a backup set, and note its name `<stamp>`: `docker compose exec backup bash /usr/local/bin/db-backup.sh --once`
2. Copy the set off the host.
3. Update the checkout.
4. Do the steps in [Restore into an empty stack](#restore-into-an-empty-stack) with the set `<stamp>`.

### Support attachments

The service `support` keeps its ticket attachments on the volume `supportattachments` at `/var/lib/tsqr-support/attachments`. The backup job does not include `supportattachments`: it dumps only the databases, and a database restore does not bring back attachment files. Database rows can then refer to missing files, so copy the volume off the host yourself until a backup of it is added. The image of `tsqr-support` must create that folder owned by UID 1654, or the service cannot write to it.

**Caution:** `docker compose down -v` deletes the volume `supportattachments` with the attachments in it, together with `pgdata` and `pgbackups`.

To check that the volume keeps its files, write a file in the folder with `docker compose exec support sh -c 'echo test > /var/lib/tsqr-support/attachments/check.txt'`, remove the container with `docker compose rm -sf support`, start the stack again with `./up.sh`, and read the file with `docker compose exec support cat /var/lib/tsqr-support/attachments/check.txt`.

### Restore test

- Date: 2026-12-12
- Set: `20261212T151918Z` (7 dumps)
- Result: passed for the database layer. A probe table in `tsqr_communities` was lost when the `pgdata` volume was removed. After the restore commands it was back with its row, and `pg_restore` exited with code 0 for all seven dumps. The test stack held only `postgres` and `backup`, because the service repositories were not present. The start of the services (start the stack and the health check) was not run. A full-stack run is still open.

- Date: 2026-12-27
- Test: upgrade from PostgreSQL 16.16 to 19.0 with `postgres` and `backup` only.
- Result: passed. PostgreSQL 19 refused the old volume. After the restore commands, a probe row in `tsqr_communities` was back.

## Viewing Logs

```bash
docker compose logs -f              # all services
docker compose logs -f gateway       # specific service
docker compose logs -f tool-lib
docker compose logs -f autheo
docker compose logs -f support
docker compose logs -f ui
```

## Configuration

Key environment variables (set in `.env`):

| Variable | Description |
|----------|-------------|
| `POSTGRES_USER` / `POSTGRES_PASSWORD` | PostgreSQL superuser credentials |
| `RABBITMQ_USER` / `RABBITMQ_PASSWORD` | RabbitMQ administrator for the management UI. The password is required and only applies when the `rabbitmqdata` volume is first created |
| `RABBITMQ_TOOL_LIB_PASSWORD` / `RABBITMQ_AUTHEO_PASSWORD` / `RABBITMQ_IDENTITY_PASSWORD` | Passwords of the RabbitMQ users `tsqr-tool-lib`, `tsqr-autheo` and `tsqr-identity`. Required. Set again on every broker start |
| `BACKUP_INTERVAL_SECONDS` / `BACKUP_RETENTION_COUNT` | Seconds between two backups (default `86400`) and the number of backup sets to keep (default `7`). Both must be positive integers |
| `TSQR_OWNER_PASSWORD` / `<SERVICE>_DB_PASSWORD` | Passwords of the owner role and of each service role |
| `TOOL_LIB_CONNECTION` | tool-lib → PostgreSQL connection string |
| `AUTHEO_CONNECTION` | autheo → PostgreSQL connection string |
| `SUPPORT_CONNECTION` | support → PostgreSQL connection string |
| `LEARNING_CONNECTION` | learning → PostgreSQL connection string |
| `JWT_PRIVATE_KEY_FILE` | Path of the PEM private key file, mounted as a secret into autheo only. The file needs mode 444 |
| `JWT_PUBLIC_KEY_BASE64` | Base64-encoded SPKI PEM RSA public key — every verifier |
| `JWT_KEY_ID` | Active RS256 key id emitted as the JWT `kid` header; must match across services |
| `JWT_PUBLIC_KEYS` | Optional `kid=base64Pem` ring for rotation; verifiers accept every listed key. Empty uses the single key above. See `SECURITY.md`. |
| `GATEWAY_SERVICE_CREDENTIAL` / `IDENTITY_SERVICE_CREDENTIAL` | Credential of each service that calls autheo's internal endpoints: the gateway for the token exchange, identity for the email change. Both are required, and the values must differ |
| `SMTP_HOST` / `SMTP_PORT` / `SMTP_USE_SSL` | SMTP server for the emails of autheo and identity. Without `SMTP_HOST` no email is sent. Default port `587` with STARTTLS |
| `SMTP_USERNAME` / `SMTP_PASSWORD` | Sign-in for the SMTP server. The password is a secret |
| `EMAIL_FROM_ADDRESS` / `EMAIL_FROM_NAME` | Sender of the emails. Use an address on a domain that you own, with the SPF and DKIM records of the provider |
| `PUBLIC_UI_URL` | Public address of tsqr-ui. The links in the emails start with it. Default `http://localhost:3000` |
| `API_URL` | Next.js → Gateway URL (internal Docker network) |
| `NEXT_PUBLIC_SUPPORT_URL` | Support portal URL for the Support tab link in tsqr-ui |

Generate the local RS256 key pair with:

```sh
mkdir -p secrets && chmod 700 secrets
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out secrets/jwt-private.pem
chmod 444 secrets/jwt-private.pem
openssl rsa -in secrets/jwt-private.pem -pubout -out secrets/jwt-public.pem
base64 -w0 secrets/jwt-public.pem
```

Paste the base64 public key into `JWT_PUBLIC_KEY_BASE64` in `.env`. The private key
stays a file (`JWT_PRIVATE_KEY_FILE`). Compose mounts it into the autheo container
only, so `docker inspect` shows no key material. All other services receive the
public key. To upgrade an old `.env`, see `SECURITY.md`.

Every .NET service runs with `ASPNETCORE_ENVIRONMENT=Production`. The gateway runs
with `Docker`. See "Environment policy" in `SECURITY.md`.

Audiences are set explicitly in `docker-compose.yml`: the gateway validates
`tsqr-gateway`, and each downstream service validates its own `tsqr-<service>`
audience. The gateway exchanges user tokens for short-lived service tokens
through autheo's internal `/internal/auth/exchange` endpoint. See `SECURITY.md`
and `tsqr-autheo/docs/JWT-CONTRACT.md`.

Autheo publishes the public key ring through the gateway at
`/.well-known/jwks.json`. To rotate without breaking in-flight tokens, follow
the steps in `SECURITY.md`.