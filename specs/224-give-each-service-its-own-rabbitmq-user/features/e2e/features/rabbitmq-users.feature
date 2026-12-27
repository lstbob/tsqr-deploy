Feature: One RabbitMQ user per service
  Each service connects to the broker with its own user. A user may publish only the routing keys of its own events
  and may read only its own queues, so no service can publish a false UserEmailChanged.
  The check e2e/checks/rabbitmq-users.sh runs the static @unit scenarios. It reads the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the broker entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1 @REQ-9
  Scenario Outline: Only the owner of an event may publish its routing key
    Given the user table rabbitmq/users.conf
    When I match the routing key "<key>" against the topic write pattern of each service user
    Then only the user "<owner>" may publish it

    Examples:
      | key                              | owner         |
      | UserEmailChanged                 | tsqr-identity |
      | UserNameChanged                  | tsqr-identity |
      | UserRegistered                   | tsqr-identity |
      | AccountConfirmed                 | tsqr-autheo   |
      | UserEmailChangeRejected          | tsqr-autheo   |
      | tool-library.pickup-due-reminder | tsqr-tool-lib |
      | tool-library.return-reminder     | tsqr-tool-lib |

  @unit @REQ-1 @REQ-9
  Scenario: The topic write patterns allow no look-alike routing key
    Given the user table rabbitmq/users.conf
    When I read the topic write pattern of each service user
    Then each pattern is anchored at the start and at the end
    And no pattern contains a curly brace
    And no service user may publish "UserEmailChangedX", "xUserEmailChanged", "#", "*" or an empty routing key

  @unit @REQ-1
  Scenario: The user table names each service user and its password variable
    Given the user table rabbitmq/users.conf
    When I read the service users
    Then the users are "tsqr-tool-lib", "tsqr-autheo" and "tsqr-identity"
    And their password variables are "RABBITMQ_TOOL_LIB_PASSWORD", "RABBITMQ_AUTHEO_PASSWORD" and "RABBITMQ_IDENTITY_PASSWORD"

  @unit @REQ-7 @REQ-8
  Scenario: Each service connects with its own user
    Given the compose file docker-compose.yml
    When I read the RabbitMQ settings of the services tool-lib, autheo and identity
    Then tool-lib connects as "tsqr-tool-lib" with the password from "RABBITMQ_TOOL_LIB_PASSWORD"
    And autheo connects as "tsqr-autheo" with the password from "RABBITMQ_AUTHEO_PASSWORD"
    And identity connects as "tsqr-identity" with the password from "RABBITMQ_IDENTITY_PASSWORD"
    And no service except rabbitmq reads "RABBITMQ_USER" or "RABBITMQ_PASSWORD"

  @unit @REQ-6
  Scenario: Compose stops when a service password is missing
    Given an env file without a value for "RABBITMQ_AUTHEO_PASSWORD"
    When I run docker compose config with that env file
    Then docker compose stops with an error that names "RABBITMQ_AUTHEO_PASSWORD"

  @unit @REQ-4
  Scenario: The broker is healthy only after the users are set
    Given the compose file docker-compose.yml
    When I read the health check of the service rabbitmq
    Then the health check needs the ready marker that the entrypoint writes after the users are set
    And the health check does not use "curl" or "wget"

  @unit @REQ-2 @REQ-3 @REQ-13 @REQ-16
  Scenario: The entrypoint creates missing users and updates existing users
    Given the broker already has the user "tsqr-tool-lib"
    And the broker has no user "tsqr-autheo" and no user "tsqr-identity"
    When the rabbitmq entrypoint starts the broker
    Then it creates the users "tsqr-autheo" and "tsqr-identity" with their passwords
    And it sets the password of "tsqr-tool-lib" from "RABBITMQ_TOOL_LIB_PASSWORD"
    And it gives each service user no tags
    And it limits each service user to "tsqr.integration-events" and its own "<user>.integration-events" queue, dead-letter exchange and dead-letter queue
    And it sets the topic permission of each service user on "tsqr.integration-events" from the user table
    And it writes the ready marker only after the last permission is set

  @unit @REQ-5
  Scenario: A provisioning failure stops the broker
    Given setting a topic permission fails
    When the rabbitmq entrypoint starts the broker
    Then the entrypoint stops the broker
    And it exits with a non-zero status
    And it writes no ready marker

  @unit @REQ-5 @REQ-6
  Scenario: An empty service password stops the broker
    Given "RABBITMQ_IDENTITY_PASSWORD" is empty in the environment of the entrypoint
    When the rabbitmq entrypoint starts the broker
    Then the entrypoint stops the broker
    And it exits with a non-zero status

  @unit @REQ-18 @REQ-19
  Scenario: The example file holds placeholders and CI makes random passwords
    Given the file .env.example
    When I run e2e/ci-prepare.sh twice into two env files
    Then .env.example sets each service password variable to a value that starts with "CHANGE_ME_"
    And each env file has a random value for each service password variable
    And the two env files have different values

  @unit @REQ-20
  Scenario: The service users are documented
    Given the files README.md and SECURITY.md
    When I search for the RabbitMQ service users
    Then both files name "tsqr-tool-lib", "tsqr-autheo" and "tsqr-identity"
    And both files name "RABBITMQ_TOOL_LIB_PASSWORD", "RABBITMQ_AUTHEO_PASSWORD" and "RABBITMQ_IDENTITY_PASSWORD"
    And SECURITY.md describes the remaining exchange-to-exchange binding risk
