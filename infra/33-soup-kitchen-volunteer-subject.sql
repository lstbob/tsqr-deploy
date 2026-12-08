-- Store the volunteer as the signed-in user's subject on an existing soup-kitchen DB.
-- Safe to run repeatedly. Old rows keep MemberId; new sign-ups store VolunteerSubject.
\connect tsqr_soup_kitchen

BEGIN;
ALTER TABLE Volunteers ADD COLUMN IF NOT EXISTS VolunteerSubject UUID;
ALTER TABLE Volunteers ALTER COLUMN MemberId DROP NOT NULL;
ALTER TABLE Volunteers DROP CONSTRAINT IF EXISTS CK_Volunteers_Identity;
ALTER TABLE Volunteers ADD CONSTRAINT CK_Volunteers_Identity
    CHECK (MemberId IS NOT NULL OR VolunteerSubject IS NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS UX_Volunteers_EventId_VolunteerSubject
    ON Volunteers (EventId, VolunteerSubject)
    WHERE Status <> 3 AND VolunteerSubject IS NOT NULL;
COMMIT;
