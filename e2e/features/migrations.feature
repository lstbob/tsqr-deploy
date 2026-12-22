@e2e
Feature: Database migrations at stack start and in CI
  The check e2e/checks/migrations.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The checks e2e/checks/compose-hardening-selftest.sh and e2e/checks/dockerfile-non-root-selftest.sh run the @unit scenarios about those checks.
  The check e2e/checks/migrations-db.sh runs the @api scenarios against the running stack or a Postgres-only stack in CI.

  @api @REQ-5 @REQ-6 @REQ-12
  Scenario: The stack start applies and journals every new script
    Given the stack started on a new database volume
    When I read "_SchemaVersions" of each of the seven databases
    Then it holds the lines of its baseline.txt and the name 0001_comment_schema_versions.sql
    And the table "_SchemaVersions" has the comment set by the script

  @api @REQ-8 @REQ-12 @REQ-16
  Scenario: A second run applies nothing
    Given the stack started on a new database volume
    And I read every row of "_SchemaVersions" in each database
    When I run the migrate service again
    Then it exits with code 0
    And it prints "applied 0 scripts" for every database
    And every row, including the applied time, is the same as before

  @api @REQ-18
  Scenario: An existing volume gets only the new script
    Given the stack started on a new database volume
    And a migrations folder for tsqr_support that also holds the new script 9001_probe_new.sql
    When I run the migrate service on that folder
    Then it prints "migrate: tsqr_support: applied 1 scripts"
    And the only new row in "_SchemaVersions" of tsqr_support is 9001_probe_new.sql

  @api @REQ-7
  Scenario: A baseline name is never executed
    Given the stack started on a new database volume
    And a migrations folder for tsqr_support whose baseline.txt lists 0002_probe_listed.sql
    And the script 0002_probe_listed.sql divides by zero
    When I run the migrate service on that folder
    Then it exits with code 0
    And the runner adds no row 0002_probe_listed.sql to "_SchemaVersions"

  @api @REQ-9
  Scenario: A failing script is rolled back and stops the run
    Given the stack started on a new database volume
    And a migrations folder for tsqr_support with 8001_probe_fail.sql that divides by zero and 8002_probe_create.sql that creates a table
    When I run the migrate service on that folder
    Then it exits with a non-zero code
    And the output names tsqr_support and 8001_probe_fail.sql
    And "_SchemaVersions" has no row for either probe script
    And the table of 8002_probe_create.sql does not exist

  @api @REQ-10
  Scenario: A database without the version table is rejected before any write
    Given the stack started on a new database volume
    And the row 0001_comment_schema_versions.sql is removed from "_SchemaVersions" of tsqr_support
    And the table "_SchemaVersions" is dropped from tsqr_learning
    When I run the migrate service
    Then it exits with a non-zero code
    And the output names tsqr_learning
    And the table "_SchemaVersions" still does not exist in tsqr_learning
    And tsqr_support still has no row 0001_comment_schema_versions.sql

  @api @REQ-10
  Scenario: A folder for a missing database is rejected before any write
    Given the stack started on a new database volume
    And a migrations folder for the database tsqr_missing next to a folder for tsqr_support with a new script
    When I run the migrate service on those folders
    Then it exits with a non-zero code
    And the output names tsqr_missing
    And the new script of tsqr_support has no row in "_SchemaVersions"

  @api @REQ-11
  Scenario: A script with an invalid name is rejected before any write
    Given the stack started on a new database volume
    And a migrations folder for tsqr_support with the new script 9001_probe_new.sql and the file probe.sql
    When I run the migrate service on that folder
    Then it exits with a non-zero code
    And the output names probe.sql
    And 9001_probe_new.sql has no row in "_SchemaVersions"

  @api @REQ-13
  Scenario: The runner waits for Postgres to accept connections
    Given the service postgres is stopped
    When I start the migrate service and start postgres a few seconds later
    Then the migrate service exits with code 0

  @api @REQ-16 @REQ-17
  Scenario: The CI procedure passes on the repository migrations
    Given the stack started on a new database volume
    When I run scripts/migrate-twice.sh
    Then it exits with code 0
    And every NNNN_name.sql script has a row in "_SchemaVersions" again

  @api @REQ-17
  Scenario: CI fails when a script is not idempotent
    Given the stack started on a new database volume
    And a migrations folder for tsqr_support with 9001_probe_not_idempotent.sql that creates a table without IF NOT EXISTS
    When I run scripts/migrate-twice.sh on that folder
    Then it exits with a non-zero code
    And the output names 9001_probe_not_idempotent.sql

  @api @REQ-17
  Scenario: A failed CI procedure keeps the journal rows
    Given the stack started on a new database volume
    And a migrations folder for tsqr_support with 9001_probe_not_idempotent.sql and the later script 9002_probe_later.sql
    When I run scripts/migrate-twice.sh on that folder and it fails
    Then every script of that folder still has a row in "_SchemaVersions"
    And the next run of the migrate service on that folder exits with code 0

  @api @REQ-9
  Scenario: A script that runs longer than the limit is stopped
    Given the stack started on a new database volume
    And MIGRATE_SCRIPT_TIMEOUT_SECONDS is 1
    And a migrations folder for tsqr_support with 9001_probe_slow.sql that sleeps for 5 seconds
    When I run the migrate service on that folder
    Then it exits with a non-zero code
    And the output names 9001_probe_slow.sql
    And 9001_probe_slow.sql has no row in "_SchemaVersions"

  @api @REQ-6
  Scenario: The service role still cannot touch the version table
    Given the stack started on a new database volume
    When I read the privileges of "_SchemaVersions" in each database after the migrate service ran
    Then the service role of that database has no SELECT, INSERT, UPDATE or DELETE privilege on it
