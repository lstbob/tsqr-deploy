@e2e
Feature: Communities has its own RabbitMQ user for the membership events
  The user tsqr-communities may publish only MemberJoinedCommunity and MemberLeftCommunity on the exchange
  tsqr.integration-events. It has no consumer, so the broker declares no queue for it. Autheo already consumes both events.
  The check e2e/checks/rabbitmq-users.sh runs the static @unit scenarios and reads the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the broker entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1 @REQ-2
  Scenario: The user list defines the communities user with only the two member events
    Given the file rabbitmq/users.conf
    When the line of the user "tsqr-communities" is read
    Then it names the password variable "RABBITMQ_COMMUNITIES_PASSWORD"
    And its write pattern is anchored and allows only "MemberJoinedCommunity" and "MemberLeftCommunity"
    And it lists no consumed routing keys

  @unit @REQ-5
  Scenario Outline: Only communities may publish the member events
    Given the file rabbitmq/users.conf
    When the write patterns of all service users are matched against the routing key "<key>"
    Then only the user "tsqr-communities" matches

    Examples:
      | key                   |
      | MemberJoinedCommunity |
      | MemberLeftCommunity   |

  @unit @REQ-6 @REQ-8
  Scenario: The broker entrypoint sets the communities user and declares no queue for it
    Given the broker entrypoint runs with fake RabbitMQ commands
    When the broker starts
    Then the user "tsqr-communities" is created with the password of "RABBITMQ_COMMUNITIES_PASSWORD" and no tags
    And no queue, dead-letter exchange or dead-letter queue is declared for "tsqr-communities"

  @unit @REQ-9 @REQ-10
  Scenario: Communities connects with its own user and waits for the broker
    Given the file docker-compose.yml
    When the service "communities" is read
    Then RabbitMq__User is "tsqr-communities" and RabbitMq__Password comes from "RABBITMQ_COMMUNITIES_PASSWORD"
    And RabbitMq__DeclareTopology is "false"
    And the service depends on "rabbitmq" with the condition "service_healthy"

  @unit @REQ-11
  Scenario Outline: Compose stops without the communities password
    Given an env file where RABBITMQ_COMMUNITIES_PASSWORD is <state>
    When docker compose config runs
    Then it stops with an error that names "RABBITMQ_COMMUNITIES_PASSWORD"

    Examples:
      | state |
      | empty |
      | unset |

  @unit @REQ-12 @REQ-13
  Scenario: The example file and the CI script handle the new password
    Given the file .env.example and the script e2e/ci-prepare.sh
    When ci-prepare.sh creates two env files
    Then .env.example holds a CHANGE_ME_ placeholder for "RABBITMQ_COMMUNITIES_PASSWORD"
    And the two env files hold different random values for it

  @unit @REQ-14
  Scenario: The documents describe the communities user
    Given the files README.md and SECURITY.md
    When they are read
    Then both name "tsqr-communities" and "RABBITMQ_COMMUNITIES_PASSWORD"
    And README.md lists the two events that the user may publish
