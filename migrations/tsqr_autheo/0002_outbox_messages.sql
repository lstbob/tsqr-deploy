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
