Feature: Secrets as files and one environment policy in the compose stack
  The checks e2e/checks/secrets-policy.sh and e2e/checks/secrets-policy-selftest.sh run the @unit scenarios.
  They read the repository files and need no running system.
  The check e2e/checks/secrets-stack.sh runs the @api scenarios against the running stack.

  @unit @REQ-1
  Scenario: The private key is a compose file secret
    Given the compose file docker-compose.yml
    When I read the top-level secrets
    Then the secret "jwt_private_key" has a file source
    And the file path comes from the variable "JWT_PRIVATE_KEY_FILE"

  @unit @REQ-2
  Scenario: Only autheo mounts the private key
    Given the compose file docker-compose.yml
    When I read the secrets of every service
    Then the service autheo lists the secret "jwt_private_key"
    And no other service lists the secret "jwt_private_key"

  @unit @REQ-3
  Scenario: Autheo reads the key from the mounted file
    Given the compose file docker-compose.yml
    When I read the environment of the service autheo
    Then the service autheo sets "Jwt__PrivateKeyPath" to "/run/secrets/jwt_private_key"

  @unit @REQ-4
  Scenario: No service passes the private key in the environment
    Given the compose file docker-compose.yml
    When I read the environment of every service
    Then no service sets "Jwt__PrivateKeyBase64"
    And no service sets "Jwt__PrivateKey"
    And no service sets "Jwt__Key"

  @unit @REQ-4
  Scenario Outline: The check fails when a key variable returns
    Given a copy of docker-compose.yml that sets <variable> on the service autheo
    When I run the check "secrets-policy.sh" on the copy
    Then the check prints "FAIL"
    And the check exits with a non-zero code

    Examples:
      | variable              |
      | Jwt__PrivateKeyBase64 |
      | Jwt__PrivateKey       |
      | Jwt__Key              |

  @unit @REQ-2
  Scenario: The check fails when another service mounts the key
    Given a copy of docker-compose.yml that lists the secret "jwt_private_key" on the service gateway
    When I run the check "secrets-policy.sh" on the copy
    Then the check prints "FAIL"
    And the check exits with a non-zero code

  @unit @REQ-1 @REQ-3
  Scenario: The check fails when autheo loses the secret or the path
    Given a copy of docker-compose.yml without the secret "jwt_private_key" on the service autheo
    When I run the check "secrets-policy.sh" on the copy
    Then the check prints "FAIL"
    And the check exits with a non-zero code

  @unit @REQ-5
  Scenario: The env template names the key file
    Given the file .env.example
    When I read the variable names
    Then the file has the variable "JWT_PRIVATE_KEY_FILE"
    And the file has no variable "JWT_PRIVATE_KEY_BASE64"

  @unit @REQ-8
  Scenario: Every .NET service except the gateway runs as Production
    Given the compose file docker-compose.yml
    When I read the environment of the .NET services
    Then the services tool-lib, autheo, identity, support, soup-kitchen, communities and learning each set "ASPNETCORE_ENVIRONMENT" to "Production"

  @unit @REQ-9
  Scenario: The gateway runs as Docker
    Given the compose file docker-compose.yml
    When I read the environment of the service gateway
    Then the service gateway sets "ASPNETCORE_ENVIRONMENT" to "Docker"

  @unit @REQ-10
  Scenario Outline: The check fails when the environment policy is broken
    Given a copy of docker-compose.yml where <change>
    When I run the check "secrets-policy.sh" on the copy
    Then the check prints "FAIL"
    And the check exits with a non-zero code

    Examples:
      | change                                                              |
      | the service tool-lib sets "ASPNETCORE_ENVIRONMENT" to "Development" |
      | the service tool-lib does not set "ASPNETCORE_ENVIRONMENT"          |
      | the service learning does not set "ASPNETCORE_ENVIRONMENT"          |
      | the service gateway sets "ASPNETCORE_ENVIRONMENT" to "Production"   |

  @unit @REQ-4 @REQ-10
  Scenario: The check passes on the compose files of the repository
    Given the compose file docker-compose.yml and the file .env.example
    When I run the check "secrets-policy.sh"
    Then the check prints "PASS"
    And the check exits with code 0

  @unit @REQ-11
  Scenario: The CI preparation script writes the key file
    Given a temporary folder with the file "tsqr-deploy/.env.example" and an empty folder for each service repository
    When I run "e2e/ci-prepare.sh" with the temporary folder and an env file path
    Then the env file sets "JWT_PRIVATE_KEY_FILE" to the path of an existing file
    And that file starts with "-----BEGIN PRIVATE KEY-----"
    And that file has the mode 444
    And the env file has no line that starts with "JWT_PRIVATE_KEY_BASE64="

  @unit @REQ-12
  Scenario: up.sh stops when the key file is missing
    Given a temporary folder with a copy of up.sh and a .env whose JWT_PRIVATE_KEY_FILE names a missing file
    When I run up.sh in the temporary folder
    Then up.sh prints the path of the missing file
    And up.sh exits with a non-zero code
    And docker compose is not called

  @unit @REQ-13
  Scenario: The secrets folder is ignored by git
    Given the file .gitignore
    When I read the ignored paths
    Then the file has the line "secrets/"

  @unit @REQ-14
  Scenario: The documents describe the policy
    Given the files SECURITY.md and README.md
    When I read the text of both files
    Then each file mentions "JWT_PRIVATE_KEY_FILE"
    And each file mentions "ASPNETCORE_ENVIRONMENT"
    And SECURITY.md names the database passwords and "INTERNAL_API_KEY" as secrets that are still environment variables
