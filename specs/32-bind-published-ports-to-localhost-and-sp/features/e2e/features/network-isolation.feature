Feature: Network isolation in the compose stack
  The checks e2e/checks/network-isolation.sh and e2e/checks/network-isolation-selftest.sh run the @unit scenarios.
  They read the compose files and need no running system.
  The check e2e/checks/network-isolation-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: The web ports are published on the loopback address only
    Given the compose files docker-compose.yml and e2e/compose.e2e.yml
    When I read the published ports of the services gateway, ui and support-ui
    Then every published port starts with "127.0.0.1:"

  @unit @REQ-2 @REQ-3 @REQ-14
  Scenario: The stack has the four networks and the data network is internal
    Given the compose file docker-compose.yml
    When I read the top-level networks
    Then the networks are "edge", "backend", "data" and "admin"
    And the network "tsqr-net" does not exist
    And the network "data" is internal
    And the networks "edge", "backend" and "admin" are not internal

  @unit @REQ-4
  Scenario: The ui service is on the edge network only
    Given the compose file docker-compose.yml
    When I read the networks of the service ui
    Then the service is on the network "edge"
    And the service is on no other network

  @unit @REQ-5 @REQ-9
  Scenario Outline: The data stores are on the data and admin networks only
    Given the compose file docker-compose.yml
    When I read the networks of the service <service>
    Then the service is on the networks "data" and "admin"
    And the service is on no other network

    Examples:
      | service  |
      | postgres |
      | rabbitmq |

  @unit @REQ-6 @REQ-8
  Scenario Outline: The web services are on the edge and backend networks and not on the data network
    Given the compose file docker-compose.yml
    When I read the networks of the service <service>
    Then the service is on the networks "edge" and "backend"
    And the service is not on the network "data"

    Examples:
      | service    |
      | gateway    |
      | support-ui |

  @unit @REQ-7
  Scenario Outline: Each domain service is on the backend and data networks only
    Given the compose file docker-compose.yml
    When I read the networks of the service <service>
    Then the service is on the networks "backend" and "data"
    And the service is on no other network

    Examples:
      | service      |
      | tool-lib     |
      | autheo       |
      | identity     |
      | support      |
      | soup-kitchen |
      | communities  |
      | learning     |

  @unit @REQ-1 @REQ-3 @REQ-4
  Scenario Outline: The network check fails when the isolation is weakened
    Given a compose file that follows the network design
    And the file has <change>
    When I run the check "network-isolation.sh" on the file
    Then the check prints "FAIL"
    And the check exits with a non-zero code

    Examples:
      | change                                      |
      | a published port without 127.0.0.1          |
      | the ui service on the backend network       |
      | the postgres service on the backend network |
      | the data network without internal           |
      | a service on no network                     |

  @unit @REQ-13
  Scenario: The documents describe the networks
    Given the files README.md and SECURITY.md
    When I read the network text
    Then the files name the networks "edge", "backend", "data" and "admin"
    And the files say that the published ports bind to "127.0.0.1"
