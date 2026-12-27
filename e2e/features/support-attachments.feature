Feature: Named volume for the support ticket attachments
  The check e2e/checks/support-attachments.sh runs the @unit scenarios. It reads docker-compose.yml and README.md and needs no running system.

  @unit @REQ-1
  Scenario: The service support mounts the attachments volume
    Given the compose file docker-compose.yml
    When I read the volumes of the service support
    Then the service mounts the named volume "supportattachments" at "/var/lib/tsqr-support/attachments"
    And the mount is not read-only
    And the mount is not a bind mount of a host path

  @unit @REQ-2
  Scenario: The attachments volume is declared at the top level
    Given the compose file docker-compose.yml
    When I read the top-level volumes
    Then the volume "supportattachments" is declared
    And the volumes "pgdata", "pgbackups" and "rabbitmqdata" are still declared

  @unit @REQ-3
  Scenario: The service support stays hardened
    Given the compose file docker-compose.yml
    When I read the settings of the service support
    Then the root filesystem is read-only
    And the user is not root
    And the check "compose-hardening.sh" prints "PASS"

  @unit @REQ-4
  Scenario: The README records the backup decision
    Given the file README.md
    When I read the section on backup and restore
    Then it names the volume "supportattachments" and the path "/var/lib/tsqr-support/attachments"
    And it states that the backup job does not include the volume

  @unit @REQ-5
  Scenario: The README warns that down -v deletes the attachments
    Given the file README.md
    When I read the section on backup and restore
    Then it states that "docker compose down -v" deletes the volume "supportattachments"
