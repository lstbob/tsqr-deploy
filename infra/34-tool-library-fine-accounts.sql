-- Fine ledger tables of the Tool Library. Safe to run repeatedly.
\connect tsqr_tool_library

BEGIN;

CREATE TABLE IF NOT EXISTS FineAccounts (
    Id SERIAL PRIMARY KEY,
    MemberId INTEGER NOT NULL REFERENCES Members(Id),
    CommunityId INTEGER NOT NULL,
    Currency CHAR(3) NOT NULL,
    CONSTRAINT UQ_FineAccounts_CommunityId_MemberId UNIQUE (CommunityId, MemberId)
);

CREATE TABLE IF NOT EXISTS FineLedgerEntries (
    Id SERIAL PRIMARY KEY,
    FineAccountId INTEGER NOT NULL REFERENCES FineAccounts(Id),
    Kind INTEGER NOT NULL,
    Amount NUMERIC(10,2) NOT NULL,
    LoanId INTEGER REFERENCES Loans(Id),
    Reason VARCHAR(500),
    RecordedBy INTEGER,
    RecordedAt TIMESTAMP NOT NULL,
    CONSTRAINT CK_FineLedgerEntries_Kind CHECK (Kind BETWEEN 1 AND 3),
    CONSTRAINT CK_FineLedgerEntries_Amount CHECK (Amount > 0)
);

CREATE UNIQUE INDEX IF NOT EXISTS UX_FineLedgerEntries_AccruedLoan
    ON FineLedgerEntries (LoanId) WHERE Kind = 1;
CREATE INDEX IF NOT EXISTS IX_FineLedgerEntries_FineAccountId
    ON FineLedgerEntries (FineAccountId);

INSERT INTO FineAccounts (MemberId, CommunityId, Currency)
SELECT DISTINCT MemberId, CommunityId, 'EUR'
FROM Loans
WHERE FineAccrued > 0
ON CONFLICT (CommunityId, MemberId) DO NOTHING;

INSERT INTO FineLedgerEntries (FineAccountId, Kind, Amount, LoanId, Reason, RecordedAt)
SELECT a.Id, 1, l.FineAccrued, l.Id, 'Existing fine', COALESCE(l.ReturnedDate, l.DueDate)
FROM Loans l
JOIN FineAccounts a ON a.CommunityId = l.CommunityId AND a.MemberId = l.MemberId
WHERE l.FineAccrued > 0
ON CONFLICT DO NOTHING;

DO $grant$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tsqr_tool_lib_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON FineAccounts, FineLedgerEntries TO tsqr_tool_lib_app;
        GRANT USAGE, SELECT ON SEQUENCE FineAccounts_Id_seq, FineLedgerEntries_Id_seq TO tsqr_tool_lib_app;
    END IF;
END
$grant$;

COMMIT;
