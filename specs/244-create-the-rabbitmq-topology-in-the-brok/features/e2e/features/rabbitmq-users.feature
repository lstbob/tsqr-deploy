@e2e
Feature: The broker declares the topology and service users cannot change it
  The broker entrypoint declares the exchange tsqr.integration-events and, for each user that consumes events, its queue,
  dead-letter exchange, dead-letter queue and bindings. A service user can only publish to tsqr.integration-events and read
  its own queue and dead-letter queue, so it cannot bind an exchange to publish a routing key that is not its own.
  The check e2e/checks/rabbitmq-users.sh runs the static @unit scenarios. It reads the repository files.
  The check e2e/checks/rabbitmq-users-entrypoint.sh runs the broker entrypoint with fake RabbitMQ commands.
  The check e2e/checks/rabbitmq-users-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1 @REQ-2 @REQ-3
  Scenario: The entrypoint declares the exchange and the queues of the consuming users
    Given the file rabbitmq/users.conf lists the consumed routing keys of each service user, or "-" for none
    When I run the broker entrypoint with fake RabbitMQ commands
    Then the definitions declare the durable topic exchange "tsqr.integration-events"
    And the definitions declare for "tsqr-autheo" and "tsqr-identity" the queue, the dead-letter exchange, the dead-letter queue and their bindings
    And the queue has the dead-letter exchange "<user>.integration-events.dlx" as argument
    And the definitions declare no queue, no dead-letter exchange and no dead-letter queue for "tsqr-tool-lib"

  @unit @REQ-4 @REQ-5 @REQ-6
  Scenario: The entrypoint sets the least-privilege permissions
    Given the file rabbitmq/users.conf lists the service users
    When I run the broker entrypoint with fake RabbitMQ commands
    Then each service user gets the configure permission "^$"
    And each service user gets the write permission "^tsqr\.integration-events$"
    And the read permission of each service user matches only its own queue and its own dead-letter queue
    And the read permission of each service user does not match its own dead-letter exchange or "tsqr.integration-events"

  @unit @REQ-16
  Scenario: A topology failure stops the broker
    Given the fake RabbitMQ command fails when it imports the definitions
    When I run the broker entrypoint with fake RabbitMQ commands
    Then the entrypoint exits with a non-zero status
    And no ready marker exists
    And the broker process was stopped

  @unit @REQ-15
  Scenario: The services declare nothing
    Given the file docker-compose.yml
    When I read the environment of the services "tool-lib", "autheo" and "identity"
    Then "RabbitMq__DeclareTopology" is "false" in each of them

  @unit @REQ-17
  Scenario: The README describes the topology and the upgrade step
    Given the file README.md
    When I read the RabbitMQ section
    Then it describes that the broker declares the topology
    And it describes the permissions of a service user
    And it describes the upgrade step for an existing broker volume

  @unit @REQ-18
  Scenario: The security document no longer lists the binding risk as open
    Given the file SECURITY.md
    When I read the RabbitMQ sections
    Then the exchange-to-exchange binding is not listed as an open risk

  @unit @REQ-19
  Scenario: The feature file is in the feature folder
    Given the repository files
    When I look for the RabbitMQ service users feature file
    Then the file e2e/features/rabbitmq-users.feature exists
    And the file e2e/features/e2e/features/rabbitmq-users.feature does not exist
