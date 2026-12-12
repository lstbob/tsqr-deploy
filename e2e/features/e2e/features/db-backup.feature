@e2e
Feature: Database backup job and restore runbook
  The check e2e/checks/db-backup.sh runs the @unit scenarios. It reads the repository files, runs scripts/db-backup.sh with fake psql and pg_dump commands, and needs no running system.
  The check e2e/checks/db-backup-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-7 @REQ-11
  Scenario: The running backup service writes a dump for each database
    Given the stack started with e2e/stack-up.sh and the service backup started
    When I run "db-backup.sh --once" in the backup container
    Then the newest set holds 7 files that end with ".dump"
    And "pg_restore --list" reads each file without an error

  @api @REQ-15
  Scenario: The runbook restores a lost table
    Given the stack started with e2e/stack-up.sh and the service backup started
    And a probe table with one row in the database "tsqr_communities"
    And a backup set that was written after the probe table existed
    When I drop the probe table
    And I run the restore commands of the runbook for that set
    Then the probe table exists again with one row
    And the number of users in "tsqr_autheo" equals the number before the backup

  @api @REQ-16
  Scenario: The service autheo is healthy after the restore
    Given the runbook restore of a backup set is done
    When I restart the service autheo
    Then its health status becomes "healthy"

  @api @REQ-21
  Scenario: The gateway answers after the restore
    Given the runbook restore of a backup set is done and the services run
    When I send a GET request to "/api/auth/health" through the gateway
    Then the response status is 200

  @api @REQ-3 @REQ-4
  Scenario: The running backup container is not root and is healthy
    Given the stack started with e2e/stack-up.sh and the service backup started
    When I run "id -u" in the backup container
    Then it does not print "0"
    And the health status of the service backup becomes "healthy" after the first backup
