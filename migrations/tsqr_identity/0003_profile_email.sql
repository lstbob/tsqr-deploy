ALTER TABLE user_profiles
    ADD COLUMN IF NOT EXISTS Email VARCHAR(200) NULL
    CONSTRAINT CK_user_profiles_Email_NotBlank CHECK (length(btrim(Email)) > 0);
ALTER TABLE user_profiles
    ADD COLUMN IF NOT EXISTS EmailVersion INTEGER NOT NULL DEFAULT 0
    CONSTRAINT CK_user_profiles_EmailVersion_NotNegative CHECK (EmailVersion >= 0);

CREATE UNIQUE INDEX IF NOT EXISTS UX_user_profiles_NormalizedEmail
    ON user_profiles (lower(btrim(Email)));
