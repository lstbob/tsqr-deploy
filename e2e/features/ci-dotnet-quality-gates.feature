Feature: Quality gates in the shared .NET CI workflow
  The checks in e2e/checks/ci-workflows.sh run these scenarios.
  They read the workflow file and run the vulnerability step with a fake dotnet command.

  @unit @REQ-1
  Scenario: The warning gate is an option that is on by default
    Given the workflow dotnet-ci.yml
    When I read the inputs of the workflow
    Then the workflow has the boolean input "warnings-as-errors" with the default true

  @unit @REQ-2
  Scenario: The vulnerability check runs between restore and build
    Given the workflow dotnet-ci.yml
    When I read the steps of the job "build-test"
    Then a step runs "dotnet list" with "package", "--vulnerable" and "--include-transitive"
    And that step comes after the restore step and before the build step
    And the job "build-test" has no condition and no dependency

  @unit @REQ-3
  Scenario: The build step turns warnings into errors
    Given the workflow dotnet-ci.yml
    When I read the build step of the job "build-test"
    Then the build step passes "-warnaserror" when the input "warnings-as-errors" is true

  @unit @REQ-4
  Scenario: A vulnerable package fails the job
    Given a fake dotnet command that reports "Microsoft.OpenApi 2.0.0" as a vulnerable package and exits with 0
    When I run the vulnerability step
    Then the step exits with a non-zero code

  @unit @REQ-5
  Scenario: A clean solution passes the check
    Given a fake dotnet command that reports no vulnerable packages and exits with 0
    When I run the vulnerability step
    Then the step exits with 0

  @unit @REQ-6
  Scenario: A failed list command fails the job
    Given a fake dotnet command that exits with 1
    When I run the vulnerability step
    Then the step exits with a non-zero code
