Feature: No token logging flags in the compose stack
  The checks in e2e/checks/no-token-logging-flags.sh and e2e/checks/no-token-logging-flags-selftest.sh run these scenarios.
  They read the compose files and need no running system.

  @unit @REQ-1
  Scenario: The stack does not log the password-reset token
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I read the environment of the merged stack
    Then no service sets "Email__LogResetToken"

  @unit @REQ-2
  Scenario: The stack does not log the email-confirmation token
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I read the environment of the merged stack
    Then no service sets "Email__LogConfirmationToken"

  @unit @REQ-3
  Scenario: The reset and confirmation links stay configured
    Given the compose file docker-compose.yml
    When I read the environment of the services autheo and identity
    Then the service autheo sets "Email__PasswordResetUrl"
    And the service identity sets "Email__ConfirmationUrl"

  @unit @REQ-4
  Scenario: The check fails when a log flag returns
    Given a copy of docker-compose.yml that sets "Email__LogResetToken" to "true"
    When I run the check "no-token-logging-flags.sh" on the copy
    Then the check prints "FAIL"
    And the check exits with a non-zero code

  @unit @REQ-4
  Scenario: The check passes on the compose files of the repository
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I run the check "no-token-logging-flags.sh"
    Then the check prints "PASS"
    And the check exits with code 0
