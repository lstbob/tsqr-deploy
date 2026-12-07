\connect tsqr_tool_library
REVOKE ALL ON DATABASE tsqr_tool_library FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_tool_library TO tsqr_tool_lib_app, tsqr_owner;
ALTER DATABASE tsqr_tool_library OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_tool_lib_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_tool_lib_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_tool_lib_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_tool_lib_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_tool_lib_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_tool_lib_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_tool_lib_app;

\connect tsqr_autheo
REVOKE ALL ON DATABASE tsqr_autheo FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_autheo TO tsqr_autheo_app, tsqr_owner;
ALTER DATABASE tsqr_autheo OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_autheo_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_autheo_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_autheo_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_autheo_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_autheo_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_autheo_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_autheo_app;

\connect tsqr_support
REVOKE ALL ON DATABASE tsqr_support FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_support TO tsqr_support_app, tsqr_owner;
ALTER DATABASE tsqr_support OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_support_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_support_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_support_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_support_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_support_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_support_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_support_app;

\connect tsqr_identity
REVOKE ALL ON DATABASE tsqr_identity FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_identity TO tsqr_identity_app, tsqr_owner;
ALTER DATABASE tsqr_identity OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_identity_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_identity_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_identity_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_identity_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_identity_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_identity_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_identity_app;

\connect tsqr_soup_kitchen
REVOKE ALL ON DATABASE tsqr_soup_kitchen FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_soup_kitchen TO tsqr_soup_kitchen_app, tsqr_owner;
ALTER DATABASE tsqr_soup_kitchen OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_soup_kitchen_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_soup_kitchen_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_soup_kitchen_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_soup_kitchen_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_soup_kitchen_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_soup_kitchen_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_soup_kitchen_app;

\connect tsqr_communities
REVOKE ALL ON DATABASE tsqr_communities FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_communities TO tsqr_communities_app, tsqr_owner;
ALTER DATABASE tsqr_communities OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_communities_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_communities_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_communities_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_communities_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_communities_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_communities_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_communities_app;

\connect tsqr_learning
REVOKE ALL ON DATABASE tsqr_learning FROM PUBLIC;
GRANT CONNECT ON DATABASE tsqr_learning TO tsqr_learning_app, tsqr_owner;
ALTER DATABASE tsqr_learning OWNER TO tsqr_owner;
DO $own$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname, c.relkind FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
           WHERE n.nspname = 'public' AND pg_get_userbyid(c.relowner) <> 'tsqr_owner'
             AND (c.relkind IN ('r','p') OR (c.relkind = 'S' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = c.oid AND d.deptype IN ('a','i'))))
  LOOP
    EXECUTE format('ALTER %s public.%I OWNER TO tsqr_owner', CASE WHEN r.relkind = 'S' THEN 'SEQUENCE' ELSE 'TABLE' END, r.relname);
  END LOOP;
END
$own$;
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO tsqr_learning_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tsqr_learning_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tsqr_learning_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_learning_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_learning_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO tsqr_learning_app;
ALTER DEFAULT PRIVILEGES FOR ROLE tsqr_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO tsqr_learning_app;
