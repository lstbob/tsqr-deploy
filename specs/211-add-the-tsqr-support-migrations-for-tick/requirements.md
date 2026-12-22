# Requirements

- REQ-1 (ubiquitous): The tsqr_support migrations shall include 0002_ticket_comments.sql and 0003_ticket_audit_fields.sql, each named NNNN_name.sql, idempotent, additive and free of DROP, TRUNCATE and DELETE statements.
- REQ-2 (event): When the migrate service runs 0002_ticket_comments.sql on tsqr_support, the migrate service shall create the table TicketComments with Id SERIAL primary key, TicketId INTEGER NOT NULL, AuthorMemberId UUID NOT NULL, Body VARCHAR(2000) NOT NULL and CreatedAt TIMESTAMP NOT NULL DEFAULT now().
- REQ-3 (event): When the migrate service runs 0002_ticket_comments.sql on tsqr_support, the migrate service shall make TicketComments.TicketId reference Tickets(Id) with no cascade on delete.
- REQ-4 (event): When the migrate service runs 0002_ticket_comments.sql on tsqr_support, the migrate service shall create the index IX_TicketComments_TicketId_CreatedAt on TicketComments (TicketId, CreatedAt, Id).
- REQ-5 (event): When the migrate service runs 0003_ticket_audit_fields.sql on tsqr_support, the migrate service shall add the nullable columns ResolvedBy VARCHAR(200), ClosedBy VARCHAR(200), LastModifiedAt TIMESTAMP and LastModifiedBy VARCHAR(200) to Tickets.
- REQ-6 (event): When the migrate service runs a second time on a database that already has both scripts, the migrate service shall apply 0 scripts to tsqr_support and leave every row of "_SchemaVersions" unchanged.
- REQ-7 (state): While the migrations of tsqr_support are applied, the tsqr_support_app role shall be able to select, insert, update and delete rows of TicketComments through the default privileges of infra/29-service-roles.sql.
- REQ-8 (unwanted): If a TicketComments row names a TicketId that has no row in Tickets, then the tsqr_support database shall reject the insert with a foreign key violation.
