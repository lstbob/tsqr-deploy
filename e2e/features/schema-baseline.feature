@e2e
Feature: Migration runner decision and schema version baseline
  The check e2e/checks/schema-baseline.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/schema-baseline-db.sh runs the @api scenarios against the running stack.

  @api @REQ-6 @REQ-7 @REQ-8
  Scenario: A fresh stack records the baseline in every database
    Given the stack started on a new database volume
    When I read the table "_SchemaVersions" of each of the seven databases
    Then the table has the columns schemaversionsid, scriptname and applied
    And the scriptname values equal the lines of the baseline.txt of that database

  @api @REQ-9
  Scenario: An existing stack without the version table gets the same rows
    Given the stack started on a new database volume
    And the table "_SchemaVersions" is dropped from the database tsqr_autheo
    When I run /docker-entrypoint-initdb.d/99-schema-baseline.sh in the postgres container
    Then the script exits with code 0
    And the scriptname values of tsqr_autheo equal the lines of its baseline.txt

  @api @REQ-10
  Scenario: A second run changes nothing
    Given the stack started on a new database volume
    And I read every row of "_SchemaVersions" in each database
    When I run /docker-entrypoint-initdb.d/99-schema-baseline.sh in the postgres container
    Then the script exits with code 0
    And every row, including the applied time, is the same as before

  @api @REQ-11
  Scenario: A row that is not in the baseline stays
    Given the stack started on a new database volume
    And the database tsqr_support has a row with scriptname "0001_probe.sql" in "_SchemaVersions"
    When I run /docker-entrypoint-initdb.d/99-schema-baseline.sh in the postgres container
    Then the row "0001_probe.sql" is still in "_SchemaVersions" of tsqr_support

  @api @REQ-12 @REQ-16
  Scenario: A manifest for a missing database is rejected before any write
    Given the stack started on a new database volume
    And the table "_SchemaVersions" is dropped from the database tsqr_learning
    And a manifest folder for the database tsqr_missing in a temporary migrations directory
    When I run the script with MIGRATIONS_DIR set to the temporary directory
    Then the script exits with a non-zero code
    And the output names tsqr_missing
    And the table "_SchemaVersions" does not exist in tsqr_learning

  @api @REQ-13
  Scenario: The owner of the version table is tsqr_owner
    Given the stack started on a new database volume
    When I read the owner of "_SchemaVersions" in each database
    Then the owner is tsqr_owner

  @api @REQ-17
  Scenario: The service role cannot touch the version table
    Given the stack started on a new database volume
    When I read the privileges of "_SchemaVersions" in each database
    Then the service role of that database has no SELECT, INSERT, UPDATE or DELETE privilege on it
