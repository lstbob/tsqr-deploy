@e2e
Feature: RabbitMQ in the Docker stack
  The check e2e/checks/rabbitmq.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/rabbitmq-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-11 @REQ-12
  Scenario: RabbitMQ runs and is healthy in the stack
    Given the stack started with e2e/stack-up.sh
    When I read the status of the service rabbitmq
    Then the service is running
    And its health status is "healthy"

  @api @REQ-15 @REQ-16
  Scenario: The running e2e stack publishes no port for rabbitmq
    Given the stack started with e2e/stack-up.sh
    When I read the published ports of the service rabbitmq
    Then no host port is published
    And the container has no fixed name "tsqr-rabbitmq"

  @api @REQ-3 @REQ-13
  Scenario: The running broker uses the random password of the run
    Given the stack started with e2e/stack-up.sh
    When I run "rabbitmq-diagnostics -q check_running" in the rabbitmq container
    Then the command succeeds
    And the password of the container is not a "CHANGE_ME_" value

  @api @REQ-10
  Scenario: The running broker container is not root
    Given the stack started with e2e/stack-up.sh
    When I run "id -u" in the rabbitmq container
    Then it does not print "0"
