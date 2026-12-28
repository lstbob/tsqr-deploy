ALTER TABLE pending_email_changes
    ADD COLUMN IF NOT EXISTS PreviousEmail VARCHAR(200) NULL
    CONSTRAINT CK_pending_email_changes_PreviousEmail_NotBlank CHECK (length(btrim(PreviousEmail)) > 0);
ALTER TABLE user_profiles
    ADD COLUMN IF NOT EXISTS NameVersion INTEGER NOT NULL DEFAULT 0
    CONSTRAINT CK_user_profiles_NameVersion_NotNegative CHECK (NameVersion >= 0);
