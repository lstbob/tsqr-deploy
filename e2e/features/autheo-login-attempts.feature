Feature: Autheo table for the sign-in failure counter
  The check e2e/checks/autheo-login-attempts.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/autheo-login-attempts-db.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: The script defines the table
    Given the file infra/35-autheo-login-attempts.sql
    When I read the table definition
    Then the script connects to the database tsqr_autheo
    And the script creates login_attempts with email_key as the primary key
    And failures and window_start do not allow NULL
    And locked_until allows NULL
    And failures must be 0 or more
    And every CREATE statement uses IF NOT EXISTS

  @unit @REQ-2
  Scenario: The script only adds objects
    Given the file infra/35-autheo-login-attempts.sql
    When I read every statement
    Then the script has no DROP, TRUNCATE or DELETE FROM statement
    And the script has no INSERT INTO or UPDATE statement

  @unit @REQ-3
  Scenario: The grant to the service role is guarded
    Given the file infra/35-autheo-login-attempts.sql
    When I read the grants
    Then the script grants SELECT, INSERT, UPDATE and DELETE on login_attempts to tsqr_autheo_app
    And the grant runs only when the role exists in pg_roles

  @unit @REQ-4
  Scenario: The script is mounted and documented
    Given the files docker-compose.yml and README.md
    When I look for infra/35-autheo-login-attempts.sql
    Then docker-compose.yml mounts it into /docker-entrypoint-initdb.d/
    And the README upgrade list names it after 34-tool-library-fine-accounts.sql

  @api @REQ-2
  Scenario: A second run changes nothing
    Given the stack is running
    When I count the rows of login_attempts
    And I run 35-autheo-login-attempts.sql in the postgres container
    Then the script exits with code 0
    And the row count is the same as before
    And the table login_attempts exists

  @api @REQ-3
  Scenario: The autheo service role can use the table
    Given the stack is running
    When the role tsqr_autheo_app reads, inserts, updates and deletes a row of login_attempts in a transaction that rolls back
    Then every statement succeeds

  @api @REQ-1
  Scenario: The table rejects a negative failure count
    Given the stack is running
    When the admin inserts a row with failures -1 in a transaction that rolls back
    Then the insert fails
