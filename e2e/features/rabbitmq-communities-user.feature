@e2e
Feature: Communities has its own RabbitMQ user for the membership events
  The user tsqr-communities may publish only MemberJoinedCommunity and MemberLeftCommunity on the exchange
  tsqr.integration-events. It has no consumer, so the broker declares no queue for it. Autheo already consumes both events.
  The check e2e/checks/rabbitmq-users.sh runs the static @unit scenarios and reads the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the broker entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-3
  Scenario Outline: Communities can publish the member events
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-communities" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker confirms the message

    Examples:
      | key                   |
      | MemberJoinedCommunity |
      | MemberLeftCommunity   |

  @api @REQ-4
  Scenario Outline: Communities cannot publish any other event
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-communities" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker refuses the message with "ACCESS_REFUSED"

    Examples:
      | key                          |
      | UserEmailChanged             |
      | AccountConfirmed             |
      | tool-library.return-reminder |
      | MemberJoinedCommunityX       |

  @api @REQ-5
  Scenario Outline: No other service can publish the member events
    Given the stack started with e2e/stack-up.sh
    When the user "<user>" publishes a message with the routing key "<key>" to "tsqr.integration-events"
    Then the broker refuses the message with "ACCESS_REFUSED"

    Examples:
      | user          | key                   |
      | tsqr-autheo   | MemberJoinedCommunity |
      | tsqr-autheo   | MemberLeftCommunity   |
      | tsqr-identity | MemberJoinedCommunity |
      | tsqr-identity | MemberLeftCommunity   |
      | tsqr-tool-lib | MemberJoinedCommunity |
      | tsqr-tool-lib | MemberLeftCommunity   |

  @api @REQ-7 @REQ-8
  Scenario: Communities cannot change the topology or read other queues
    Given the stack started with e2e/stack-up.sh
    When the user "tsqr-communities" declares the exchange "tsqr-communities.integration-events.dlx"
    Then the broker refuses the declaration with "ACCESS_REFUSED"
    When the user "tsqr-communities" deletes the exchange "tsqr.integration-events"
    Then the broker refuses the deletion with "ACCESS_REFUSED"
    When the user "tsqr-communities" reads a message from the queue "tsqr-autheo.integration-events"
    Then the broker refuses the read with "ACCESS_REFUSED"
    And the user "tsqr-communities" has no tags

  @api @REQ-15
  Scenario: The stack starts with the current version of communities
    Given the stack started with e2e/stack-up.sh
    When all services report healthy
    Then the service "communities" is healthy
