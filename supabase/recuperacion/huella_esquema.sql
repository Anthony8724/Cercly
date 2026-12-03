-- Huella de esquema (sin datos) para comparar bases: funciones (md5 de la
-- definición, ACL, SECURITY DEFINER), relaciones, columnas y ACL, restricciones,
-- índices, políticas, disparadores, tipos, configuraciones de texto y extensiones.
-- Huella del esquema (sin datos), excluye catálogos.
with ns as (select oid, nspname from pg_namespace where nspname not in ('pg_catalog','information_schema','pg_toast') and nspname !~ '^pg_temp|^pg_toast_temp')
select a, b, regexp_replace(coalesce(c,''), '\s+', ' ', 'g') from (
select 'schema', nspname, coalesce(array_to_string(nspacl, ','), '') from pg_namespace n where n.oid in (select oid from ns)
union all
select 'func', n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',
  md5(pg_get_functiondef(p.oid))||'|'||coalesce(array_to_string(p.proacl, ','),'')||'|'||p.prosecdef::text
  from pg_proc p join ns n on n.oid=p.pronamespace where p.prokind in ('f','p')
  and not exists (select 1 from pg_depend d where d.objid=p.oid and d.deptype='e')
union all
select 'rel', n.nspname||'.'||c.relname, c.relkind::text||'|'||coalesce(array_to_string(c.relacl, ','),'')||'|'||c.relrowsecurity::text
  from pg_class c join ns n on n.oid=c.relnamespace where c.relkind in ('r','v','m','p','S','i')
  and not exists (select 1 from pg_depend d where d.objid=c.oid and d.deptype='e')
union all
select 'col', n.nspname||'.'||c.relname||'.'||a.attname, format_type(a.atttypid,a.atttypmod)||'|'||coalesce(array_to_string(a.attacl, ','),'')
  from pg_attribute a join pg_class c on c.oid=a.attrelid join ns n on n.oid=c.relnamespace
  where c.relkind in ('r','v','p') and a.attnum>0 and not a.attisdropped
union all
select 'con', n.nspname||'.'||c.relname||'.'||k.conname, pg_get_constraintdef(k.oid)
  from pg_constraint k join pg_class c on c.oid=k.conrelid join ns n on n.oid=c.relnamespace
union all
select 'idx', schemaname||'.'||indexname, indexdef from pg_indexes where schemaname in (select nspname from ns)
union all
select 'pol', schemaname||'.'||tablename||'.'||policyname, cmd||'|'||array_to_string(roles, ',')||'|'||coalesce(qual,'')||'|'||coalesce(with_check,'') from pg_policies
union all
select 'trg', n.nspname||'.'||c.relname||'.'||t.tgname, pg_get_triggerdef(t.oid)
  from pg_trigger t join pg_class c on c.oid=t.tgrelid join ns n on n.oid=c.relnamespace where not t.tgisinternal
union all
select 'type', n.nspname||'.'||t.typname, t.typtype::text from pg_type t join ns n on n.oid=t.typnamespace
  where t.typtype in ('c','e','d') and not exists (select 1 from pg_class c where c.oid=t.typrelid and c.relkind<>'c')
  and not exists (select 1 from pg_depend d where d.objid=t.oid and d.deptype='e')
union all
select 'ext', extname, n.nspname from pg_extension e join pg_namespace n on n.oid=e.extnamespace
union all
select 'tsc', n.nspname||'.'||c.cfgname, (select string_agg(m.maptokentype::text||':'||m.mapdict::regdictionary::text, ',' order by m.maptokentype, m.mapseqno) from pg_ts_config_map m where m.mapcfg=c.oid)
  from pg_ts_config c join pg_namespace n on n.oid=c.cfgnamespace where n.nspname <> 'pg_catalog'
union all
select 'tsd', n.nspname||'.'||d.dictname, '' from pg_ts_dict d join pg_namespace n on n.oid=d.dictnamespace where n.nspname <> 'pg_catalog'
  and not exists (select 1 from pg_depend x where x.objid=d.oid and x.deptype='e')
) x(a,b,c) order by 1,2,3;
