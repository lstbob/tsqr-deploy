Feature: Migration runner decision and schema version baseline
  The check e2e/checks/schema-baseline.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/schema-baseline-db.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: The ADR chooses DbUp
    Given the file docs/adr/0001-migration-runner.md
    When I read the decision
    Then it names DbUp as the chosen runner
    And it names FluentMigrator as the rejected alternative
    And it states a reason for the choice

  @unit @REQ-2 @REQ-3 @REQ-4
  Scenario: Every database has a manifest of the legacy init scripts
    Given the folder migrations
    When I read the baseline.txt of each of the seven databases
    Then each database has a folder with a baseline.txt
    And each baseline.txt lists, in sorted order, the infra scripts that connect to that database plus 01-create-dbs.sh
    And every name in a baseline.txt is a file in infra
    And every file in infra other than 99-schema-baseline.sh is listed in at least one baseline.txt

  @unit @REQ-5
  Scenario: The baseline script and the manifests are mounted
    Given the file docker-compose.yml
    When I read the volumes of the postgres service
    Then infra/99-schema-baseline.sh is mounted read-only into /docker-entrypoint-initdb.d/
    And the folder migrations is mounted read-only at /migrations

  @unit @REQ-14
  Scenario: The baseline script only adds
    Given the file infra/99-schema-baseline.sh
    When I read every statement
    Then every CREATE statement uses IF NOT EXISTS
    And every INSERT statement ends with ON CONFLICT DO NOTHING
    And the script has no DROP, TRUNCATE, DELETE or UPDATE statement

  @unit @REQ-15
  Scenario: The README documents the baseline step
    Given the file README.md
    When I read the section on upgrading an existing database volume
    Then it runs 99-schema-baseline.sh after the retrofit scripts
    And it refers to the ADR
