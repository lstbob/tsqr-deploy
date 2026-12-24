Feature: E2E job in the shared CI workflows
  The checks in e2e/checks/ci-workflows.sh run these scenarios.
  They read the workflow files and run e2e/ci-prepare.sh in a temporary folder.

  @unit @REQ-1
  Scenario: The e2e job is an option that needs the build and test job
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the inputs and the jobs of each workflow
    Then each workflow has the boolean input "e2e" with the default false
    And each workflow has the inputs "e2e-project" and "deploy-ref"
    And each workflow has a job "e2e" that needs the job "build-test"

  @unit @REQ-2
  Scenario: The e2e job starts the stack and exports the stack values
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the steps of the job "e2e" of each workflow
    Then the job "e2e" of each workflow runs "e2e/stack-up.sh"
    And the job "e2e" of each workflow writes the BISHOP_ENV lines to GITHUB_ENV

  @unit @REQ-3
  Scenario: The service under test comes from the caller and the others from develop
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the steps of the job "e2e" of each workflow and the script "e2e/ci-prepare.sh"
    Then the job "e2e" of each workflow checks out the caller repository into the service folder
    And the job "e2e" of each workflow checks out the repository "lstbob/tsqr-deploy" for the stack scripts
    And the job "e2e" of each workflow runs "e2e/ci-prepare.sh"
    And "e2e/ci-prepare.sh" clones each missing service repository from the branch "develop"

  @unit @REQ-4
  Scenario: Only the suite of the caller runs
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the test steps of the job "e2e" of each workflow
    Then the test step of the job "e2e" uses the input "e2e-project"
    And the job "e2e" does not mention "tsqr-e2e"

  @unit @REQ-5
  Scenario: The e2e job runs only on request
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the conditions of the jobs of each workflow
    Then the job "e2e" of each workflow runs only if the input "e2e" is true
    And the job "build-test" of each workflow has no condition and no dependency on "e2e"

  @unit @REQ-6
  Scenario: The stack stops after a failed test
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the last step of the job "e2e" of each workflow
    Then the last step of the job "e2e" of each workflow runs "e2e/stack-down.sh"
    And that step has the condition "always()"

  @unit @REQ-7
  Scenario: The test results and the service logs are uploaded after every run
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the upload steps of the job "e2e" of each workflow
    Then the job "e2e" of each workflow uploads the artifact "e2e-results" with the condition "always()"
    And the job "e2e" of each workflow uploads the artifact "e2e-service-logs" with the condition "always()"

  @unit @REQ-8
  Scenario: The prepared env file has no placeholder and has a private mode
    Given a temporary folder with the file "tsqr-deploy/.env.example" and an empty folder for each service repository
    When I run "e2e/ci-prepare.sh" with the temporary folder and an env file path
    Then the env file has no text "CHANGE_ME_"
    And the env file has the mode 600
    And the env file has a value for "JWT_PRIVATE_KEY_FILE", "JWT_PUBLIC_KEY_BASE64" and "INTERNAL_API_KEY"
    And the env file has a different value for "GATEWAY_SERVICE_CREDENTIAL" and "IDENTITY_SERVICE_CREDENTIAL"
