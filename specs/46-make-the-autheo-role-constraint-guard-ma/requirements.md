# Requirements

- REQ-1 (event): When the PostgreSQL init runs the autheo schema hardening script on a database that already has the constraint ck_users_rolename, the autheo schema hardening script shall skip the ADD CONSTRAINT statement.
- REQ-2 (event): When the PostgreSQL init runs the autheo schema hardening script on a database that lacks the constraint ck_users_rolename, the autheo schema hardening script shall add the constraint to the Users table.
- REQ-3 (event): When the autheo schema hardening script runs a second time on the same database, the autheo schema hardening script shall finish with no error.
