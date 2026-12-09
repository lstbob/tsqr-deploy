Feature: One least-privilege PostgreSQL role per service
  The check e2e/checks/service-roles.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/service-roles-db.sh runs the @api scenarios against the running stack. The scenario about a new volume is also proved by e2e/checks/fresh-volume.sh.

  @unit @REQ-1
  Scenario: Every connection string names its own role
    Given the file .env.example
    When I read the connection strings of tool-lib, autheo, identity, support, soup-kitchen, communities and learning
    Then every connection string has a Username
    And no Username equals the value of POSTGRES_USER
    And no two services share a Username

  @unit @REQ-2 @REQ-9
  Scenario: The init script creates the roles from environment variables
    Given the file infra/01-create-dbs.sh and the file docker-compose.yml
    When I read how the roles are created
    Then the script creates a login role for each of the seven services
    And the script reads each password from an environment variable
    And the script stops with a non-zero exit code when a password variable is empty
    And the service postgres in docker-compose.yml receives every password variable

  @unit @REQ-3 @REQ-4
  Scenario: Connect rights are limited to the owning role
    Given the file infra/29-service-roles.sql
    When I read the grants of each service database
    Then CONNECT is revoked from PUBLIC on each of the seven databases
    And CONNECT is granted to the service role of the database
    And CONNECT is not granted to the role of another service

  @unit @REQ-6
  Scenario: The owner role is separate from the service roles
    Given the files infra/01-create-dbs.sh, infra/29-service-roles.sql and .env.example
    When I read the owner role
    Then the owner role owns each service database
    And no connection string in .env.example uses the owner role
    And no service role is the owner role

  @unit @REQ-7
  Scenario: Service roles get data rights and no DDL rights
    Given the file infra/29-service-roles.sql
    When I read the privileges of the service roles
    Then each service role gets SELECT, INSERT, UPDATE and DELETE on all tables
    And each service role gets USAGE on all sequences
    And default privileges cover tables that later init scripts create
    And no service role gets CREATE on a schema or a database

  @unit @REQ-10
  Scenario: The new SQL file is mounted and documented
    Given the files docker-compose.yml and README.md
    When I look for infra/29-service-roles.sql
    Then docker-compose.yml mounts it into the postgres container
    And the README upgrade steps list it after 01-create-dbs.sh

  @api @REQ-3 @REQ-5
  Scenario: The soup-kitchen role cannot connect to the autheo database
    Given the stack is running on a new database volume
    When I connect to the database "tsqr_autheo" as the soup-kitchen role
    Then PostgreSQL refuses the connection with "permission denied"

  @api @REQ-3 @REQ-4
  Scenario: Each role connects to its own database only
    Given the stack is running on a new database volume
    When I connect as each service role to each of the seven databases
    Then the connection succeeds only for the database of that service
    And no database grants CONNECT to PUBLIC

  @api @REQ-6
  Scenario: The owner role owns the databases
    Given the stack is running on a new database volume
    When I read the owner of each service database
    Then each owner is the owner role

  @api @REQ-7
  Scenario: A service role reads and writes data but cannot create tables
    Given the stack is running on a new database volume
    When the learning role reads a table that 30-learning.sql created
    Then the read succeeds
    When the learning role runs CREATE TABLE in its own database
    Then PostgreSQL refuses the statement with "permission denied"

  @api @REQ-8 @REQ-12
  Scenario: The setup scripts can run again
    Given the stack is running on a new database volume
    When I run 01-create-dbs.sh and then 29-service-roles.sql again in the postgres container
    Then both exit with code 0
    And the admin user in tsqr_autheo still exists

  @api @REQ-11
  Scenario: All services start with their own roles
    Given the stack started on a new database volume
    When I send a GET request to "/api/auth/health"
    Then the response status is 200
    And every service that has a health check is healthy
