@e2e
Feature: Service health
  The gateway routes the health check to this service.

  @api @REQ-SMOKE-1
  Scenario: The service is healthy
    When I send a GET request to "__HEALTH_PATH__"
    Then the response status is 200
