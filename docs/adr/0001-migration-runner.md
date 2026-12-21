# ADR 0001: Migration runner

Status: accepted

## Context

The scripts in `infra/` are PostgreSQL init scripts. They run only on an empty
`pgdata` volume, so every schema change needs a manual retrofit (see "Upgrading
an existing database volume" in the README). No table records which scripts a
database has. The history is plain SQL, and some scripts use psql meta-commands
(`\connect`, `\gexec`, `\getenv`) that no .NET runner can execute.

## Decision

We choose DbUp.

- The history is ordered SQL scripts. DbUp runs SQL scripts in order and
  journals each one by file name.
- Its PostgreSQL journal is the table `"_SchemaVersions"` with the columns
  `schemaversionsid`, `scriptname` and `applied`. The baseline uses the same
  table, so DbUp can take over without a conversion.

## Rejected alternative

FluentMigrator is rejected because it expresses migrations as C# classes. It
would force us to rewrite the 39 SQL scripts as classes or wrap them as
embedded SQL, with no gain. This repository has no .NET project.

## Consequences

- Each database has a folder `migrations/<database>/`.
- `baseline.txt` in that folder lists the legacy `infra/` scripts that are
  recorded as applied. They are recorded and never run again by the runner.
- `infra/99-schema-baseline.sh` writes these rows into `"_SchemaVersions"` on a
  fresh stack and on an existing stack.
- New scripts go in `migrations/<database>/NNNN_name.sql`. They run as
  `tsqr_owner`, and each one is idempotent and additive.
- A new legacy script in `infra/` must be added to a `baseline.txt`.
- Wiring DbUp into a runner is a later task.
