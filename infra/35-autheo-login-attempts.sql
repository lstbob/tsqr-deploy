-- TSQR Autheo - Sign-in failure counter. Safe to run repeatedly.
\connect tsqr_autheo

BEGIN;

CREATE TABLE IF NOT EXISTS login_attempts (
    email_key    TEXT PRIMARY KEY,
    failures     INTEGER NOT NULL,
    window_start TIMESTAMPTZ NOT NULL,
    locked_until TIMESTAMPTZ NULL,
    CONSTRAINT ck_login_attempts_failures CHECK (failures >= 0)
);

DO $grant$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tsqr_autheo_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON login_attempts TO tsqr_autheo_app;
    END IF;
END
$grant$;

COMMIT;
