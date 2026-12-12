Feature: Database backup job and restore runbook
  The check e2e/checks/db-backup.sh runs the @unit scenarios. It reads the repository files, runs scripts/db-backup.sh with fake psql and pg_dump commands, and needs no running system.
  The check e2e/checks/db-backup-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1 @REQ-2 @REQ-4
  Scenario: The service backup uses the postgres image and its own volume
    Given the compose file docker-compose.yml
    When I read the settings of the service backup
    Then the image equals the image of the service postgres
    And the service is on the network "tsqr-net"
    And the service mounts the named volume "pgbackups"
    And the volume "pgbackups" is declared at the top level and is not "pgdata"
    And the service waits for the service postgres with the condition "service_healthy"

  @unit @REQ-3
  Scenario: The service backup is hardened
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I run the check "compose-hardening.sh"
    Then the check prints "PASS"
    And the service backup has a non-root user, a read-only root filesystem, no capabilities, "no-new-privileges:true", a memory limit, the restart policy "unless-stopped" and a tmpfs at "/tmp"

  @unit @REQ-5
  Scenario: The credentials come from the .env file
    Given the compose file docker-compose.yml
    When I read the environment of the service backup
    Then the user is read from "POSTGRES_USER"
    And the password is read from "POSTGRES_PASSWORD"

  @unit @REQ-19
  Scenario: No committed file holds a literal password for the backup
    Given the files docker-compose.yml, e2e/compose.e2e.yml, .env.example, README.md and scripts/db-backup.sh
    When I search them for a literal value of PGPASSWORD
    Then no file holds a literal password for the service backup

  @unit @REQ-6
  Scenario: The interval and the retention count have defaults
    Given the file docker-compose.yml
    When I read the settings BACKUP_INTERVAL_SECONDS and BACKUP_RETENTION_COUNT of the service backup
    Then docker-compose.yml uses the defaults "86400" and "7"

  @unit @REQ-20
  Scenario: The example environment file documents both variables
    Given the file .env.example
    When I search for BACKUP_INTERVAL_SECONDS and BACKUP_RETENTION_COUNT
    Then .env.example documents both variables with a value

  @unit @REQ-7
  Scenario: One run writes one custom-format dump for each database
    Given fake psql and pg_dump commands and the databases "tsqr_autheo" and "tsqr_support"
    When I run "scripts/db-backup.sh --once"
    Then the script exits with code 0
    And the backup folder has one new folder named with a UTC timestamp
    And that folder holds "tsqr_autheo.dump" and "tsqr_support.dump"
    And every pg_dump call used the option "-Fc"
    And the database "postgres" and the template databases are not dumped

  @unit @REQ-8
  Scenario: Only the newest sets stay
    Given a backup folder with 3 old sets and BACKUP_RETENTION_COUNT set to 3
    When I run "scripts/db-backup.sh --once"
    Then the backup folder holds the new set and the 2 newest old sets
    And the oldest set is deleted
    And a file in the folder that is not a set is not deleted

  @unit @REQ-9
  Scenario: A failed dump leaves the old sets unchanged
    Given a backup folder with 3 old sets and BACKUP_RETENTION_COUNT set to 3
    And the fake pg_dump fails for the database "tsqr_support"
    When I run "scripts/db-backup.sh --once"
    Then the script exits with a non-zero code
    And the backup folder holds exactly the 3 old sets
    And no folder named ".partial-*" remains

  @unit @REQ-10
  Scenario Outline: A wrong number stops the job before any dump
    Given fake psql and pg_dump commands
    And <variable> is set to "<value>"
    When I run "scripts/db-backup.sh --once"
    Then the script exits with a non-zero code
    And pg_dump is not called

    Examples:
      | variable                | value |
      | BACKUP_RETENTION_COUNT  | 0     |
      | BACKUP_RETENTION_COUNT  | abc   |
      | BACKUP_INTERVAL_SECONDS | -5    |
      | BACKUP_INTERVAL_SECONDS | 1.5   |

  @unit @REQ-11
  Scenario: The script repeats the backup in a loop
    Given the file scripts/db-backup.sh
    When I read how the script runs without an argument
    Then it runs a backup first
    And it waits BACKUP_INTERVAL_SECONDS seconds between two backups
    And a failed backup in loop mode does not end the loop

  @unit @REQ-12
  Scenario: The health check compares the last success with twice the interval
    Given the file scripts/db-backup.sh and the service backup in docker-compose.yml
    When I run "scripts/db-backup.sh --check" with BACKUP_INTERVAL_SECONDS set to 100
    Then it exits with code 0 if ".last-success" is 150 seconds old
    And it exits with code 1 if ".last-success" is 250 seconds old
    And it exits with code 1 if ".last-success" does not exist
    And the health check of the service backup runs "db-backup.sh --check" and does not use "curl" or "wget"

  @unit @REQ-13 @REQ-14
  Scenario: The README has the restore runbook and a restore test record
    Given the file README.md
    When I read the section "Backup and restore"
    Then it lists the steps: stop the stack, remove only the pgdata volume, start postgres, run pg_restore for each dump, start the stack
    And it warns that "docker compose down -v" deletes the volume "pgbackups"
    And the section "Stopping" carries the same warning
    And the section has a "Restore test" record with a date in the form YYYY-MM-DD and a result

  @unit @REQ-17
  Scenario: The e2e stack gives the backup service no fixed container name
    Given the file e2e/compose.e2e.yml
    When I read the settings of the service backup
    Then the container name is reset

  @unit @REQ-18
  Scenario: The security document names the sensitive data in the backups
    Given the file SECURITY.md
    When I search for the volume "pgbackups"
    Then SECURITY.md says that the volume holds a full copy of the sensitive data
    And SECURITY.md says that the volume needs the same protection as the volume "pgdata"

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
