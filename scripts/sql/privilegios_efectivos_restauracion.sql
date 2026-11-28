-- Stable PostgreSQL 17 catalog/effective-privilege comparison.
-- This query returns counts and fingerprints only.
WITH roles AS (
  SELECT oid, rolname
  FROM pg_roles
  WHERE rolname !~ '^cercly_restore_operator_'
), objects AS (
  SELECT 'database' kind, '' schema, '' object, oid, datdba owner, datacl acl, 'd'::"char" acl_kind,
         ARRAY['CONNECT','CREATE','TEMPORARY'] permissions
  FROM pg_database WHERE datname=current_database()
  UNION ALL
  SELECT 'schema', '', nspname, oid, nspowner, nspacl, 'n',
         ARRAY['USAGE','CREATE']
  FROM pg_namespace WHERE nspname !~ '^pg_' AND nspname<>'information_schema'
  UNION ALL
  SELECT CASE WHEN c.relkind='S' THEN 'sequence' ELSE 'relation' END, n.nspname, c.relname,
         c.oid, c.relowner, c.relacl, CASE WHEN c.relkind='S' THEN 's' ELSE 'r' END::"char",
         CASE WHEN c.relkind='S' THEN ARRAY['USAGE','SELECT','UPDATE']
              ELSE ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN'] END
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname !~ '^pg_' AND n.nspname<>'information_schema' AND c.relkind IN ('r','p','v','m','f','S')
  UNION ALL
  SELECT 'function', n.nspname, p.oid::regprocedure::text, p.oid, p.proowner, p.proacl, 'f', ARRAY['EXECUTE']
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname !~ '^pg_' AND n.nspname<>'information_schema'
), checked AS (
  SELECT o.kind,o.schema,o.object,r.rolname, a.privilege,
    CASE o.kind
    WHEN 'database' THEN has_database_privilege(r.oid,o.oid,a.privilege)
    WHEN 'schema' THEN has_schema_privilege(r.oid,o.oid,a.privilege)
    WHEN 'sequence' THEN has_sequence_privilege(r.oid,o.oid,a.privilege)
    WHEN 'relation' THEN has_table_privilege(r.oid,o.oid,a.privilege)
    WHEN 'function' THEN has_function_privilege(r.oid,o.oid,a.privilege)
    END allowed
  FROM objects o CROSS JOIN roles r
  CROSS JOIN LATERAL unnest(o.permissions) p(privilege)
  CROSS JOIN LATERAL (VALUES(p.privilege),(p.privilege||' WITH GRANT OPTION')) a(privilege)
), canonical AS (
  SELECT o.kind,o.schema,o.object,pg_get_userbyid(o.owner) owner,pg_get_userbyid(a.grantor) grantor,
         CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END grantee,
         a.privilege_type,a.is_grantable
  FROM objects o CROSS JOIN LATERAL aclexplode(coalesce(o.acl,acldefault(o.acl_kind,o.owner))) a
), fingerprints AS (
  SELECT 'effective' scope,kind,count(*) checked,md5(string_agg(to_jsonb(c)::text,E'\n' ORDER BY to_jsonb(c)::text)) fingerprint
  FROM checked c GROUP BY kind
  UNION ALL
  SELECT 'acl',kind,count(*),md5(string_agg(to_jsonb(c)::text,E'\n' ORDER BY to_jsonb(c)::text))
  FROM canonical c GROUP BY kind
  UNION ALL
  SELECT 'default_acl','creation',count(*),md5(string_agg(to_jsonb(c)::text,E'\n' ORDER BY to_jsonb(c)::text))
  FROM (
    SELECT pg_get_userbyid(d.defaclrole) owner,n.nspname,d.defaclobjtype,
           pg_get_userbyid(a.grantor) grantor,
           CASE WHEN a.grantee=0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END grantee,
           a.privilege_type,a.is_grantable
    FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace
    LEFT JOIN LATERAL aclexplode(d.defaclacl) a ON true
  ) c
)
SELECT jsonb_agg(to_jsonb(f) ORDER BY scope,kind) FROM fingerprints f;
