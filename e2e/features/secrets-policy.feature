@e2e
Feature: Secrets as files and one environment policy in the compose stack
  The checks e2e/checks/secrets-policy.sh and e2e/checks/secrets-policy-selftest.sh run the @unit scenarios.
  They read the repository files and need no running system.
  The check e2e/checks/secrets-stack.sh runs the @api scenarios against the running stack.

  @api @REQ-6
  Scenario: docker inspect of autheo shows no key material
    Given the stack started with e2e/stack-up.sh
    When I run docker inspect on the autheo container
    Then the output has no text "PRIVATE KEY"
    And the output has no part of the base64 body of the private key
    And the output has no environment variable that starts with "Jwt__PrivateKeyBase64"

  @api @REQ-7
  Scenario: The non-root user of autheo can read the key file
    Given the stack started with e2e/stack-up.sh
    When I read the first line of "/run/secrets/jwt_private_key" in the autheo container
    Then the line is "-----BEGIN PRIVATE KEY-----"
    And the other service containers have no file "/run/secrets/jwt_private_key"

  @api @REQ-3
  Scenario: Autheo signs tokens with the mounted key
    Given the stack started with e2e/stack-up.sh
    When I read the health of the autheo container and call "/api/auth/health" on the gateway
    Then the autheo container is "healthy"
    And the gateway answers with the status 200

  @api @REQ-8 @REQ-9
  Scenario: Every running service has the policy environment
    Given the stack started with e2e/stack-up.sh
    When I read "ASPNETCORE_ENVIRONMENT" in every .NET service container
    Then the gateway container prints "Docker"
    And every other .NET service container prints "Production"
