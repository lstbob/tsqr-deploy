Feature: Service Dockerfiles set a non-root user
  The checks e2e/checks/dockerfile-non-root.sh and e2e/checks/dockerfile-non-root-selftest.sh run the @unit scenarios.
  They read Dockerfiles and need no running system.
  The @api scenarios run in the service repos and in the stack of tsqr-deploy.

  @unit @REQ-5
  Scenario: The Dockerfile check passes when the last stage sets a non-root user
    Given a Dockerfile with a build stage and a runtime stage
    And the runtime stage has the line "USER $APP_UID" before ENTRYPOINT
    When I run the check "dockerfile-non-root.sh" on the file
    Then the check prints "PASS"
    And the check exits with code 0

  @unit @REQ-5
  Scenario Outline: The Dockerfile check fails when the last stage can run as root
    Given a Dockerfile with a build stage and a runtime stage
    And the last stage has <change>
    When I run the check "dockerfile-non-root.sh" on the file
    Then the check prints "FAIL"
    And the check exits with a non-zero code

    Examples:
      | change                                          |
      | no USER line                                    |
      | the line "USER root"                            |
      | the line "USER 0"                               |
      | the line "USER 0:0"                             |
      | a USER line only in the build stage             |
      | a non-root USER followed by the line "USER root" |
      | a USER line only in a comment                   |

  @unit @REQ-5
  Scenario: The Dockerfile check fails when a Dockerfile is missing
    Given a path to a Dockerfile that does not exist
    When I run the check "dockerfile-non-root.sh" on the path
    Then the check prints "FAIL"
    And the check exits with a non-zero code

  @unit @REQ-5
  Scenario: The Dockerfile check passes on the service Dockerfiles
    Given the Dockerfiles of the 10 service repos next to tsqr-deploy
    When I run the check "dockerfile-non-root.sh"
    Then the check prints "PASS"
    And the check exits with code 0

  @api @REQ-1
  Scenario: Each image runs as a non-root user without the compose settings
    Given each of the 10 service images is built
    When I run "id -u" in each image with docker run and no --user option
    Then no image prints "0"

  @api @REQ-2
  Scenario: Each image starts alone without root and answers its health check
    Given each of the 10 service images is built
    When I start one image alone with docker run and no --user option
    Then the health check of the .NET images answers 200
    And GET / of the UI images answers 200

  @api @REQ-3
  Scenario: The identity image can store an avatar without a tmpfs
    Given the identity image is built
    When I start the image without root and without a tmpfs
    And I write a file to "/app/avatars"
    Then the write succeeds

  @api @REQ-4
  Scenario: The compose stack still passes the hardening checks
    Given the stack started with e2e/stack-up.sh
    When I run the checks "non-root-containers.sh" and "compose-hardening.sh"
    Then both checks print "PASS"
    And both checks exit with code 0
