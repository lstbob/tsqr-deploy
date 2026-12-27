@e2e
Feature: Support ticket comments and audit fields
  The check e2e/checks/migrations.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/support-ticket-schema-db.sh runs the @api scenarios against a Postgres where the migrate service has run.

  @unit @REQ-1
  Scenario: The two scripts are new, named and additive
    Given the folder migrations/tsqr_support
    When I read the scripts 0002_ticket_comments.sql and 0003_ticket_audit_fields.sql
    Then both names match NNNN_name.sql and are not listed in baseline.txt
    And every CREATE has IF NOT EXISTS and every ADD COLUMN has IF NOT EXISTS
    And neither script holds DROP, TRUNCATE or DELETE
