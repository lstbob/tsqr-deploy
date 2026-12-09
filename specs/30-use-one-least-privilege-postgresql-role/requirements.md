# Requirements

- REQ-1 (ubiquitous): The deploy stack shall give each of the seven services tool-lib, autheo, identity, support, soup-kitchen, communities and learning a connection string in .env.example with its own login role name that is not the value of POSTGRES_USER.
- REQ-2 (event): When the postgres container initialises, the deploy stack shall create one login role for each service with a password from its own environment variable.
- REQ-3 (ubiquitous): The deploy stack shall grant CONNECT on each service database only to the login role of that service and to the owner role.
- REQ-4 (ubiquitous): The deploy stack shall revoke CONNECT from PUBLIC on every service database.
- REQ-5 (event): When the soup-kitchen role connects to the database tsqr_autheo, the deploy stack shall refuse the connection with a permission error.
- REQ-6 (ubiquitous): The deploy stack shall provide a separate owner role that owns the service databases and is not used in any service connection string.
- REQ-7 (ubiquitous): The deploy stack shall give each service role SELECT, INSERT, UPDATE and DELETE on the tables and USAGE on the sequences of its own database, including tables that later init scripts create, and no right to create objects.
- REQ-8 (event): When 01-create-dbs.sh or 29-service-roles.sql runs again on a database that is set up, the deploy stack shall finish with exit code 0.
- REQ-9 (unwanted): If a role password environment variable is empty, then the deploy stack shall stop 01-create-dbs.sh with a non-zero exit code and a message that names the variable.
- REQ-10 (ubiquitous): The deploy stack shall mount infra/29-service-roles.sql into the postgres container and list it in the upgrade steps of the README.
- REQ-11 (event): When the stack has started on a new volume, the deploy stack shall report every service as healthy while each service uses its own role.
- REQ-12 (event): When 01-create-dbs.sh or 29-service-roles.sql runs again on a database that is set up, the deploy stack shall keep the existing data.
