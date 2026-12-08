-- Store the member access request on an existing tool-library DB.
-- Safe to run repeatedly.
\connect tsqr_tool_library

BEGIN;
ALTER TABLE Members ADD COLUMN IF NOT EXISTS AccessRequestStatus INTEGER NOT NULL DEFAULT 0;
ALTER TABLE Members ADD COLUMN IF NOT EXISTS IdentificationType INTEGER;
ALTER TABLE Members ADD COLUMN IF NOT EXISTS IdentificationReference VARCHAR(200);
ALTER TABLE Members DROP CONSTRAINT IF EXISTS CK_Members_AccessRequestStatus;
ALTER TABLE Members ADD CONSTRAINT CK_Members_AccessRequestStatus CHECK (AccessRequestStatus BETWEEN 0 AND 3);
ALTER TABLE Members DROP CONSTRAINT IF EXISTS CK_Members_IdentificationType;
ALTER TABLE Members ADD CONSTRAINT CK_Members_IdentificationType
    CHECK (IdentificationType IS NULL OR IdentificationType BETWEEN 0 AND 2);
COMMIT;
