-- E2E only: link the seeded admin to member 1 so that its token has a community_id.
\connect tsqr_tool_library

INSERT INTO MemberAccounts (MemberId, AuthSubject)
VALUES (1, '11111111-1111-1111-1111-111111111111')
ON CONFLICT DO NOTHING;

\connect tsqr_autheo

INSERT INTO community_memberships (user_id, community_id, joined_at)
VALUES ('11111111-1111-1111-1111-111111111111', 1, now())
ON CONFLICT (user_id, community_id) DO NOTHING;
