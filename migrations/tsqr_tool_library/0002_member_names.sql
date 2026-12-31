CREATE TABLE IF NOT EXISTS UserNames (
    UserId       UUID         PRIMARY KEY,
    FullName     VARCHAR(302) NOT NULL,
    NameVersion  INTEGER      NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS MemberNames (
    MemberId  INTEGER      PRIMARY KEY REFERENCES Members(Id),
    FullName  VARCHAR(302) NOT NULL
);

CREATE TABLE IF NOT EXISTS processed_integration_events (
    event_id      UUID        NOT NULL,
    consumer      TEXT        NOT NULL,
    processed_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id, consumer)
);

ALTER TABLE Members ALTER COLUMN FirstName SET DEFAULT '';
ALTER TABLE Members ALTER COLUMN MiddleName SET DEFAULT '';
ALTER TABLE Members ALTER COLUMN LastName SET DEFAULT '';
ALTER TABLE Members ALTER COLUMN Address SET DEFAULT '';
ALTER TABLE Members ALTER COLUMN Age SET DEFAULT 0;

CREATE OR REPLACE VIEW MemberDisplayNames (MemberId, FullName) AS
SELECT m.Id,
       COALESCE(
           NULLIF(btrim(u.FullName), ''),
           NULLIF(btrim(n.FullName), ''),
           NULLIF(btrim(concat_ws(' ', NULLIF(btrim(m.FirstName), ''), NULLIF(btrim(m.MiddleName), ''), NULLIF(btrim(m.LastName), ''))), ''),
           ''
       )::VARCHAR(302)
FROM Members m
LEFT JOIN MemberAccounts a ON a.MemberId = m.Id
LEFT JOIN UserNames u ON u.UserId = a.AuthSubject
LEFT JOIN MemberNames n ON n.MemberId = m.Id;
