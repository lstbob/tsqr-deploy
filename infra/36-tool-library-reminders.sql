-- Reminder records of the Tool Library. Safe to run repeatedly.
\connect tsqr_tool_library

ALTER TABLE Reservations ADD COLUMN IF NOT EXISTS PickupReminderSentAt TIMESTAMP NULL;
ALTER TABLE Loans ADD COLUMN IF NOT EXISTS ReturnReminderSentAt TIMESTAMP NULL;
