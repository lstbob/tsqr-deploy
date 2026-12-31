CREATE TABLE IF NOT EXISTS CommunityMemberships (
    Id           SERIAL PRIMARY KEY,
    UserId       UUID NOT NULL,
    CommunityId  INTEGER NOT NULL REFERENCES Communities(Id),
    JoinedAt     TIMESTAMPTZ NOT NULL,
    ActivatedAt  TIMESTAMPTZ NOT NULL,
    LeftAt       TIMESTAMPTZ NULL,
    CONSTRAINT UQ_CommunityMemberships_UserId_CommunityId UNIQUE (UserId, CommunityId)
);

CREATE INDEX IF NOT EXISTS IX_CommunityMemberships_UserId_ActivatedAt_Active
    ON CommunityMemberships (UserId, ActivatedAt DESC) WHERE LeftAt IS NULL;

CREATE TABLE IF NOT EXISTS OutboxMessages (
    EventId         UUID PRIMARY KEY,
    EventType       VARCHAR(500) NOT NULL,
    Payload         TEXT NOT NULL,
    OccurredOn      TIMESTAMPTZ NOT NULL,
    ProcessedOn     TIMESTAMPTZ NULL,
    Attempts        INTEGER NOT NULL DEFAULT 0,
    LastError       TEXT NULL,
    NextAttemptOn   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS IX_OutboxMessages_Pending
    ON OutboxMessages (NextAttemptOn)
    WHERE ProcessedOn IS NULL;
