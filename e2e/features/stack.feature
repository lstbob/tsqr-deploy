Feature: Stack on a new volume
  The checks in e2e/checks/fresh-volume.sh run these scenarios.

  @api @REQ-DEPLOY-1
  Scenario: The stack starts on a new volume and the admin can sign in
    Given the stack started on a new database volume
    When I send a GET request to "/api/auth/health"
    Then the response status is 200
    When the admin signs in with a POST request to "/api/auth/login"
    Then the response status is 200
    And the response JSON has "accessToken"
