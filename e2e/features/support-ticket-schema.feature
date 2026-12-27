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

  @api @REQ-2
  Scenario: TicketComments has the agreed columns
    Given the stack started on a new database volume
    When I read the columns of TicketComments in tsqr_support
    Then Id is an integer primary key with a sequence
    And TicketId is INTEGER NOT NULL
    And AuthorMemberId is UUID NOT NULL
    And Body is VARCHAR(2000) NOT NULL
    And CreatedAt is TIMESTAMP NOT NULL with the default now()

  @api @REQ-3
  Scenario: A comment belongs to a ticket and does not cascade
    Given the stack started on a new database volume
    When I read the foreign keys of TicketComments in tsqr_support
    Then TicketId references Tickets(Id)
    And the delete action of the key is NO ACTION

  @api @REQ-4
  Scenario: The comment list has an index for pagination
    Given the stack started on a new database volume
    When I read the indexes of TicketComments in tsqr_support
    Then IX_TicketComments_TicketId_CreatedAt exists
    And its columns are TicketId, CreatedAt and Id in that order

  @api @REQ-5
  Scenario: Tickets has the audit columns
    Given the stack started on a new database volume
    When I read the columns of Tickets in tsqr_support
    Then ResolvedBy is a nullable VARCHAR(200)
    And ClosedBy is a nullable VARCHAR(200)
    And LastModifiedAt is a nullable TIMESTAMP
    And LastModifiedBy is a nullable VARCHAR(200)

  @api @REQ-6
  Scenario: A second run applies nothing
    Given the stack started on a new database volume
    And I read every row of "_SchemaVersions" in tsqr_support
    And the rows include 0002_ticket_comments.sql and 0003_ticket_audit_fields.sql
    When I run the migrate service again
    Then it exits with code 0
    And it prints "migrate: tsqr_support: applied 0 scripts"
    And every row, including the applied time, is the same as before

  @api @REQ-7
  Scenario: The service role reads and writes comments
    Given the stack started on a new database volume
    And a ticket exists in tsqr_support
    When I connect as tsqr_support_app and insert, select, update and delete a comment in a transaction that I roll back
    Then every statement succeeds

  @api @REQ-8
  Scenario: A comment for a missing ticket is rejected
    Given the stack started on a new database volume
    When I connect as tsqr_support_app and insert a comment with a TicketId that has no ticket
    Then the insert fails with a foreign key violation
