@e2e
Feature: One RabbitMQ user per service
  Each service connects to the broker with its own user. A user may publish only the routing keys of its own events
  and may read only its own queues, so no service can publish a false UserEmailChanged.
  The check e2e/checks/rabbitmq-users.sh runs the static @unit scenarios. It reads the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the broker entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-10
  Scenario: Autheo cannot publish UserEmailChanged
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-autheo" publishes a message with the routing key "UserEmailChanged" to "tsqr.integration-events"
    Then the broker refuses the message with "ACCESS_REFUSED"

  @api @REQ-11
  Scenario Outline: A service cannot publish the events of another service
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker refuses the message with "ACCESS_REFUSED"

    Examples:
      | user          | key                          |
      | tsqr-tool-lib | UserEmailChanged             |
      | tsqr-tool-lib | AccountConfirmed             |
      | tsqr-identity | AccountConfirmed             |
      | tsqr-autheo   | tool-library.return-reminder |

  @api @REQ-12 @REQ-17
  Scenario: The Tool Library reminders still reach the broker
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-tool-lib" publishes "tool-library.pickup-due-reminder" and "tool-library.return-reminder" to "tsqr.integration-events"
    Then the broker confirms both messages
    And tool-lib is connected to the broker as "tsqr-tool-lib"
    And no service is connected to the broker as the admin user

  @api @REQ-12
  Scenario Outline: Each service can publish its own events
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker confirms the message

    Examples:
      | user          | key              |
      | tsqr-identity | UserEmailChanged |
      | tsqr-autheo   | AccountConfirmed |

  @api @REQ-14
  Scenario: A service cannot read the queue of another service
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-tool-lib" reads a message from the queue "tsqr-autheo.integration-events"
    Then the broker refuses the read with "ACCESS_REFUSED"

  @api @REQ-15
  Scenario: A service cannot publish through another topic exchange
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-tool-lib" publishes a message with the routing key "UserEmailChanged" to "amq.topic"
    Then the broker refuses the message with "ACCESS_REFUSED"

  @api @REQ-2 @REQ-3 @REQ-9 @REQ-16
  Scenario: The running broker has the service users and their topic permissions
    Given the stack started with e2e/stack-up.sh
    When I list the users and the topic permissions of the broker
    Then the users "tsqr-tool-lib", "tsqr-autheo" and "tsqr-identity" exist with no tags
    And each of them has a topic permission on "tsqr.integration-events"
