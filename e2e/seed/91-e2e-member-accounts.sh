#!/bin/bash
# E2E only: Tool Library members 101-106 and 201 (community 2), sign-in accounts linked to them, and their autheo community memberships.
# Each account has the admin password of the run.
set -e

if [ -z "${TSQR_ADMIN_PASSWORD_HASH:-}" ]; then
  echo "91-e2e-member-accounts: TSQR_ADMIN_PASSWORD_HASH is not set; no member accounts are seeded."
  exit 0
fi

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname tsqr_tool_library <<'EOSQL'
INSERT INTO Members (Id, FirstName, MiddleName, LastName, Age, Address, Email, PhoneNumber, Status, IsVerified, VerifiedByAdminId, VerificationDate, MembershipType, StartDate, EndDate, CommunityId) VALUES
    (101, 'E2E', 'Repairman', 'Borrower', 30, '1 Test St', 'member101@townssquare.local', '555-0901', 1, TRUE, 1, '2025-01-01 09:00:00', 1, '2025-01-01', NULL, 1),
    (102, 'E2E', 'Repairman', 'Other', 30, '2 Test St', 'member102@townssquare.local', '555-0902', 1, TRUE, 1, '2025-01-01 09:00:00', 1, '2025-01-01', NULL, 1),
    (103, 'E2E', 'Admin', 'Staff', 30, '3 Test St', 'member103@townssquare.local', '555-0903', 1, TRUE, 1, '2025-01-01 09:00:00', 1, '2025-01-01', NULL, 1),
    (104, 'E2E', 'Regular', 'Applicant', 30, '4 Test St', 'member104@townssquare.local', '555-0904', 1, FALSE, NULL, NULL, 1, '2025-01-01', NULL, 1),
    (105, 'E2E', 'Regular', 'Pending', 30, '5 Test St', 'member105@townssquare.local', '555-0905', 1, FALSE, NULL, NULL, 1, '2025-01-01', NULL, 1),
    (106, 'E2E', 'None', 'Unverified', 30, '6 Test St', 'member106@townssquare.local', '555-0906', 1, FALSE, NULL, NULL, 1, '2025-01-01', NULL, 1),
    (201, 'E2E', 'Community2', 'Staff', 30, '201 Test St', 'community2@townssquare.local', '555-0921', 1, TRUE, 1, '2025-01-01 09:00:00', 1, '2025-01-01', NULL, 2)
ON CONFLICT (Id) DO NOTHING;

SELECT setval(pg_get_serial_sequence('members', 'id'), GREATEST((SELECT MAX(Id) FROM Members), 201));

INSERT INTO MemberAccounts (MemberId, AuthSubject) VALUES
    (101, 'e2e00000-0000-0000-0000-000000000101'),
    (102, 'e2e00000-0000-0000-0000-000000000102'),
    (103, 'e2e00000-0000-0000-0000-000000000103'),
    (104, 'e2e00000-0000-0000-0000-000000000104'),
    (105, 'e2e00000-0000-0000-0000-000000000105'),
    (201, 'e2e00000-0000-0000-0000-000000000201')
ON CONFLICT DO NOTHING;
EOSQL

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname tsqr_autheo \
  -v hash="$TSQR_ADMIN_PASSWORD_HASH" <<'EOSQL'
INSERT INTO Users (Id, Email, PasswordHash, FullName, RoleName, IsActive, IsEmailConfirmed, CreatedAt, UpdatedAt, LastLoginAt) VALUES
    ('e2e00000-0000-0000-0000-000000000101', 'member101@townssquare.local', :'hash', 'E2E Repairman Borrower', 'Repairman', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-000000000102', 'member102@townssquare.local', :'hash', 'E2E Repairman Other', 'Repairman', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-000000000103', 'member103@townssquare.local', :'hash', 'E2E Admin Staff', 'Admin', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-000000000104', 'member104@townssquare.local', :'hash', 'E2E Regular Applicant', 'Regular', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-000000000105', 'member105@townssquare.local', :'hash', 'E2E Regular Pending', 'Regular', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-0000000000ff', 'unlinked@townssquare.local', :'hash', 'E2E Unlinked Admin', 'Admin', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-000000000201', 'community2@townssquare.local', :'hash', 'E2E Community2 Staff', 'Admin', TRUE, TRUE, now(), now(), NULL),
    ('e2e00000-0000-0000-0000-0000000000fe', 'nocommunity@townssquare.local', :'hash', 'E2E No Community Admin', 'Admin', TRUE, TRUE, now(), now(), NULL)
ON CONFLICT (Email) DO NOTHING;

INSERT INTO community_memberships (user_id, community_id, joined_at) VALUES
    ('e2e00000-0000-0000-0000-000000000101', 1, now()),
    ('e2e00000-0000-0000-0000-000000000102', 1, now()),
    ('e2e00000-0000-0000-0000-000000000103', 1, now()),
    ('e2e00000-0000-0000-0000-000000000104', 1, now()),
    ('e2e00000-0000-0000-0000-000000000105', 1, now()),
    ('e2e00000-0000-0000-0000-000000000201', 2, now())
ON CONFLICT (user_id, community_id) DO NOTHING;
EOSQL
