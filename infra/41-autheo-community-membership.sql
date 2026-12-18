-- TSQR Autheo - Community membership projection. Safe to run repeatedly.
\connect tsqr_autheo

BEGIN;

CREATE TABLE IF NOT EXISTS community_memberships (
    user_id       UUID        NOT NULL,
    community_id  INTEGER     NOT NULL CHECK (community_id > 0),
    joined_at     TIMESTAMPTZ NOT NULL,
    left_at       TIMESTAMPTZ NULL,
    PRIMARY KEY (user_id, community_id)
);

CREATE INDEX IF NOT EXISTS ix_community_memberships_active
    ON community_memberships (user_id, joined_at DESC) WHERE left_at IS NULL;

CREATE TABLE IF NOT EXISTS processed_integration_events (
    event_id      UUID        NOT NULL,
    consumer      TEXT        NOT NULL,
    processed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id, consumer)
);

DO $grant$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tsqr_autheo_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON community_memberships, processed_integration_events TO tsqr_autheo_app;
    END IF;
END
$grant$;

COMMIT;
