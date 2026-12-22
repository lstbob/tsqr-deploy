CREATE TABLE IF NOT EXISTS TicketComments (
    Id              SERIAL PRIMARY KEY,
    TicketId        INTEGER NOT NULL REFERENCES Tickets(Id),
    AuthorMemberId  UUID NOT NULL,
    Body            VARCHAR(2000) NOT NULL,
    CreatedAt       TIMESTAMP NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS IX_TicketComments_TicketId_CreatedAt
    ON TicketComments (TicketId, CreatedAt, Id);
