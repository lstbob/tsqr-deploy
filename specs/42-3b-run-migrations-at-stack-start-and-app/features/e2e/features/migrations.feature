@e2e
Feature: Database migrations at stack start and in CI
  The check e2e/checks/migrations.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The checks e2e/checks/compose-hardening-selftest.sh and e2e/checks/dockerfile-non-root-selftest.sh run the @unit scenarios about those checks.
  The check e2e/checks/migrations-db.sh runs the @api scenarios against the running stack or a Postgres-only stack in CI.

  @unit @REQ-1
  Scenario: The runner is a DbUp console project with a non-root image
    Given the folder migrate in the repository
    When I read the project file and the Dockerfile
    Then the project targets net10.0 and references the package dbup-postgresql
    And every FROM image is pinned by a sha256 digest
    And the last stage runs as USER $APP_UID

  @unit @REQ-2
  Scenario: The migrate service is a hardened one-shot service on the data network
    Given the compose file docker-compose.yml
    When I read the service migrate
    Then it is built from ./migrate
    And it mounts ./migrations read-only at /migrations
    And it receives TSQR_OWNER_PASSWORD
    And it waits for postgres to be healthy
    And it is only on the network data and publishes no port
    And it sets the restart policy "no" with user 1654, a read-only root, no capabilities, no-new-privileges, a memory limit and a /tmp tmpfs

  @unit @REQ-3
  Scenario: Every database service waits for the migrations
    Given the compose file docker-compose.yml
    When I read the dependencies of tool-lib, autheo, identity, support, soup-kitchen, communities and learning
    Then each one depends on migrate with the condition service_completed_successfully

  @unit @REQ-4
  Scenario: The init scripts still build a fresh volume
    Given the compose file docker-compose.yml
    When I read the volumes of the service postgres
    Then every file in infra is mounted read-only into /docker-entrypoint-initdb.d

  @unit @REQ-14 @REQ-15
  Scenario: Every migration script is named, new and additive
    Given the folders under migrations
    When I read every NNNN_name.sql script
    Then each of the seven databases has the script 0001_comment_schema_versions.sql
    And no script name is listed in a baseline.txt and no number is used twice in one folder
    And every CREATE has IF NOT EXISTS or OR REPLACE and every ADD COLUMN has IF NOT EXISTS
    And no script has a DROP, TRUNCATE or DELETE statement

  @unit @REQ-16
  Scenario: CI applies the migrations to a real Postgres
    Given the workflow .github/workflows/ci.yml
    When I read the job migrations
    Then it starts the service postgres on a new volume
    And it runs scripts/migrate-twice.sh and e2e/checks/migrations-db.sh
    And it removes the stack in a step that always runs

  @unit @REQ-19 @REQ-20
  Scenario: The migrations are documented and kept up to date
    Given the repository files
    When I read README.md and .github/dependabot.yml
    Then the README describes the migrate service, how to add a script, the CI job and the baseline step before migrate on an old volume
    And Dependabot updates the ecosystems docker and nuget for /migrate on the branch develop

  @unit @REQ-21
  Scenario: Only the one-shot migrate service may skip the restart policy
    Given a compose file where the service migrate sets the restart policy "no"
    When I run the compose hardening check
    Then the check passes
    And the check fails when migrate sets "unless-stopped"
    And the check fails when any other service sets the restart policy "no"

  @unit @REQ-22
  Scenario: The Dockerfile check reads the runner Dockerfile from the repository
    Given BISHOP_RUN_DIR names a folder that is not the parent of the repository
    When I run the Dockerfile non-root check
    Then it reads migrate/Dockerfile from the repository
