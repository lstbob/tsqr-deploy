Feature: Identity avatars persist on a named volume
  The checks e2e/checks/compose-hardening.sh and e2e/checks/compose-hardening-selftest.sh run the @unit scenarios.
  They read the compose files and need no running system.
  The check e2e/checks/identity-avatars-stack.sh runs the @api scenario against the running stack.

  @unit @REQ-1 @REQ-2
  Scenario: The identity service mounts a declared named volume for avatars
    Given the compose file docker-compose.yml
    When I read the settings of the service identity
    Then the service identity mounts the named volume "identity-avatars" at "/app/avatars"
    And the top-level volumes declare "identity-avatars"

  @unit @REQ-3
  Scenario: The identity service has no tmpfs for avatars
    Given the compose file docker-compose.yml
    When I read the settings of the service identity
    Then the service identity mounts no tmpfs at "/app/avatars"

  @unit @REQ-5
  Scenario Outline: The hardening check rejects an identity service without persistent avatars
    Given a compose file where the service identity <setup>
    When I run the check "compose-hardening.sh"
    Then the check prints "FAIL"
    And the check exits with a non-zero code

    Examples:
      | setup                                      |
      | has no mount at "/app/avatars"             |
      | mounts only a tmpfs at "/app/avatars"      |
      | bind-mounts a host folder at "/app/avatars" |
      | uses a volume that is not declared         |

  @unit @REQ-5
  Scenario: The hardening check accepts the repository compose files
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I run the check "compose-hardening.sh"
    Then the check prints "PASS"
    And the check exits with code 0

  @unit @REQ-6
  Scenario: The identity service keeps its hardening settings
    Given the compose file docker-compose.yml
    When I read the settings of the service identity
    Then the service identity sets "read_only" to true
    And the service identity sets a user that is not "0" or "root"
    And the service identity mounts a tmpfs at "/tmp"

  @unit @REQ-7
  Scenario: The README documents the avatars volume
    Given the file README.md
    When I read the section on container hardening
    Then it names the volume "identity-avatars"
    And it says that "docker compose down -v" deletes the avatars
