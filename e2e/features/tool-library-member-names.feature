@e2e
Feature: Member names in the Tool Library database
  The check e2e/checks/migrations.sh runs the @unit scenarios. It reads the repository files and needs no running system.
  The check e2e/checks/member-names-db.sh runs the @api scenarios against a Postgres where the migrate service has run.

  @api @REQ-2
  Scenario: UserNames has the agreed columns
    Given the stack started on a new database volume
    When I read the columns of UserNames in tsqr_tool_library
    Then UserId is UUID and the primary key
    And FullName is VARCHAR(302) NOT NULL
    And NameVersion is INTEGER NOT NULL with the default 0

  @api @REQ-3
  Scenario: MemberNames belongs to a member
    Given the stack started on a new database volume
    When I read the columns and the foreign keys of MemberNames in tsqr_tool_library
    Then MemberId is INTEGER and the primary key
    And MemberId references Members(Id)
    And FullName is VARCHAR(302) NOT NULL

  @api @REQ-4
  Scenario: The inbox table is the same as in identity
    Given the stack started on a new database volume
    When I read the columns of processed_integration_events in tsqr_tool_library and in tsqr_identity
    Then both tables have the same column names, types, nullability and defaults
    And both tables have the primary key (event_id, consumer)

  @api @REQ-5
  Scenario: The name from identity wins for a member with an account
    Given the stack started on a new database volume
    And a member with the legacy name "Ann Lee" and the staff name "Anna L"
    And the member is linked to an account whose UserNames FullName is "Anna Lee-Smith"
    When I read MemberDisplayNames for the member
    Then the FullName is "Anna Lee-Smith"

  @api @REQ-6
  Scenario: The staff name is used when identity sent no name
    Given the stack started on a new database volume
    And a member with the legacy name "Ann Lee" and the staff name "Anna L"
    And the member has no row in UserNames
    When I read MemberDisplayNames for the member
    Then the FullName is "Anna L"

  @api @REQ-6
  Scenario: An empty name is not a name
    Given the stack started on a new database volume
    And a member with the legacy name "Ann Lee" and the staff name "Anna L"
    And the member is linked to an account whose UserNames FullName is empty or only spaces
    When I read MemberDisplayNames for the member
    Then the FullName is "Anna L"

  @api @REQ-7
  Scenario: The legacy name is the last source
    Given the stack started on a new database volume
    And a member with FirstName "Ann", an empty MiddleName and LastName "Lee"
    And the member has no row in UserNames and no row in MemberNames
    When I read MemberDisplayNames for the member
    Then the FullName is "Ann Lee"

  @api @REQ-7
  Scenario: An existing member has the same name as in Members
    Given the stack started on a new database volume
    And the members that the e2e seed created
    When I read MemberDisplayNames for each of them
    Then each FullName equals FirstName, MiddleName and LastName of Members, with the empty parts skipped and single spaces between the parts

  @api @REQ-8
  Scenario: The view has one row for each member
    Given the stack started on a new database volume
    And a member with an account, a UserNames row and a MemberNames row
    And a member with no account and no name rows
    When I read MemberDisplayNames
    Then it has exactly one row for each row of Members
    And no FullName is NULL

  @api @REQ-9
  Scenario: A member can be inserted without name, age and address
    Given the stack started on a new database volume
    When the role tsqr_tool_lib_app inserts a Members row with only Email, PhoneNumber, Status, IsVerified and CommunityId
    Then the insert succeeds
    And FirstName, MiddleName, LastName and Address are the empty text
    And Age is 0

  @api @REQ-10
  Scenario: The service role reads and writes the new tables and reads the view
    Given the stack started on a new database volume
    When the role tsqr_tool_lib_app selects, inserts, updates and deletes rows of UserNames, MemberNames and processed_integration_events in a transaction that rolls back
    And the role selects from MemberDisplayNames
    Then every statement succeeds

  @api @REQ-11
  Scenario: A second run applies nothing
    Given the stack started on a new database volume
    And I read the row of 0002_member_names.sql in "_SchemaVersions" of tsqr_tool_library
    When I run the migrate service again
    Then it exits with code 0
    And it prints "migrate: tsqr_tool_library: applied 0 scripts"
    And the row of 0002_member_names.sql is the same as before

  @api @REQ-12
  Scenario: The script changes no existing data
    Given a database where the legacy scripts ran and the members of the e2e seed exist
    And I read every row of Members
    When the migrate service applies 0002_member_names.sql
    Then every row of Members is the same as before
    And UserNames, MemberNames and processed_integration_events hold no row
