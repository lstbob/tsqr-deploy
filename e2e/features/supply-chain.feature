Feature: Pinned images and actions, Dependabot, CodeQL and image scan
  The checks e2e/checks/supply-chain.sh and e2e/checks/supply-chain-selftest.sh run these scenarios.
  They read the compose files, the workflows and the Dependabot files, and need no running system.

  @unit @REQ-1 @REQ-8
  Scenario Outline: A compose image without a digest fails the check
    Given a compose file with the image "<image>"
    When I run the check "supply-chain.sh" on the folder
    Then the check prints "<result>"

    Examples:
      | image                                            | result |
      | postgres:16                                      | FAIL   |
      | postgres:16@sha256:abc                           | FAIL   |
      | postgres:16@sha256:<64 hexadecimal characters>   | PASS   |

  @unit @REQ-1
  Scenario: The images of the repository are pinned
    Given the file docker-compose.yml of the repository
    When I read each image line
    Then each image ends with "@sha256:" and 64 hexadecimal characters

  @unit @REQ-2 @REQ-8
  Scenario Outline: An action that is not pinned to a commit SHA fails the check
    Given a workflow with the step "uses: <reference>"
    When I run the check "supply-chain.sh" on the folder
    Then the check prints "<result>"

    Examples:
      | reference                                      | result |
      | actions/checkout@v4                            | FAIL   |
      | actions/checkout@main                          | FAIL   |
      | actions/checkout@<40 hexadecimal characters>   | PASS   |

  @unit @REQ-2
  Scenario: The actions of every workflow of the repository are pinned
    Given the workflows in .github/workflows
    When I read each "uses" value that is not a local path
    Then each value ends with "@" and 40 hexadecimal characters

  @unit @REQ-3
  Scenario: Dependabot covers the ecosystems of the repository
    Given the file .github/dependabot.yml
    When I read its update entries
    Then the file has version 2
    And the entries cover "github-actions", "docker-compose" and "nuget"
    And each entry has the target branch "develop" and a schedule interval

  @unit @REQ-3 @REQ-8
  Scenario: A Dependabot entry without the target branch develop fails the check
    Given a Dependabot file with an entry that has no target branch "develop"
    When I run the check "supply-chain.sh" on the folder
    Then the check prints "FAIL"
    And the check exits with a non-zero code

  @unit @REQ-4
  Scenario: A pull request run has the permission packages read
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the permissions of each job
    Then the top-level permissions have no "packages: write"
    And the jobs "build-test" and "e2e" have "packages: read"

  @unit @REQ-4 @REQ-8
  Scenario Outline: A write permission outside the publish job fails the check
    Given a workflow with "packages: write" in <place>
    When I run the check "supply-chain.sh" on the folder
    Then the check prints "FAIL"

    Examples:
      | place                |
      | the top-level block  |
      | the job build-test   |
      | the job e2e          |

  @unit @REQ-5
  Scenario: Only the publish job can write packages
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the job "publish-image" of each workflow
    Then the job has "packages: write"
    And the job needs "build-test"
    And the job runs only for a push to the default branch
    And no other job has "packages: write"

  @unit @REQ-6
  Scenario: The image scan fails the build on high and critical findings
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the steps of the job "build-test"
    Then a step uses the action "aquasecurity/trivy-action"
    And the step has the severity "HIGH,CRITICAL" and the exit code "1"

  @unit @REQ-6 @REQ-8
  Scenario Outline: A weak image scan fails the check
    Given a workflow where the Trivy step has <change>
    When I run the check "supply-chain.sh" on the folder
    Then the check prints "FAIL"

    Examples:
      | change                  |
      | the exit code "0"       |
      | the severity "LOW"      |
      | no Trivy step           |

  @unit @REQ-7
  Scenario: Each shared workflow runs CodeQL
    Given the workflows dotnet-ci.yml and node-ci.yml
    When I read the job "codeql" of each workflow
    Then dotnet-ci.yml analyses the language "csharp"
    And node-ci.yml analyses the language "javascript-typescript"
    And the job has "security-events: write"

  @unit @REQ-7 @REQ-8
  Scenario: A workflow without the CodeQL job fails the check
    Given a workflow without the job "codeql"
    When I run the check "supply-chain.sh" on the folder
    Then the check prints "FAIL"

  @unit @REQ-8
  Scenario: The check passes on the repository
    Given the repository tsqr-deploy
    When I run the check "supply-chain.sh"
    Then the check prints "PASS"
    And the check exits with code 0

  @unit @REQ-9
  Scenario: The Dependabot templates cover the ecosystems of .NET and Node repositories
    Given the files in templates/dependabot
    When I read their update entries
    Then dotnet.yml covers "github-actions", "docker" and "nuget"
    And node.yml covers "github-actions", "docker" and "npm"
    And each entry has the target branch "develop"
