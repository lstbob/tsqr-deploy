@e2e
Feature: Identity avatars persist on a named volume
  The checks e2e/checks/compose-hardening.sh and e2e/checks/compose-hardening-selftest.sh run the @unit scenarios.
  They read the compose files and need no running system.
  The check e2e/checks/identity-avatars-stack.sh runs the @api scenario against the running stack.

  @api @REQ-4
  Scenario: An avatar survives re-creating the identity service
    Given the stack started with e2e/stack-up.sh
    And I write a file to "/app/avatars" in the identity container
    When I re-create the identity service with docker compose up
    And the identity service is healthy
    Then the file is still in "/app/avatars" in the identity container
