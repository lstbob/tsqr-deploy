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

  @api @REQ-2 @REQ-3
  Scenario: The running broker has the queue and its bindings
    Given the stack started with e2e/stack-up.sh
    When the queues and bindings of the broker are listed
    Then "tsqr-tool-lib.integration-events" is a quorum queue bound to "tsqr.integration-events" with exactly the keys "UserNameChanged" and "UserRegistered"
    And "tsqr-tool-lib.integration-events.dlq" exists

  @api @REQ-4
  Scenario Outline: The Tool Library can read its own queues
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-tool-lib" reads a message from the queue "<queue>"
    Then the broker accepts the read

    Examples:
      | queue                                  |
      | tsqr-tool-lib.integration-events       |
      | tsqr-tool-lib.integration-events.dlq   |

  @api @REQ-5
  Scenario Outline: Other services cannot read the queues of the Tool Library
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" reads a message from the queue "<queue>"
    Then the broker refuses the read with "ACCESS_REFUSED"

    Examples:
      | user          | queue                                  |
      | tsqr-autheo   | tsqr-tool-lib.integration-events       |
      | tsqr-autheo   | tsqr-tool-lib.integration-events.dlq   |
      | tsqr-identity | tsqr-tool-lib.integration-events       |
      | tsqr-identity | tsqr-tool-lib.integration-events.dlq   |

  @api @REQ-6
  Scenario Outline: The Tool Library still cannot publish the user events
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-tool-lib" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker refuses the message with "ACCESS_REFUSED"

    Examples:
      | key              |
      | UserRegistered   |
      | UserNameChanged  |

  @api @REQ-7
  Scenario: The stack starts with the current Tool Library
    Given the stack started with e2e/stack-up.sh
    When the connections of the broker are listed
    Then tool-lib is connected to the broker as "tsqr-tool-lib"
    And the tool-lib log shows no ACCESS_REFUSED

  @unit @REQ-8
  Scenario: The README names the events that the Tool Library receives
    Given the file README.md
    When the table in the section "RabbitMQ users" is read
    Then the row of "tsqr-tool-lib" lists "UserNameChanged" and "UserRegistered" as received events
