@e2e
Feature: Member names in the Tool Library database
  The check e2e/checks/migrations.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/member-names-db.sh runs the @api scenarios against a Postgres where the migrate service has run.

  @unit @REQ-1
  Scenario: The script is new, named and additive
    Given the folder migrations/tsqr_tool_library
    When I read the script 0002_member_names.sql
    Then its name matches NNNN_name.sql and is not listed in baseline.txt
    And every CREATE has IF NOT EXISTS or OR REPLACE
    And the script holds no DROP, TRUNCATE or DELETE
