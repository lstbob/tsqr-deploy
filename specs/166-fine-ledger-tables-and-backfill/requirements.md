# Requirements

- REQ-1 (ubiquitous): The fine ledger init script shall create the table FineAccounts with the columns Id, MemberId, CommunityId and Currency (CHAR(3)), a foreign key from MemberId to Members(Id), and a unique key on (CommunityId, MemberId).
- REQ-2 (ubiquitous): The fine ledger init script shall create the table FineLedgerEntries with the columns Id, FineAccountId, Kind, Amount, LoanId, Reason, RecordedBy and RecordedAt, a check that Kind is 1 to 3, a check that Amount is above 0, and foreign keys to FineAccounts(Id) and Loans(Id).
- REQ-3 (ubiquitous): The fine ledger init script shall create a unique partial index on FineLedgerEntries (LoanId) where Kind = 1, and an index on FineLedgerEntries (FineAccountId).
- REQ-4 (event): When the fine ledger init script runs on a database with a loan that has FineAccrued above 0, the fine ledger init script shall add one FineAccounts row with currency EUR for the member and community of the loan, and one Accrued entry for the loan with Amount equal to FineAccrued and RecordedAt equal to COALESCE(ReturnedDate, DueDate).
- REQ-5 (unwanted): If a loan has FineAccrued equal to 0, then the fine ledger init script shall add no ledger entry for that loan.
- REQ-6 (event): When the fine ledger init script runs a second time, the fine ledger init script shall exit with code 0 and add no row to FineAccounts or FineLedgerEntries.
- REQ-7 (state): While the role tsqr_tool_lib_app exists, the fine ledger init script shall grant it SELECT, INSERT, UPDATE and DELETE on FineAccounts and FineLedgerEntries and USAGE and SELECT on their id sequences.
- REQ-8 (unwanted): If the role tsqr_tool_lib_app does not exist, then the fine ledger init script shall finish without an error.
- REQ-9 (ubiquitous): The fine ledger init script shall not drop, truncate or delete any existing object or row.
- REQ-10 (ubiquitous): The fine ledger init script shall be mounted in docker-compose.yml into /docker-entrypoint-initdb.d/ and be listed in the README upgrade steps after 33-soup-kitchen-volunteer-subject.sql.
