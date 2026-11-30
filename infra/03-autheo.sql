-- TSQR Autheo - Schema & Seed Data
\connect tsqr_autheo

CREATE TABLE IF NOT EXISTS Users (
    Id              UUID PRIMARY KEY,
    Email           VARCHAR(200) NOT NULL UNIQUE,
    PasswordHash    TEXT NOT NULL,
    FullName        VARCHAR(300) NOT NULL,
    RoleName        VARCHAR(50)  NOT NULL,
    IsActive        BOOLEAN NOT NULL DEFAULT TRUE,
    IsEmailConfirmed BOOLEAN NOT NULL DEFAULT TRUE,
    CreatedAt       TIMESTAMP NOT NULL DEFAULT now(),
    UpdatedAt       TIMESTAMP NOT NULL DEFAULT now(),
    LastLoginAt     TIMESTAMP NULL,
    CONSTRAINT CK_Users_RoleName CHECK (RoleName IN ('Regular', 'Repairman', 'LocationCoordinator', 'Admin'))
);

CREATE TABLE IF NOT EXISTS RefreshTokens (
    Id                  UUID PRIMARY KEY,
    UserId              UUID NOT NULL REFERENCES Users(Id),
    TokenHash           VARCHAR(128) NOT NULL UNIQUE,
    ExpiresAt           TIMESTAMP NOT NULL,
    CreatedAt           TIMESTAMP NOT NULL DEFAULT now(),
    CreatedByIp         VARCHAR(50),
    RevokedAt           TIMESTAMP NULL,
    RevokedByIp         VARCHAR(50) NULL,
    ReplacedByTokenHash VARCHAR(128) NULL,
    RevokedReasonIsReuse BOOLEAN NULL
);

CREATE INDEX IF NOT EXISTS IX_RefreshTokens_UserId ON RefreshTokens(UserId);
CREATE INDEX IF NOT EXISTS IX_RefreshTokens_TokenHash ON RefreshTokens(TokenHash);

-- A replacement token may have only one parent. Together with the conditional
-- parent UPDATE, this prevents concurrent refresh calls from forking a family.
CREATE UNIQUE INDEX IF NOT EXISTS UX_RefreshTokens_ReplacedByTokenHash
    ON RefreshTokens(ReplacedByTokenHash)
    WHERE ReplacedByTokenHash IS NOT NULL;

-- Keep existing databases in sync when this script is re-run manually.
ALTER TABLE RefreshTokens ADD COLUMN IF NOT EXISTS RevokedReasonIsReuse BOOLEAN NULL;

CREATE TABLE IF NOT EXISTS PasswordResetTokens (
    Id              UUID PRIMARY KEY,
    UserId          UUID NOT NULL REFERENCES Users(Id),
    TokenHash       VARCHAR(128) NOT NULL UNIQUE,
    ExpiresAt       TIMESTAMP NOT NULL,
    CreatedAt       TIMESTAMP NOT NULL DEFAULT now(),
    IsUsed          BOOLEAN NOT NULL DEFAULT FALSE,
    UsedAt          TIMESTAMP NULL
);

CREATE INDEX IF NOT EXISTS IX_PasswordResetTokens_TokenHash ON PasswordResetTokens(TokenHash);
CREATE INDEX IF NOT EXISTS IX_PasswordResetTokens_UserId ON PasswordResetTokens(UserId);
