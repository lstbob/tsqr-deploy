@e2e
Feature: The broker declares the topology and service users cannot change it
  The broker entrypoint declares the exchange tsqr.integration-events and, for each user that consumes events, its queue,
  dead-letter exchange, dead-letter queue and bindings. A service user can only publish to tsqr.integration-events and read
  its own queue and dead-letter queue, so it cannot bind an exchange to publish a routing key that is not its own.
  The check e2e/checks/rabbitmq-users.sh runs the static @unit scenarios. It reads the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the broker entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-7
  Scenario Outline: A service user cannot declare an exchange
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" declares the exchange "<exchange>"
    Then the broker refuses the declaration with "ACCESS_REFUSED"

    Examples:
      | user          | exchange                             |
      | tsqr-tool-lib | tsqr-tool-lib.integration-events     |
      | tsqr-autheo   | tsqr-autheo.integration-events.dlx   |
      | tsqr-identity | tsqr-identity.integration-events.dlx |

  @api @REQ-8
  Scenario Outline: A service user cannot bind an exchange
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" binds the exchange "<source>" to the exchange "tsqr.integration-events"
    Then the broker refuses the binding with "ACCESS_REFUSED"

    Examples:
      | user          | source                               |
      | tsqr-autheo   | tsqr-autheo.integration-events.dlx   |
      | tsqr-identity | tsqr-identity.integration-events.dlx |

  @api @REQ-9
  Scenario Outline: A service user cannot delete the integration exchange
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" deletes the exchange "tsqr.integration-events"
    Then the broker refuses the deletion with "ACCESS_REFUSED"

    Examples:
      | user          |
      | tsqr-tool-lib |
      | tsqr-autheo   |
      | tsqr-identity |

  @api @REQ-10
  Scenario Outline: A service user cannot publish to its dead-letter exchange
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" publishes a message with the routing key "<key>" to "<user>.integration-events.dlx"
    Then the broker refuses the message with "ACCESS_REFUSED"

    Examples:
      | user          | key              |
      | tsqr-autheo   | UserEmailChanged |
      | tsqr-identity | UserEmailChanged |

  @api @REQ-11
  Scenario: The Tool Library reminders still reach the broker
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-tool-lib" publishes "tool-library.pickup-due-reminder" and "tool-library.return-reminder" to "tsqr.integration-events"
    Then the broker confirms both messages
    And tool-lib is connected to the broker as "tsqr-tool-lib"

  @api @REQ-12
  Scenario Outline: A service cannot publish the events of another service
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker refuses the message with "ACCESS_REFUSED"

    Examples:
      | user          | key                          |
      | tsqr-autheo   | UserEmailChanged             |
      | tsqr-tool-lib | UserEmailChanged             |
      | tsqr-identity | AccountConfirmed             |
      | tsqr-autheo   | tool-library.return-reminder |

  @api @REQ-13
  Scenario Outline: A service user can read its own queues
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" reads a message from the queue "<queue>"
    Then the broker accepts the read

    Examples:
      | user          | queue                                  |
      | tsqr-autheo   | tsqr-autheo.integration-events         |
      | tsqr-autheo   | tsqr-autheo.integration-events.dlq     |
      | tsqr-identity | tsqr-identity.integration-events       |
      | tsqr-identity | tsqr-identity.integration-events.dlq   |

  @api @REQ-14
  Scenario Outline: A service user cannot read the queues of another service
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" reads a message from the queue "<queue>"
    Then the broker refuses the read with "ACCESS_REFUSED"

    Examples:
      | user          | queue                                |
      | tsqr-tool-lib | tsqr-autheo.integration-events       |
      | tsqr-tool-lib | tsqr-autheo.integration-events.dlq   |
      | tsqr-autheo   | tsqr-identity.integration-events.dlq |
