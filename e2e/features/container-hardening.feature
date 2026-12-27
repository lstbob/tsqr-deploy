Feature: Hardened containers in the compose stack
  The checks e2e/checks/compose-hardening.sh and e2e/checks/compose-hardening-selftest.sh run the @unit scenarios.
  They read the compose files and need no running system.
  The check e2e/checks/non-root-containers.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: Every service runs as a non-root user
    Given the compose file docker-compose.yml
    When I read the settings of every service
    Then every service sets a user
    And no service user is "0" or "root"

  @unit @REQ-2 @REQ-3 @REQ-4
  Scenario: Every service has a read-only root filesystem and no privileges
    Given the compose file docker-compose.yml
    When I read the settings of every service
    Then every service sets "read_only" to true
    And every service drops the capability "ALL"
    And no service adds a capability or is privileged
    And every service sets "no-new-privileges:true"

  @unit @REQ-5 @REQ-6 @REQ-7
  Scenario: Every service has a memory limit, a restart policy and a /tmp tmpfs
    Given the compose file docker-compose.yml
    When I read the settings of every service
    Then every service sets a memory limit
    And every service other than the one-shot migrate sets the restart policy "unless-stopped"
    And every service mounts a tmpfs at "/tmp"

  @unit @REQ-8
  Scenario: The .NET health checks do not use curl
    Given the compose file docker-compose.yml
    When I read the health checks of the services
    Then no health check uses "curl" or "wget"
    And the services tool-lib, autheo, identity, support, soup-kitchen, communities and learning each have a health check

  @unit @REQ-11
  Scenario: The identity service has a writable avatars folder
    Given the compose file docker-compose.yml
    When I read the settings of the service identity
    Then the service identity mounts the named volume "identity-avatars" at "/app/avatars"

  @unit @REQ-10
  Scenario: The hardening check passes on the compose files of the repository
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I run the check "compose-hardening.sh"
    Then the check prints "PASS"
    And the check exits with code 0

  @unit @REQ-10
  Scenario Outline: The hardening check fails when a setting is weakened
    Given a hardened compose file with one service
    And the service has <change>
    When I run the check "compose-hardening.sh" on the file
    Then the check prints "FAIL"
    And the check exits with a non-zero code

    Examples:
      | change                          |
      | no user                         |
      | the user "0"                    |
      | the user "root:root"            |
      | read_only set to false          |
      | no cap_drop                     |
      | no no-new-privileges            |
      | no memory limit                 |
      | the restart policy "no"         |
      | no tmpfs at /tmp                |
      | privileged set to true          |
      | a health check that uses curl   |

  @unit @REQ-10
  Scenario: The hardening check fails when an override file sets the root user
    Given a hardened compose file with one service
    And an override file that sets the user of the service to "0"
    When I run the check "compose-hardening.sh" on both files
    Then the check prints "FAIL"
    And the check exits with a non-zero code

  @api @REQ-1
  Scenario: No running container runs as root
    Given the stack started with e2e/stack-up.sh
    When I run "id -u" in every running service container
    Then no service container prints "0"

  @api @REQ-2 @REQ-3
  Scenario: Every running container is read-only and has no capabilities
    Given the stack started with e2e/stack-up.sh
    When I inspect every running service container
    Then every container has a read-only root filesystem
    And every container drops the capability "ALL"

  @api @REQ-9
  Scenario: The stack passes its health checks
    Given the stack started with e2e/stack-up.sh
    When I read the health status of every running service container
    Then every container that has a health check is "healthy"

  @api @REQ-11
  Scenario: The identity service can store an avatar file
    Given the stack started with e2e/stack-up.sh
    When I write a file to "/app/avatars" in the identity container
    Then the write succeeds
