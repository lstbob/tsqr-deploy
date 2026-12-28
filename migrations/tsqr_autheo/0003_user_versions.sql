ALTER TABLE Users
    ADD COLUMN IF NOT EXISTS EmailVersion INTEGER NOT NULL DEFAULT 0
    CONSTRAINT CK_Users_EmailVersion_NotNegative CHECK (EmailVersion >= 0);
ALTER TABLE Users
    ADD COLUMN IF NOT EXISTS NameVersion INTEGER NOT NULL DEFAULT 0
    CONSTRAINT CK_Users_NameVersion_NotNegative CHECK (NameVersion >= 0);
