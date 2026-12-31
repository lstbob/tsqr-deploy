# Requirements

- REQ-1 (ubiquitous): The Tool Library migration 0002_member_names.sql shall be a new script that is not listed in baseline.txt, has every CREATE with IF NOT EXISTS or OR REPLACE and holds no DROP, TRUNCATE or DELETE.
- REQ-2 (ubiquitous): The Tool Library migration 0002_member_names.sql shall create the table UserNames with UserId UUID as primary key, FullName VARCHAR(302) NOT NULL and NameVersion INTEGER NOT NULL with the default 0.
- REQ-3 (ubiquitous): The Tool Library migration 0002_member_names.sql shall create the table MemberNames with MemberId INTEGER as primary key that references Members(Id), and FullName VARCHAR(302) NOT NULL.
- REQ-4 (ubiquitous): The Tool Library migration 0002_member_names.sql shall create the table processed_integration_events with the columns and the primary key of the same table in tsqr_identity.
- REQ-5 (state): While a member has a MemberAccounts row and UserNames holds a non-empty FullName for its AuthSubject, the Tool Library migration 0002_member_names.sql shall make MemberDisplayNames show that FullName for the member.
- REQ-6 (state): While a member has no non-empty name in UserNames and MemberNames holds a non-empty FullName for the member, the Tool Library migration 0002_member_names.sql shall make MemberDisplayNames show the MemberNames FullName for the member.
- REQ-7 (state): While a member has no non-empty name in UserNames or MemberNames, the Tool Library migration 0002_member_names.sql shall make MemberDisplayNames show the non-empty first, middle and last name of Members, joined by single spaces.
- REQ-8 (ubiquitous): The view MemberDisplayNames shall hold exactly one row for each row of Members, with a FullName that is never NULL.
- REQ-9 (event): When an insert in Members omits FirstName, MiddleName, LastName, Age and Address, the Tool Library database shall store the empty text for the three names and the address and 0 for the age.
- REQ-10 (ubiquitous): The Tool Library database shall let the role tsqr_tool_lib_app select, insert, update and delete rows in UserNames, MemberNames and processed_integration_events, and select rows from MemberDisplayNames.
- REQ-11 (event): When the migrate service runs a second time after 0002_member_names.sql, the migrate service shall apply 0 scripts to tsqr_tool_library and keep the row of 0002_member_names.sql in _SchemaVersions unchanged.
- REQ-12 (event): When the migrate service applies 0002_member_names.sql to a database that holds members, the Tool Library database shall keep every existing row of Members unchanged and add no row to UserNames, MemberNames or processed_integration_events.
