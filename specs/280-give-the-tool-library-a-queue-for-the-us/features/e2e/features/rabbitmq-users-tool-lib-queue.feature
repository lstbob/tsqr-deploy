@e2e
Feature: The Tool Library has a queue for the user events
  The broker entrypoint declares the queue tsqr-tool-lib.integration-events, its dead-letter exchange and queue and the bindings
  for UserNameChanged and UserRegistered. The check e2e/checks/rabbitmq-users.sh runs the @unit scenarios against the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: The user list names the events that the Tool Library consumes
    Given the file rabbitmq/users.conf
    When the row of the user "tsqr-tool-lib" is read
    Then its consumed routing keys are "UserNameChanged" and "UserRegistered"
    And its topic write pattern allows only routing keys that start with "tool-library."

  @unit @REQ-2
  Scenario: The entrypoint declares the queue, the dead-letter exchange and the dead-letter queue
    Given the broker entrypoint runs with fake RabbitMQ commands and the file rabbitmq/users.conf
    When the definitions are imported
    Then the queue "tsqr-tool-lib.integration-events" is declared as a durable quorum queue with the dead-letter exchange "tsqr-tool-lib.integration-events.dlx"
    And the dead-letter queue "tsqr-tool-lib.integration-events.dlq" is declared and bound to the dead-letter exchange

  @unit @REQ-3
  Scenario: The queue is bound only to the consumed events
    Given the broker entrypoint runs with fake RabbitMQ commands and the file rabbitmq/users.conf
    When the definitions are imported
    Then "tsqr-tool-lib.integration-events" is bound to "tsqr.integration-events" with the routing keys "UserNameChanged" and "UserRegistered"
    And it has no other binding

  @unit @REQ-8
  Scenario: The README names the events that the Tool Library receives
    Given the file README.md
    When the table in the section "RabbitMQ users" is read
    Then the row of "tsqr-tool-lib" lists "UserNameChanged" and "UserRegistered" as received events
