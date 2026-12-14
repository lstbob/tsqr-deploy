Feature: Fine ledger tables and backfill of the Tool Library
  The check e2e/checks/fine-ledger.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/fine-ledger-db.sh runs the @api scenarios against the running stack.

  @unit @REQ-1 @REQ-2 @REQ-3
  Scenario: The script defines the two tables and their indexes
    Given the file infra/34-tool-library-fine-accounts.sql
    When I read the table definitions
    Then the script connects to the database tsqr_tool_library
    And the script creates FineAccounts with MemberId, CommunityId and Currency CHAR(3)
    And FineAccounts has a unique key on CommunityId and MemberId
    And the script creates FineLedgerEntries with FineAccountId, Kind, Amount, LoanId, Reason, RecordedBy and RecordedAt
    And Kind is limited to 1 to 3 and Amount must be above 0
    And the script creates a unique partial index on LoanId where Kind is 1
    And the script creates an index on FineAccountId
    And every CREATE statement uses IF NOT EXISTS

  @unit @REQ-9
  Scenario: The script only adds objects and rows
    Given the file infra/34-tool-library-fine-accounts.sql
    When I read every statement
    Then the script has no DROP TABLE, TRUNCATE or DELETE statement
    And every INSERT statement ends with ON CONFLICT DO NOTHING or names its conflict key

  @unit @REQ-7 @REQ-8
  Scenario: The grant to the service role is guarded
    Given the file infra/34-tool-library-fine-accounts.sql
    When I read the grants
    Then the script grants SELECT, INSERT, UPDATE and DELETE on both tables to tsqr_tool_lib_app
    And the script grants USAGE and SELECT on both sequences to tsqr_tool_lib_app
    And the grants run only when the role exists in pg_roles

  @unit @REQ-10
  Scenario: The script is mounted and documented
    Given the files docker-compose.yml and README.md
    When I look for infra/34-tool-library-fine-accounts.sql
    Then docker-compose.yml mounts it into /docker-entrypoint-initdb.d/
    And the README upgrade list names it after 33-soup-kitchen-volunteer-subject.sql

  @api @REQ-4
  Scenario: Each existing fine becomes one Accrued entry in EUR
    Given the stack is running
    And a loan with FineAccrued 7.77 exists in the community 1
    When I run 34-tool-library-fine-accounts.sql in the postgres container
    Then the script exits with code 0
    And the member of the loan has one FineAccounts row in the community 1 with currency EUR
    And the loan has exactly one FineLedgerEntries row with Kind 1 and Amount 7.77
    And RecordedAt of the entry equals the returned date of the loan, or the due date when the loan is not returned

  @api @REQ-5
  Scenario: A loan without a fine gets no entry
    Given the stack is running
    And a loan with FineAccrued 0 exists
    When I run 34-tool-library-fine-accounts.sql in the postgres container
    Then the loan has no FineLedgerEntries row

  @api @REQ-6
  Scenario: A second run changes nothing
    Given the stack is running
    And a loan with FineAccrued 7.77 exists
    When I run 34-tool-library-fine-accounts.sql in the postgres container
    And I count the rows of FineAccounts and FineLedgerEntries
    And I run 34-tool-library-fine-accounts.sql in the postgres container again
    Then the script exits with code 0
    And the row counts of both tables are the same as before

  @api @REQ-7
  Scenario: The tool-lib service role can use both tables
    Given the stack is running
    When the role tsqr_tool_lib_app reads, inserts, updates and deletes rows of FineAccounts and FineLedgerEntries in a transaction that rolls back
    Then every statement succeeds
    And the role can read the next value of both id sequences

  @api @REQ-8
  Scenario: The script runs on a database without the service role
    Given a PostgreSQL database that has the tool-library schema and no role tsqr_tool_lib_app
    When I run 34-tool-library-fine-accounts.sql
    Then the script exits with code 0
