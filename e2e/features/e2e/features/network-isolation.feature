@e2e
Feature: Network isolation in the compose stack
  The checks e2e/checks/network-isolation.sh and e2e/checks/network-isolation-selftest.sh run the @unit scenarios.
  They read the compose files and need no running system.
  The check e2e/checks/network-isolation-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-10
  Scenario: The ui container cannot reach the database
    Given the stack started with e2e/stack-up.sh and the ui service
    When I open a TCP connection from the ui container to "postgres:5432"
    Then the connection fails

  @api @REQ-11
  Scenario: The gateway container cannot reach the database
    Given the stack started with e2e/stack-up.sh
    When I open a TCP connection from the gateway container to "postgres:5432"
    Then the connection fails

  @api @REQ-5 @REQ-7
  Scenario: A domain service can still reach the database
    Given the stack started with e2e/stack-up.sh
    When I open a TCP connection from the tool-lib container to "postgres:5432"
    Then the connection succeeds

  @api @REQ-1
  Scenario: The running web ports are bound to the loopback address
    Given the stack started with e2e/stack-up.sh
    When I read the host binding of the gateway container
    Then the host address is "127.0.0.1"

  @api @REQ-12
  Scenario: The gateway still reaches the services
    Given the stack started with e2e/stack-up.sh
    When I send GET "/api/auth/health" to the gateway
    Then the response status is 200
