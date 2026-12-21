# Requirements

- REQ-1 (ubiquitous): The migration baseline shall hold the file docs/adr/0001-migration-runner.md that names DbUp as the chosen migration runner, names FluentMigrator as the rejected alternative and states the reasons.
- REQ-2 (ubiquitous): The migration baseline shall hold the folder migrations/<database> with a file baseline.txt for each of the databases tsqr_tool_library, tsqr_autheo, tsqr_support, tsqr_identity, tsqr_soup_kitchen, tsqr_communities and tsqr_learning.
- REQ-3 (ubiquitous): The migration baseline shall list in the baseline.txt of each database, one file name per line in C-locale order, exactly the infra scripts that name that database in a \connect line or a --dbname option, plus 01-create-dbs.sh.
- REQ-4 (ubiquitous): The migration baseline shall list every file in infra/ other than 99-schema-baseline.sh in at least one baseline.txt.
- REQ-5 (ubiquitous): The migration baseline shall mount infra/99-schema-baseline.sh read-only into /docker-entrypoint-initdb.d/ and the folder migrations read-only at /migrations in the postgres service of docker-compose.yml.
- REQ-6 (event): When infra/99-schema-baseline.sh runs, the migration baseline shall create the table "_SchemaVersions" with the columns schemaversionsid, scriptname (unique) and applied in each of the seven databases if the table is missing.
- REQ-7 (event): When infra/99-schema-baseline.sh runs, the migration baseline shall hold in the table "_SchemaVersions" of each database one row for each file name in the baseline.txt of that database.
- REQ-8 (event): When the stack starts on a new database volume, the migration baseline shall leave each database with the rows of its baseline.txt in "_SchemaVersions".
- REQ-9 (event): When infra/99-schema-baseline.sh runs on a database that has no table "_SchemaVersions", the migration baseline shall produce the same scriptname values as a fresh stack for that database.
- REQ-10 (event): When infra/99-schema-baseline.sh runs a second time, the migration baseline shall exit with code 0 and change no row of "_SchemaVersions", including the column applied.
- REQ-11 (state): While "_SchemaVersions" holds a row whose scriptname is not in the baseline.txt of that database, the migration baseline shall keep that row when infra/99-schema-baseline.sh runs.
- REQ-12 (unwanted): If a folder under the migrations directory names a database that does not exist, then the migration baseline shall exit with a non-zero code that names the database.
- REQ-13 (ubiquitous): The migration baseline shall make tsqr_owner the owner of "_SchemaVersions" in each database where that role exists.
- REQ-14 (ubiquitous): The migration baseline shall use in infra/99-schema-baseline.sh only CREATE statements with IF NOT EXISTS and INSERT statements with ON CONFLICT DO NOTHING, and no DROP, TRUNCATE, DELETE or UPDATE statement.
- REQ-15 (ubiquitous): The migration baseline shall document in the README upgrade section the step that runs 99-schema-baseline.sh after the retrofit scripts and a reference to the ADR.
- REQ-16 (unwanted): If a folder under the migrations directory names a database that does not exist, then the migration baseline shall write no row to any database.
- REQ-17 (ubiquitous): The migration baseline shall leave the service role of each database without any privilege on "_SchemaVersions".
