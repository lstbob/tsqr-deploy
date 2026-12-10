Feature: RabbitMQ in the Docker stack
  The check e2e/checks/rabbitmq.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/rabbitmq-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: The service rabbitmq uses a pinned image with the management plugin
    Given the compose file docker-compose.yml
    When I read the settings of the service rabbitmq
    Then the service is on the network "tsqr-net"
    And the image tag ends with "-management"
    And the image tag is not "latest" and is not a bare major version

  @unit @REQ-2
  Scenario: The broker data is on a named volume
    Given the compose file docker-compose.yml
    When I read the volumes of the service rabbitmq
    Then the service mounts the named volume "rabbitmqdata" at "/var/lib/rabbitmq"
    And the volume "rabbitmqdata" is declared at the top level

  @unit @REQ-3 @REQ-19
  Scenario: The credentials come from the .env file and the password is required
    Given the compose file docker-compose.yml
    When I read the environment of the service rabbitmq
    Then the default user is read from "RABBITMQ_USER"
    And the default password is read from "RABBITMQ_PASSWORD"
    And the password reference stops docker compose with an error when the variable is empty

  @unit @REQ-4
  Scenario: The example file holds only a placeholder password
    Given the file .env.example
    When I read the RabbitMQ keys
    Then "RABBITMQ_PASSWORD" is set to a value that starts with "CHANGE_ME_"

  @unit @REQ-5
  Scenario: No RabbitMQ password is committed
    Given the committed files of the repository
    When I search for the RabbitMQ password
    Then docker-compose.yml holds no literal RabbitMQ password
    And no other committed file holds a RabbitMQ password except the placeholder in .env.example

  @unit @REQ-6
  Scenario: The keys are documented
    Given the files README.md and SECURITY.md
    When I search for the RabbitMQ keys
    Then README.md describes the service "rabbitmq", "RABBITMQ_USER" and "RABBITMQ_PASSWORD"
    And SECURITY.md lists "RABBITMQ_USER" and "RABBITMQ_PASSWORD"

  @unit @REQ-7
  Scenario: The service has a health check without curl or wget
    Given the compose file docker-compose.yml
    When I read the health check of the service rabbitmq
    Then the service has a health check
    And the health check does not use "curl" or "wget"

  @unit @REQ-8
  Scenario: The management UI is published only on loopback
    Given the compose file docker-compose.yml
    When I read the ports of the service rabbitmq
    Then port 15672 is published on "127.0.0.1"

  @unit @REQ-9
  Scenario: The AMQP port is not published
    Given the compose file docker-compose.yml
    When I read the ports of the service rabbitmq
    Then port 5672 is not published

  @unit @REQ-10
  Scenario: The service is hardened
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I run the check "compose-hardening.sh"
    Then the check prints "PASS"
    And the service rabbitmq has a non-root user, a read-only root filesystem, no capabilities, "no-new-privileges:true", a memory limit, the restart policy "unless-stopped" and a tmpfs at "/tmp"

  @unit @REQ-13
  Scenario: The CI preparation writes a new random password for each run
    Given the file .env.example
    When I run e2e/ci-prepare.sh twice into two env files
    Then each env file has a "RABBITMQ_PASSWORD" that is not a "CHANGE_ME_" value
    And the two passwords are different

  @unit @REQ-14
  Scenario: The e2e stack waits for rabbitmq
    Given the file e2e/stack-up.sh
    When I read the list of services that the script starts and waits for
    Then the list contains the service "rabbitmq"

  @unit @REQ-15 @REQ-16
  Scenario: The e2e stack has no host port and no container name for rabbitmq
    Given the file e2e/compose.e2e.yml
    When I read the settings of the service rabbitmq
    Then the ports are reset to none
    And the container name is reset

  @unit @REQ-17 @REQ-18
  Scenario: The .NET CI workflow can pack every project under a directory
    Given the workflow .github/workflows/dotnet-ci.yml
    When I read its inputs and the steps of the job build-test
    Then it has the optional input "pack-directory" with an empty default
    And a step packs every "*.csproj" under that input only when it is set
    And the step fails when no package is produced
    And the job build-test has no "needs" and no "if"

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
