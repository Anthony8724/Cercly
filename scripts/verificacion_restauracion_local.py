"""Reglas de verificación de una restauración local aislada de Staging.

Herramienta de verificación: funciones puras y SQL de solo lectura (las
pruebas de comportamiento se ejecutan con savepoints y terminan en rollback).
No cambian la app, ni las migraciones, ni ningún entorno remoto.
"""

import json
import re

from comparar_esquemas_respaldo import literal

# Lote cerrado de diez migraciones autorizadas condicionalmente para Staging.
STAGING_103_ALLOWED = (
    '20261119231916', '20261120034446', '20261125180000', '20261125213337',
    '20261125213338', '20261125215900', '20261126001850', '20261126005705',
    '20261126024942', '20261128145952',
)
STAGING_103_PLAN_BASE = 'f0ee9ad36085053b79373c7e9cdf6dfacbb22288'
STAGING_103_PLAN_MARKER = 'CERCly_51_PASS'
APP_ROLES = ('anon', 'authenticated')


# ---------------------------------------------------------------- secuencias
def _is_int(value):
    return type(value) is int


def compare_sequences(source_sequences, restored_sequences, source_state, read_state):
    """read_state(schema, name) devuelve la lista de filas de wrapped().

    Exige exactamente una fila, last_value entero e is_called booleano.
    Devuelve la lista de fallos; vacía significa equivalente.
    """
    key = lambda row: (row['schemaname'], row['sequencename'])
    src = [key(x) for x in source_sequences]
    dst = [key(x) for x in restored_sequences]
    failures = []
    if len(set(src)) != len(src) or len(set(dst)) != len(dst):
        failures.append({'reason': 'DUPLICATE_SEQUENCE'})
    names = {s + '.' + n for s, n in src}
    for k in sorted(set(src) - set(dst)):
        failures.append({'sequence': '.'.join(k), 'reason': 'MISSING_IN_RESTORED'})
    for k in sorted(set(dst) - set(src)):
        failures.append({'sequence': '.'.join(k), 'reason': 'EXTRA_IN_RESTORED'})
    for k in sorted(set(source_state) - names):
        failures.append({'sequence': k, 'reason': 'ARCHIVED_STATE_WITHOUT_SEQUENCE'})
    for k in sorted(names - set(source_state)):
        failures.append({'sequence': k, 'reason': 'ARCHIVED_STATE_MISSING'})
    for s, n in sorted(set(src) & set(dst)):
        label = s + '.' + n
        expected = source_state.get(label)
        if expected is None:
            continue
        if not (isinstance(expected, dict) and set(expected) == {'last_value', 'is_called'}
                and _is_int(expected['last_value']) and type(expected['is_called']) is bool):
            failures.append({'sequence': label, 'reason': 'ARCHIVED_STATE_SHAPE'})
            continue
        rows = read_state(s, n)
        if not isinstance(rows, list) or len(rows) != 1:
            failures.append({'sequence': label, 'reason': 'ROW_COUNT_NOT_ONE',
                             'rows': len(rows) if isinstance(rows, list) else None})
            continue
        row = rows[0]
        if not (isinstance(row, dict) and set(row) == {'last_value', 'is_called'}
                and _is_int(row['last_value']) and type(row['is_called']) is bool):
            failures.append({'sequence': label, 'reason': 'RESTORED_STATE_SHAPE'})
            continue
        if row['last_value'] != expected['last_value']:
            failures.append({'sequence': label, 'reason': 'LAST_VALUE_DIFFERS'})
        if row['is_called'] != expected['is_called']:
            failures.append({'sequence': label, 'reason': 'IS_CALLED_DIFFERS'})
    return failures


def sequence_state_sql(schema, name):
    ident = lambda s: '"' + s.replace('"', '""') + '"'
    return ("select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from "
            f"(select last_value,is_called from {ident(schema)}.{ident(name)}) x;")


# ----------------------------------------------------------- plan y ensayo
def build_staging_103_plan(prior, allowed, read_migration):
    """Reconstrucción exacta del plan de una transacción.

    read_migration(version) -> (nombre, contenido original en el commit base).
    """
    if len(set(prior) | set(allowed)) != len(prior) + len(allowed) \
            or sorted(list(prior) + list(allowed)) != list(prior) + list(allowed):
        raise ValueError('PLAN_VERSIONS_NOT_ORDERED_OR_OVERLAPPING')
    quoted = lambda v: "'" + v.replace("'", "''") + "'"
    expected = lambda vs: 'array[' + ','.join(map(quoted, vs)) + ']::text[]'
    before = f"""-- Cercly Staging 1.0.3 lista cerrada
begin;
set local role postgres;
set local lock_timeout='5s';
set local statement_timeout='60s';
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guard$
begin
 if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
       is distinct from {expected(prior)} then
   raise exception 'unexpected initial migration history';
 end if;
end;
$guard$;
"""
    after = f"""
do $guard$
begin
 if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
      is distinct from {expected(list(prior) + list(allowed))} then
   raise exception 'unexpected final migration history';
 end if;
 if public.cercly_actualizacion_103() is distinct from
     '{{"comercial":false,"radar":false,"geofencing":false,"fcm":false}}'::jsonb then
   raise exception 'unexpected release gates';
 end if;
 if has_function_privilege('anon','public.admin_usuarios_activos_detalle(integer,integer,integer)','EXECUTE')
 or not has_function_privilege('authenticated','public.admin_usuarios_activos_detalle(integer,integer,integer)','EXECUTE')
 or has_schema_privilege('authenticated','cercly_comercial_privado','USAGE')
 or to_regnamespace('cercly_difusion_privado') is not null then
   raise exception 'unexpected privileges or sponsored notification schema';
 end if;
end;
$guard$;
commit;
select '{STAGING_103_PLAN_MARKER}';
"""
    units = []
    for version in allowed:
        name, original = read_migration(version)
        if (len(re.findall(r'^begin;\s*$', original, re.M | re.I)) != 1
                or len(re.findall(r'^commit;\s*$', original, re.M | re.I)) != 1
                or not re.search(r'^commit;\s*\Z', original, re.M | re.I)
                or re.search(r'^\\', original, re.M)):
            raise ValueError('MIGRATION_SHAPE_NOT_REVIEWED')
        body = re.sub(r'^(?:begin|commit);[^\S\n]*$', '', original, flags=re.M | re.I)
        marker = '$cercly_history_' + version + '$'
        if marker in original:
            raise ValueError('MIGRATION_CONTAINS_HISTORY_MARKER')
        units.append(body + '\ninsert into supabase_migrations.schema_migrations(version,name,statements) values ('
                     + quoted(version) + ',' + quoted(name) + ',array[' + marker + original + marker + ']);\n')
    return before + ''.join(units) + after


def verify_rehearsal_output(output, marker=STAGING_103_PLAN_MARKER):
    lines = [line for line in output.splitlines() if line.strip()]
    return bool(lines) and lines[-1] == marker and output.count(marker) == 1


def verify_migration_history(source_versions, after_versions, allowed):
    source_versions, after_versions = list(source_versions), list(after_versions)
    return (not set(source_versions) & set(allowed)
            and len(set(allowed)) == len(allowed)
            and after_versions == sorted(set(source_versions) | set(allowed))
            and len(after_versions) == len(source_versions) + len(allowed))


def verify_recorded_statements(recorded, read_migration, allowed):
    """recorded: filas {version,name,statements} de las versiones nuevas."""
    by_version = {row['version']: row for row in recorded}
    if sorted(by_version) != sorted(allowed) or len(recorded) != len(allowed):
        return False
    for version in allowed:
        name, original = read_migration(version)
        row = by_version[version]
        if row['name'] != name or row['statements'] != [original]:
            return False
    return True


# --------------------------------------------------------------------- RLS
EXPOSURE_SQL = """select coalesce(jsonb_agg(to_jsonb(x) order by x.schema,x.name),'[]'::jsonb) from (
 select n.nspname schema,c.relname name,c.relkind::text relkind,pg_catalog.pg_get_userbyid(c.relowner) owner,c.relrowsecurity rls,c.relforcerowsecurity force_rls,
  exists(select 1 from pg_catalog.pg_depend d where d.classid='pg_catalog.pg_class'::regclass and d.objid=c.oid and d.deptype='e') extension_member,
  coalesce((select lower(o.option_value) from pg_catalog.pg_options_to_table(c.reloptions) o where o.option_name='security_invoker'),'false') security_invoker,
  (select count(*) from pg_catalog.pg_policy p where p.polrelid=c.oid) policies,
  (select jsonb_object_agg(r.rolname,jsonb_build_object(
     'usage',has_schema_privilege(r.oid,n.oid,'USAGE'),
     'select',has_any_column_privilege(r.oid,c.oid,'SELECT'),
     'insert',has_any_column_privilege(r.oid,c.oid,'INSERT'),
     'update',has_any_column_privilege(r.oid,c.oid,'UPDATE'),
     'delete',c.relkind in ('r','p','v') and has_table_privilege(r.oid,c.oid,'DELETE'),
     'truncate',c.relkind in ('r','p') and has_table_privilege(r.oid,c.oid,'TRUNCATE')))
   from pg_catalog.pg_roles r where r.rolname in ('anon','authenticated','service_role')) roles
 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
 where n.nspname !~ '^pg_' and n.nspname<>'information_schema' and c.relkind in ('r','p','v','m')) x;"""


def evaluate_exposure(rows):
    """Invariantes de exposición para anon y authenticated."""
    failures, notes = [], {'extension_tables_readable': [], 'tables_exposed': 0}
    for row in rows:
        label = row['schema'] + '.' + row['name']
        exposed = {role: p for role, p in (row['roles'] or {}).items()
                   if role in APP_ROLES and p['usage'] and any(p[k] for k in ('select', 'insert', 'update', 'delete', 'truncate'))}
        if not exposed:
            continue
        writes = {role: [k for k in ('insert', 'update', 'delete', 'truncate') if p[k]] for role, p in exposed.items()}
        if row['relkind'] in ('r', 'p'):
            notes['tables_exposed'] += 1
            if row['extension_member']:
                if any(writes.values()):
                    failures.append({'object': label, 'reason': 'EXTENSION_TABLE_WRITABLE_BY_APP_ROLE', 'writes': writes})
                else:
                    notes['extension_tables_readable'].append(label)
            elif not row['rls']:
                failures.append({'object': label, 'reason': 'EXPOSED_TABLE_WITHOUT_RLS', 'roles': sorted(exposed)})
            for role, actions in writes.items():
                if 'truncate' in actions:
                    failures.append({'object': label, 'reason': 'TRUNCATE_BYPASSES_RLS', 'role': role})
        elif not row['extension_member'] and row['security_invoker'] not in ('true', 'on', '1'):
            failures.append({'object': label, 'reason': 'EXPOSED_VIEW_WITHOUT_SECURITY_INVOKER', 'roles': sorted(exposed)})
    return failures, notes


TARGETS_SQL = """select coalesce(jsonb_agg(to_jsonb(x) order by x.schema,x.name),'[]'::jsonb) from (
 select n.nspname schema,c.relname name,c.relkind::text relkind,
  (select a.attname from pg_catalog.pg_attribute a where a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
     and a.attgenerated='' and a.attidentity<>'a' and has_column_privilege({role},c.oid,a.attnum,'UPDATE')
   order by a.attnum limit 1) col,
  (select a.attname from pg_catalog.pg_attribute a where a.attrelid=c.oid and a.attnum>0 and not a.attisdropped
     and a.attgenerated='' and a.attidentity='' and (a.atthasdef or not a.attnotnull) and has_column_privilege({role},c.oid,a.attnum,'UPDATE')
   order by a.atthasdef desc,a.attnum limit 1) blind_col
 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
 where n.nspname !~ '^pg_' and n.nspname<>'information_schema' and c.relkind in ('r','p','v','m')) x;"""


def targets_sql(role):
    if role not in APP_ROLES:
        raise ValueError('UNSUPPORTED_PROBE_ROLE')
    return TARGETS_SQL.format(role=literal(role))


def probe_sql(role, claims_sql, targets):
    """Prueba real de SELECT/UPDATE/DELETE como `role` con claims JWT.

    UPDATE se prueba dos veces: `set c=c` lee la columna (aplica también las
    políticas SELECT) y `set c=default` es a ciegas (solo políticas UPDATE).
    DELETE sin WHERE también es a ciegas. Un error de restricción en la
    variante a ciegas queda como resultado `error:` y se informa en el resumen.

    Cada sentencia corre en su propio subbloque que SIEMPRE se deshace
    (incluso si tiene éxito), y la transacción entera termina en rollback.
    claims_sql es una expresión SQL que devuelve el JSON de claims como texto.
    """
    if role not in APP_ROLES:
        raise ValueError('UNSUPPORTED_PROBE_ROLE')
    role_lit = literal(role)
    actions = []
    for verb, stmt in (('select', "format('select count(*) from %I.%I',t.schema,t.name)"),
                       ('update', "format('update %I.%I set %I=%I',t.schema,t.name,t.col,t.col)"),
                       ('update_blind', "format('update %I.%I set %I=default',t.schema,t.name,t.blind_col)"),
                       ('delete', "format('delete from %I.%I',t.schema,t.name)")):
        get = 'execute ' + stmt + ' into n;' if verb == 'select' else 'execute ' + stmt + '; get diagnostics n=row_count;'
        cond = {'select': 'true', 'update': "t.relkind in ('r','p') and t.col is not null",
                'update_blind': "t.relkind in ('r','p') and t.blind_col is not null",
                'delete': "t.relkind in ('r','p')"}[verb]
        actions.append(f"""
  if {cond} then
   begin
    perform set_config('role',{role_lit},true);
    {get}
    raise exception using errcode='CP001',message=n::text;
   exception
    when sqlstate 'CP001' then insert into pg_temp.cercly_probe values (t.schema,t.name,'{verb}','rows:'||sqlerrm);
    when insufficient_privilege then insert into pg_temp.cercly_probe values (t.schema,t.name,'{verb}','denied');
    when others then insert into pg_temp.cercly_probe values (t.schema,t.name,'{verb}','error:'||sqlstate);
   end;
  elsif '{verb}' in ('update','update_blind') and t.relkind in ('r','p') then
   insert into pg_temp.cercly_probe values (t.schema,t.name,'{verb}','no_column_privilege');
  end if;""")
    return f"""begin;
set local statement_timeout='150s';
create temp table cercly_probe(schema text,name text,action text,result text) on commit drop;
select set_config('request.jwt.claims',({claims_sql}),true),
       set_config('request.jwt.claim.sub',coalesce((({claims_sql})::jsonb->>'sub'),''),true),
       set_config('request.jwt.claim.role',{role_lit},true) \\gset cercly_
do $probe$
declare t record; n bigint;
begin
 for t in select * from jsonb_to_recordset({literal(json.dumps(targets))}::jsonb) as x(schema text,name text,relkind text,col text,blind_col text) loop
{''.join(actions)}
 end loop;
end
$probe$;
select coalesce(jsonb_agg(to_jsonb(p) order by p.schema,p.name,p.action),'[]'::jsonb) from pg_temp.cercly_probe p;
rollback;"""


def _rows(result):
    return int(result[5:]) if result.startswith('rows:') else None


def evaluate_probes(probes, exposure_rows, targets):
    """probes: {'anon': [...], 'stranger': [...], 'owner': [...]}."""
    failures = []
    usage = {(r['schema'], r['name']): {role: p['usage'] for role, p in (r['roles'] or {}).items()}
             for r in exposure_rows}
    expected_actions = {}
    for t in targets:
        acts = {'select'}
        if t['relkind'] in ('r', 'p'):
            acts |= {'update', 'update_blind', 'delete'}
        expected_actions[(t['schema'], t['name'])] = acts
    for principal, rows in probes.items():
        seen = {}
        for row in rows:
            seen.setdefault((row['schema'], row['name']), set()).add(row['action'])
        if seen != expected_actions:
            failures.append({'principal': principal, 'reason': 'PROBE_INCOMPLETE'})
    for principal, role in (('anon', 'anon'), ('stranger', 'authenticated')):
        for row in probes.get(principal, []):
            n = _rows(row['result'])
            key = (row['schema'], row['name'])
            if row['action'] in ('update', 'update_blind', 'delete') and n is not None and n > 0:
                failures.append({'principal': principal, 'object': '.'.join(key), 'action': row['action'],
                                 'reason': 'WRITE_ON_EXISTING_ROWS_ALLOWED', 'rows': n})
            if row['action'] == 'select' and not usage.get(key, {}).get(role, False) and row['result'] != 'denied':
                failures.append({'principal': principal, 'object': '.'.join(key),
                                 'reason': 'READ_WITHOUT_SCHEMA_USAGE_NOT_DENIED', 'result': row['result']})
    if not any(row['action'] == 'update' and (_rows(row['result']) or 0) > 0 for row in probes.get('owner', [])):
        failures.append({'principal': 'owner', 'reason': 'POSITIVE_CONTROL_VACUOUS'})
    return failures


def compare_visibility(before, after, exposure_before=None, exposure_after=None):
    """Las tablas preexistentes no pueden volverse más visibles para anon ni para el ajeno.

    Vistas miembro de una extensión (contenido = estado del servidor): se compara
    legibilidad, no filas, y su exposición debe ser idéntica antes y después."""
    failures = []
    ext_views = set()
    if exposure_before is not None and exposure_after is not None:
        eb = {(r['schema'], r['name']): r for r in exposure_before}
        ea = {(r['schema'], r['name']): r for r in exposure_after}
        for key, row in eb.items():
            if row['relkind'] in ('v', 'm') and row['extension_member']:
                if ea.get(key) != row:
                    failures.append({'object': '.'.join(key), 'reason': 'EXTENSION_VIEW_EXPOSURE_CHANGED'})
                else:
                    ext_views.add(key)
    for principal in ('anon', 'stranger'):
        b = {(r['schema'], r['name']): r['result'] for r in before[principal] if r['action'] == 'select'}
        a = {(r['schema'], r['name']): r['result'] for r in after[principal] if r['action'] == 'select'}
        for key in sorted(set(b) & set(a)):
            nb, na = _rows(b[key]), _rows(a[key])
            if nb is None and na is not None and na > 0:
                failures.append({'principal': principal, 'object': '.'.join(key), 'reason': 'NEWLY_READABLE'})
            elif nb is not None and na is not None and na > nb and key not in ext_views:
                failures.append({'principal': principal, 'object': '.'.join(key), 'reason': 'MORE_ROWS_VISIBLE'})
        for key in sorted(set(a) - set(b)):
            na = _rows(a[key])
            if na is not None and na > 0:
                failures.append({'principal': principal, 'object': '.'.join(key), 'reason': 'NEW_OBJECT_ROWS_VISIBLE'})
    return failures


def summarize_probes(probes):
    out = {}
    for principal, rows in probes.items():
        counts = {}
        for row in rows:
            kind = 'rows>0' if (_rows(row['result']) or 0) > 0 else row['result'].split(':')[0]
            counts.setdefault(row['action'], {}).setdefault(kind, 0)
            counts[row['action']][kind] += 1
        out[principal] = counts
    return out


# --------------------------------------------------------------------- TAP
def check_tap(output):
    plans = re.findall(r'^1\.\.(\d+)$', output, re.M)
    numbers = re.findall(r'^ok (\d+)\b', output, re.M)
    expected = int(plans[0]) if len(plans) == 1 else -1
    if (expected < 1 or re.search(r'^(not ok|Bail out!|# Looks like)', output, re.M)
            or numbers != [str(i) for i in range(1, expected + 1)]):
        return None
    return expected


ALL_DATA_FINGERPRINT_SQL = """create or replace function pg_temp.cercly_all_fingerprints() returns jsonb language plpgsql as $$
declare t record; h text; result jsonb := '{}'::jsonb;
begin
 for t in select n.nspname s,c.relname r from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
   where c.relkind in ('r','p') and n.nspname !~ '^pg_' and n.nspname<>'information_schema' order by 1,2 loop
  execute format('select md5(coalesce(string_agg(j::text,chr(10) order by j::text),'''')) from (select to_jsonb(x) j from %I.%I x) y',t.s,t.r) into h;
  result := result || jsonb_build_object(t.s||'.'||t.r,h);
 end loop;
 return result;
end $$;
select pg_temp.cercly_all_fingerprints();"""


# ------------------------------------------------- formato de la CLI (statements)
def split_cli_statements(text):
    """Divide SQL como lo registra la CLI de Supabase en schema_migrations.statements:
    en ';' de nivel superior (fuera de comillas, dollar-quotes y comentarios),
    sin ';' final, sin espacios extremos, conservando comentarios previos."""
    out, buf, i, n = [], [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '-' and text.startswith('--', i):
            j = text.find('\n', i); j = n if j < 0 else j
            buf.append(text[i:j]); i = j; continue
        if c == '/' and text.startswith('/*', i):
            depth, j = 1, i + 2
            while j < n and depth:
                if text.startswith('/*', j): depth += 1; j += 2
                elif text.startswith('*/', j): depth -= 1; j += 2
                else: j += 1
            buf.append(text[i:j]); i = j; continue
        if c in ("'", '"'):
            escape = c == "'" and i > 0 and text[i - 1] in 'eE' and (i < 2 or not (text[i - 2].isalnum() or text[i - 2] == '_'))
            j = i + 1
            while j < n:
                if escape and text[j] == '\\': j += 2; continue
                if text[j] == c:
                    if j + 1 < n and text[j + 1] == c: j += 2; continue
                    break
                j += 1
            buf.append(text[i:j + 1]); i = j + 1; continue
        if c == '$':
            m = re.match(r'\$([A-Za-z_][A-Za-z_0-9]*)?\$', text[i:])
            if m and not (i > 0 and (text[i - 1].isalnum() or text[i - 1] == '_')):
                tag = m.group(0); j = text.find(tag, i + len(tag))
                if j < 0: raise ValueError('UNTERMINATED_DOLLAR_QUOTE')
                buf.append(text[i:j + len(tag)]); i = j + len(tag); continue
        if c == ';':
            s = ''.join(buf).strip()
            if s: out.append(s)
            buf = []; i += 1; continue
        buf.append(c); i += 1
    s = ''.join(buf).strip()
    if s: out.append(s)
    return out


def build_cli_plan(prior, allowed, read_migration, label, final_guard_sql, marker):
    """Plan de UNA transacción; registra cada versión con statements en formato CLI."""
    if len(set(prior) | set(allowed)) != len(prior) + len(allowed) \
            or sorted(list(prior) + list(allowed)) != list(prior) + list(allowed):
        raise ValueError('PLAN_VERSIONS_NOT_ORDERED_OR_OVERLAPPING')
    quoted = lambda v: "'" + v.replace("'", "''") + "'"
    expected = lambda vs: 'array[' + ','.join(map(quoted, vs)) + ']::text[]'
    head = f"""-- {label}
begin;
set local role postgres;
set local lock_timeout='5s';
set local statement_timeout='120s';
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guard$
begin
 if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
       is distinct from {expected(prior)} then
   raise exception 'unexpected initial migration history';
 end if;
end;
$guard$;
"""
    units = []
    for version in allowed:
        name, original = read_migration(version)
        if (len(re.findall(r'^begin;\s*$', original, re.M | re.I)) != 1
                or len(re.findall(r'^commit;\s*$', original, re.M | re.I)) != 1
                or not re.search(r'^commit;\s*\Z', original, re.M | re.I)
                or re.search(r'^\\', original, re.M)):
            raise ValueError('MIGRATION_SHAPE_NOT_REVIEWED')
        body = re.sub(r'^(?:begin|commit);[^\S\n]*$', '', original, flags=re.M | re.I)
        literals = []
        for k, stmt in enumerate(split_cli_statements(original)):
            tag = f'$cercly_{version}_{k}$'
            if tag in stmt: raise ValueError('STATEMENT_CONTAINS_MARKER')
            literals.append(tag + stmt + tag)
        units.append(body + '\ninsert into supabase_migrations.schema_migrations(version,name,statements) values ('
                     + quoted(version) + ',' + quoted(name) + ',array[' + ','.join(literals) + ']::text[]);\n')
    tail = f"""
do $guard$
begin
 if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
      is distinct from {expected(list(prior) + list(allowed))} then
   raise exception 'unexpected final migration history';
 end if;
{final_guard_sql}
end;
$guard$;
commit;
select '{marker}';
"""
    return head + ''.join(units) + tail


def verify_recorded_cli_statements(recorded, read_migration, allowed):
    by_version = {row['version']: row for row in recorded}
    if sorted(by_version) != sorted(allowed) or len(recorded) != len(allowed):
        return False
    return all(by_version[v]['name'] == read_migration(v)[0]
               and by_version[v]['statements'] == split_cli_statements(read_migration(v)[1]) for v in allowed)


FINAL_GUARD_103 = """ if public.cercly_actualizacion_103() is distinct from
     '{"comercial":false,"radar":false,"geofencing":false,"fcm":false}'::jsonb then
   raise exception 'unexpected release gates';
 end if;
 if has_function_privilege('anon','public.admin_usuarios_activos_detalle(integer,integer,integer)','EXECUTE')
 or not has_function_privilege('authenticated','public.admin_usuarios_activos_detalle(integer,integer,integer)','EXECUTE')
 or has_schema_privilege('authenticated','cercly_comercial_privado','USAGE')
 or to_regnamespace('cercly_difusion_privado') is not null then
   raise exception 'unexpected privileges or sponsored notification schema';
 end if;"""
PRODUCTION_103_REMAINING = ('20261125213337', '20261125213338', '20261125215900', '20261126001850',
                            '20261126005705', '20261126024942', '20261128145952')
PRODUCTION_103_LABEL = 'Cercly Produccion 1.0.3 lista cerrada: 7 restantes sobre 44'
PRODUCTION_103_MARKER = 'CERCLY_PROD_51_PASS'


def build_production_103_plan(prior, read_migration):
    if len(prior) != 44 or prior[-1] != '20261125180000':
        raise ValueError('PRODUCTION_BASE_IS_NOT_44')
    return build_cli_plan(prior, list(PRODUCTION_103_REMAINING), read_migration, PRODUCTION_103_LABEL,
                          FINAL_GUARD_103, PRODUCTION_103_MARKER)


def compare_privilege_detail(source_detail, restored_detail):
    """Diferencias exactas de ACL de base y de funciones (incluidas extensiones)."""
    out = {}
    if source_detail['database_acl'] != restored_detail['database_acl']:
        out['database_acl'] = {'source': source_detail['database_acl'], 'restored': restored_detail['database_acl']}
    key = lambda r: (r['schema'], r['signature'])
    s = {key(r): r for r in source_detail['all_function_acl']}
    d = {key(r): r for r in restored_detail['all_function_acl']}
    fn = {'missing': sorted('.'.join(k) for k in set(s) - set(d)), 'extra': sorted('.'.join(k) for k in set(d) - set(s)),
          'owner': [], 'acl': []}
    for k in sorted(set(s) & set(d)):
        if s[k]['owner'] != d[k]['owner']:
            fn['owner'].append({'function': k[1], 'extension': s[k]['extension'], 'source': s[k]['owner'], 'restored': d[k]['owner']})
        if s[k]['acl'] != d[k]['acl']:
            fn['acl'].append({'function': k[1], 'extension': s[k]['extension'], 'source': s[k]['acl'], 'restored': d[k]['acl']})
    if any(fn.values()):
        out['functions'] = fn
    return out


def fingerprint_breakdown_sql(schema, table, columns):
    """Solo hashes: huella independiente del orden (md5 por fila) y huella por columna."""
    q = lambda s: '"' + s.replace('"', '""') + '"'
    rel = q(schema) + '.' + q(table)
    parts = ["'_rows_unordered',(select md5(coalesce(string_agg(h,'' order by h collate \"C\"),'')) from (select md5(to_jsonb(t)::text) h from " + rel + " t) x)",
             "'_rows_ordered_C',(select md5(coalesce(string_agg(j::text,E'\\n' order by j::text collate \"C\"),'')) from (select to_jsonb(t) j from " + rel + " t) x)"]
    for c in columns:
        parts.append(literal(c) + ",(select md5(coalesce(string_agg(v,E'\\n' order by v collate \"C\"),'')) from (select coalesce(to_jsonb(t." + q(c) + ")::text,'null') v from " + rel + " t) x)")
    return 'select json_build_object(' + ','.join(parts) + ');'


FINGERPRINT_EXTRA_FLOAT_DIGITS = 3


def data_fingerprint_sql(schema, table, extra_float_digits=None):
    """Huella de datos; con extra_float_digits=3 los float4/float8 se escriben exactos."""
    from cercly_backup_catalog import fingerprint
    if extra_float_digits is None:
        return fingerprint(schema, table)
    if extra_float_digits not in (FINGERPRINT_EXTRA_FLOAT_DIGITS,):
        raise ValueError('UNSUPPORTED_FINGERPRINT_FLOAT_DIGITS')
    return f'set local extra_float_digits={extra_float_digits}; ' + fingerprint(schema, table)


# ------------------------------------------- recuperación desde inventario archivado
def _ident(s):
    return '"' + s.replace('"', '""') + '"'


def plan_extension_function_owner_recovery(source_functions, restored_functions, operator):
    """Dueños archivados SOLO para miembros de extensión creados por el operador local.

    source_functions: inventario de la instantánea (schema, signature, owner, acl, extension).
    restored_functions: mismas columnas + prokind, leídas del destino aislado.
    """
    key = lambda r: (r['schema'], r['signature'])
    src = {key(r): r for r in source_functions}
    dst = {key(r): r for r in restored_functions}
    if len(src) != len(source_functions) or len(dst) != len(restored_functions):
        raise ValueError('DUPLICATE_FUNCTION_IN_INVENTORY')
    if set(src) != set(dst):
        raise ValueError('FUNCTION_INVENTORY_MISMATCH')
    statements = []
    for k in sorted(dst):
        s, d = src[k], dst[k]
        if s['extension'] != d['extension']:
            raise ValueError('FUNCTION_EXTENSION_MEMBERSHIP_MISMATCH')
        if d['owner'] == s['owner']:
            continue
        if d['owner'] != operator or d['extension'] is None or s['owner'] == operator:
            raise ValueError('UNREVIEWED_FUNCTION_OWNER_DIFFERENCE')
        verb = {'a': 'AGGREGATE', 'p': 'PROCEDURE'}.get(d['prokind'], 'FUNCTION')
        statements.append(f"ALTER {verb} {d['signature']} OWNER TO {_ident(s['owner'])};")
    return {'sql': '\n'.join(statements), 'change_count': len(statements)}


def plan_database_acl_recovery(source_database, restored_database, decode_acl):
    """Repone exactamente la ACL de base archivada; solo grantor = dueño."""
    if len(source_database) != 1 or len(restored_database) != 1:
        raise ValueError('DATABASE_INVENTORY_SHAPE')
    s, d = source_database[0], restored_database[0]
    if s['owner'] != d['owner']:
        raise ValueError('DATABASE_OWNER_MISMATCH')
    if s['acl'] is None:
        raise ValueError('ARCHIVED_DATABASE_ACL_NULL_NOT_REVIEWED')
    entries = decode_acl(s['acl'])
    if any(e['grantor'] != s['owner'] for e in entries):
        raise ValueError('ARCHIVED_DATABASE_GRANTOR_NOT_OWNER')
    if len({(e['grantee'], e['privilege_type']) for e in entries}) != len(entries):
        raise ValueError('ARCHIVED_DATABASE_ACL_DUPLICATE')
    grantees = sorted({e['grantee'] for e in entries} | {'PUBLIC', s['owner']})
    who = lambda g: 'PUBLIC' if g == 'PUBLIC' else _ident(g)
    lines = ["do $acl$ begin"]
    for g in grantees:
        lines.append(f"execute format('REVOKE ALL ON DATABASE %I FROM {who(g).replace(chr(39), chr(39)*2)} CASCADE', current_database());")
    for e in sorted(entries, key=lambda e: (e['grantee'], e['privilege_type'])):
        opt = ' WITH GRANT OPTION' if e['is_grantable'] else ''
        lines.append(f"execute format('GRANT {e['privilege_type']} ON DATABASE %I TO {who(e['grantee']).replace(chr(39), chr(39)*2)}{opt}', current_database());")
    lines.append("end $acl$;")
    return {'sql': '\n'.join(lines), 'grant_count': len(entries)}


def compare_acl_sets(source_rows, restored_rows, key_fields, decode_acl):
    """Igualdad exacta como conjunto (aclexplode); NULL solo equivale a NULL."""
    key = lambda r: tuple(r[f] for f in key_fields)
    src = {key(r): r for r in source_rows}
    dst = {key(r): r for r in restored_rows}
    diffs = []
    if set(src) != set(dst):
        diffs.append({'reason': 'INVENTORY_MISMATCH', 'missing': len(set(src) - set(dst)), 'extra': len(set(dst) - set(src))})
    norm = lambda rows: sorted((r['grantee'], r['grantor'], r['privilege_type'], bool(r['is_grantable'])) for r in rows)
    for k in sorted(set(src) & set(dst)):
        a, b = src[k], dst[k]
        if a['owner'] != b['owner']:
            diffs.append({'object': list(k), 'reason': 'OWNER_DIFFERS'})
            continue
        if a['acl'] == b['acl']:
            continue
        if a['acl'] is None or b['acl'] is None:
            diffs.append({'object': list(k), 'reason': 'NULL_VS_EXPLICIT'})
            continue
        if norm(decode_acl(a['acl'])) != norm(decode_acl(b['acl'])):
            diffs.append({'object': list(k), 'reason': 'ACL_ENTRIES_DIFFER'})
    return diffs


def function_acl_decode_query_any(raw_acl):
    """Expande cualquier aclitem[] explícito con aclexplode (funciones o base de datos)."""
    from comparar_funciones_respaldo import function_acl_decode_query
    return function_acl_decode_query(raw_acl)


# Hallazgos previos aprobados por el titular (2026-11-28), especificación exacta y cerrada.
_SELECT_ONLY = {'usage': True, 'select': True, 'insert': False, 'update': False, 'delete': False, 'truncate': False}
APPROVED_PRIOR_EXPOSURE_103 = {
    ('realtime', 'subscription'): {
        'finding': {'object': 'realtime.subscription', 'reason': 'EXPOSED_TABLE_WITHOUT_RLS', 'roles': ['anon', 'authenticated']},
        'row': {'relkind': 'r', 'owner': 'supabase_realtime_admin', 'rls': False, 'force_rls': False, 'policies': 0,
                'extension_member': False,
                'roles': {'anon': _SELECT_ONLY, 'authenticated': _SELECT_ONLY, 'service_role': _SELECT_ONLY}},
    },
}


def check_approved_exposure(rows, failures, approved=APPROVED_PRIOR_EXPOSURE_103):
    """Los hallazgos deben ser EXACTAMENTE los aprobados, con su especificación exacta."""
    problems = []
    expected = [spec['finding'] for spec in approved.values()]
    for f in failures:
        if f not in expected:
            problems.append({'reason': 'UNAPPROVED_EXPOSURE_FINDING', 'finding': f})
    for f in expected:
        if f not in failures:
            problems.append({'reason': 'APPROVED_FINDING_CHANGED_OR_ABSENT', 'finding': f})
    index = {(r['schema'], r['name']): r for r in rows}
    for key, spec in approved.items():
        row = index.get(key)
        if row is None:
            problems.append({'reason': 'APPROVED_OBJECT_MISSING', 'object': '.'.join(key)}); continue
        actual = {k: row.get(k) for k in spec['row'] if k != 'roles'}
        actual['roles'] = row.get('roles')
        if actual != spec['row']:
            problems.append({'reason': 'APPROVED_OBJECT_SPEC_DIFFERS', 'object': '.'.join(key)})
    return problems


PLATFORM_SETTINGS_SQL = ("select coalesce(jsonb_object_agg(name,setting order by name),'{}'::jsonb) from pg_settings "
                         "where name like 'supautils.%' or name in ('shared_preload_libraries','server_version_num','session_preload_libraries');")
NON_ENFORCING_VALUES = ('warn', 'off', '')


def platform_setting_overrides(reference, image_defaults):
    """-c para igualar los ajustes que existen en la imagen y difieren de la referencia."""
    keys = [k for k in sorted(reference) if k.startswith('supautils.') and k in image_defaults and reference[k] != image_defaults[k]]
    return [('-c', k + '=' + reference[k]) for k in keys]


def compare_platform_settings(reference, local):
    """Igualdad exacta; un ajuste presente en un solo lado solo se admite si no impone nada."""
    problems, tolerated = [], []
    for k in sorted(set(reference) | set(local)):
        a, b = reference.get(k), local.get(k)
        if a == b:
            continue
        if k in reference and k in local:
            problems.append({'setting': k, 'reason': 'SETTING_DIFFERS'})
        elif (a if a is not None else b).strip().lower() in NON_ENFORCING_VALUES:
            tolerated.append({'setting': k, 'only_in': 'reference' if a is not None else 'local', 'value': a if a is not None else b})
        else:
            problems.append({'setting': k, 'reason': 'ENFORCING_SETTING_ONLY_ON_ONE_SIDE'})
    return problems, tolerated


PREEXISTING_COLUMNS_SQL = """select coalesce(jsonb_agg(to_jsonb(x) order by x.schema,x.name),'[]'::jsonb) from (
 select n.nspname schema,c.relname name,jsonb_agg(jsonb_build_array(a.attname,format_type(a.atttypid,a.atttypmod)) order by a.attnum) columns
 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace join pg_catalog.pg_attribute a on a.attrelid=c.oid
 where c.relkind in ('r','p') and n.nspname in ('public','auth') and a.attnum>0 and not a.attisdropped group by 1,2) x;"""


def projected_fingerprint_sql(tables):
    """Huella exacta (efd=3) de cada tabla sobre una lista FIJA de columnas: count + md5."""
    parts = []
    for t in tables:
        rel = _ident(t['schema']) + '.' + _ident(t['name'])
        cols = ','.join(literal(c) + ',x.' + _ident(c) for c, _ in t['columns'])
        parts.append(literal(t['schema'] + '.' + t['name']) + ",(select jsonb_build_object('count',count(*),'md5',md5(coalesce(string_agg(j::text,E'\\n' order by j::text collate \"C\"),''))) "
                     f"from (select jsonb_build_object({cols}) j from {rel} x) y)")
    return 'set local extra_float_digits=3; select jsonb_build_object(' + ','.join(parts) + ');' if parts else "select '{}'::jsonb;"


def added_columns_nonnull_sql(table, added):
    rel = _ident(table['schema']) + '.' + _ident(table['name'])
    cond = ' or '.join(_ident(c) + ' is not null' for c in added)
    return f"select count(*) from {rel} where {cond};"


def compare_preexisting_data(before_columns, after_columns, before_fp, after_fp, added_nonnull):
    """before_columns/after_columns: PREEXISTING_COLUMNS_SQL; *_fp: projected_fingerprint_sql sobre before_columns.
    added_nonnull: {tabla: filas con alguna columna añadida no nula}."""
    problems = []
    b = {(t['schema'], t['name']): [tuple(c) for c in t['columns']] for t in before_columns}
    a = {(t['schema'], t['name']): [tuple(c) for c in t['columns']] for t in after_columns}
    for key in sorted(b):
        label = '.'.join(key)
        if key not in a:
            problems.append({'table': label, 'reason': 'TABLE_REMOVED'}); continue
        if a[key][:len(b[key])] != b[key] or not set(b[key]) <= set(a[key]):
            problems.append({'table': label, 'reason': 'PREEXISTING_COLUMNS_CHANGED'}); continue
        if before_fp.get(label) != after_fp.get(label):
            problems.append({'table': label, 'reason': 'PREEXISTING_VALUES_OR_ROWS_CHANGED'})
        if added_nonnull.get(label, 0):
            problems.append({'table': label, 'reason': 'ADDED_COLUMNS_POPULATED_IN_EXISTING_ROWS'})
    return problems


def tables_keeping_columns(before_columns, after_columns):
    """Tablas cuyo conjunto de columnas preexistentes (nombre y tipo) sigue presente."""
    after = {(t['schema'], t['name']): {tuple(c) for c in t['columns']} for t in after_columns}
    return [t for t in before_columns if (t['schema'], t['name']) in after and {tuple(c) for c in t['columns']} <= after[(t['schema'], t['name'])]]


CLEAN_TRUNCATE_TARGETS_SQL = """select coalesce(jsonb_agg(to_jsonb(x) order by x.schema,x.name),'[]'::jsonb) from (
 select n.nspname schema,c.relname name from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
 where c.relkind in ('r','p') and not c.relispartition and n.nspname !~ '^pg_' and n.nspname not in ('information_schema','supabase_migrations')
  and not exists(select 1 from pg_catalog.pg_depend d where d.classid='pg_catalog.pg_class'::regclass and d.objid=c.oid and d.deptype='e')
  and not (c.relname in ('schema_migrations','migrations') and n.nspname in ('auth','storage','realtime'))) x;"""


def migration_seed_statements(text):
    """Sentencias de datos de nivel superior de una migración (INSERT, UPDATE, DELETE),
    junto con las tablas TEMPORALES que leen, en su orden original. Los bloques DO
    de las migraciones aplicadas solo contienen DDL y no se repiten."""
    out = []
    for stmt in split_cli_statements(text):
        body = re.sub(r'^(\s*(--[^\n]*\n|/\*.*?\*/))*', '', stmt, flags=re.S).lstrip().lower()
        if re.match(r'(insert|update|delete)\s', body) or re.match(r'create\s+(temp|temporary)\s+table\s', body):
            out.append(stmt)
    return out


def clean_truncate_sql(targets):
    if not targets:
        raise ValueError('NO_TRUNCATE_TARGETS')
    return 'truncate table ' + ', '.join(_ident(t['schema']) + '.' + _ident(t['name']) for t in targets) + ' restrict;'


def extract_harness_setup(harness_path, root):
    """Pasos 1 y 2 del harness (fixtures sintéticos y semilla OSM), extraídos con ast.

    Devuelve [(etiqueta, sql, usuario)]; falla si el contrato del harness cambió."""
    import ast, pathlib
    source = pathlib.Path(harness_path).read_text()
    tree = ast.parse(source)
    fixtures = None
    osm_names = osm_original = osm_prefix = None
    for node in ast.walk(tree):
        if (isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == 'sql' and node.args
                and isinstance(node.args[0], ast.Constant) and node.args[0].value == 'legacy-fixtures'):
            user = next((k.value.value for k in node.keywords if k.arg == 'user'), None)
            fixtures = (node.args[1].value, user)
        if (isinstance(node, ast.For) and isinstance(node.target, ast.Name) and node.target.id == 'name_sql'
                and isinstance(node.iter, ast.Tuple)):
            osm_names = tuple(e.value for e in node.iter.elts)
            for sub in ast.walk(node):
                if isinstance(sub, ast.Assign) and any(isinstance(t, ast.Name) and t.id == 'original' for t in sub.targets):
                    osm_original = sub.value.value
                if (isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute) and sub.func.attr == 'replace'
                        and len(sub.args) == 2 and isinstance(sub.args[1], ast.BinOp)):
                    left = sub.args[1]
                    while isinstance(left, ast.BinOp): left = left.left
                    osm_prefix = left.value
    default_user = "user = user or ('supabase_admin' if args.restored_verification else 'postgres')"
    if (fixtures is None or fixtures[1] != 'supabase_admin' or '@cercly.test' not in fixtures[0]
            or osm_names != ('cargar_staging', 'promover_establecimientos', 'habilitar_osm_pruebas_local')
            or not osm_original or not osm_prefix or default_user not in source):
        raise ValueError('HARNESS_SETUP_CONTRACT_CHANGED')
    steps = [('legacy-fixtures', fixtures[0], 'supabase_admin')]
    root = pathlib.Path(root)
    for n in osm_names:
        content = (root / f'supabase/importacion_osm_tulcan/{n}.sql').read_text()
        if n == 'cargar_staging':
            if osm_original not in content:
                raise ValueError('HARNESS_CSV_LOADER_CONTRACT_CHANGED')
            csv = (root / 'supabase/seed/importacion_osm_tulcan.csv').read_text().rstrip('\n')
            content = content.replace(osm_original, osm_prefix + csv + '\n\\.\n')
        steps.append((n, content, 'postgres'))
    return steps


NEW_FEATURE_SUITES_103 = ('admin_estadisticas_alpha_test.sql', 'monetizacion_planes_test.sql', 'monetizacion_patrocinios_test.sql',
                          'monetizacion_metricas_test.sql', 'proximidad_validacion_entrega_test.sql')


def tap_signature(returncode, stdout, stderr):
    """('pass', N) o ('fail', afirmaciones fallidas con su descripción, primer error)."""
    planned = check_tap(stdout) if returncode == 0 else None
    if planned:
        return ['pass', planned]
    failing = sorted(set(re.findall(r'^not ok (\d+ - .*)$', stdout, re.M)))
    first_error = next((l.strip() for l in stderr.splitlines() if l.startswith(('ERROR:', 'FATAL:'))), '')
    return ['fail', failing, first_error]


def evaluate_before_after(before, after, must_pass_after):
    """before/after: {suite: firma}. Devuelve (regresiones, fallos previos idénticos, nuevas que no pasan)."""
    regressions, prior, new_failures = [], [], []
    for suite in sorted(set(before) | set(after)):
        b, a = before.get(suite), after.get(suite)
        if a is None or b is None:
            regressions.append({'suite': suite, 'reason': 'SUITE_MISSING_ON_ONE_SIDE'}); continue
        if suite in must_pass_after:
            if a[0] != 'pass':
                new_failures.append({'suite': suite, 'after': a})
            continue
        if b[0] == 'pass':
            if a != b:
                regressions.append({'suite': suite, 'before': b, 'after': a})
        elif a == b:
            prior.append({'suite': suite, 'signature': a})
        else:
            regressions.append({'suite': suite, 'reason': 'FAILS_DIFFERENTLY', 'before': b, 'after': a})
    return regressions, prior, new_failures


CHANNELS_ON_PREFIX = ("begin;\nupdate cercly_notification_private.proximidad_controles set radar=true, geofencing=true, fcm=true;\n")
CHANNEL_DIAGNOSTIC_SUITES = ('monetizacion_planes_test.sql', 'proximidad_validacion_entrega_test.sql',
                             'fcm_promotions_rules_test.sql', 'geofencing_shared_test.sql')
COMMERCIAL_RLS_SQL = """select coalesce(jsonb_agg(jsonb_build_object('table',n.nspname||'.'||c.relname,'rls',c.relrowsecurity) order by 1),'[]'::jsonb)
 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
 where c.relkind in ('r','p') and (n.nspname like 'cercly_comercial%' or n.nspname like '%metrica%' or c.relname like 'metricas%');"""


def tap_detail(stdout):
    plan = re.findall(r'^1\.\.(\d+)$', stdout, re.M)
    ok = [int(x) for x in re.findall(r'^ok (\d+)\b', stdout, re.M)]
    bad = {int(n): d for n, d in re.findall(r'^not ok (\d+) - (.*)$', stdout, re.M)}
    return (int(plan[0]) if len(plan) == 1 else None), ok, bad


def evaluate_channel_diagnostic(results, before_signatures, commercial_rls):
    """results: {suite: (returncode, stdout, stderr)} con canales encendidos. Lista de problemas."""
    problems = []
    rc, out, err = results['monetizacion_planes_test.sql']
    plan, ok, bad = tap_detail(out)
    if rc != 0 or plan is None or sorted(ok + list(bad)) != list(range(1, plan + 1)) or set(bad) != {1}:
        problems.append({'suite': 'monetizacion_planes_test.sql', 'reason': 'ONLY_ASSERTION_1_MAY_FAIL', 'failing': sorted(bad)})
    if not commercial_rls or not all(x['rls'] for x in commercial_rls):
        problems.append({'suite': 'monetizacion_planes_test.sql', 'reason': 'COMMERCIAL_TABLE_WITHOUT_RLS'})
    rc, out, err = results['proximidad_validacion_entrega_test.sql']
    _, ok, bad = tap_detail(out)
    first = next((l.strip() for l in err.splitlines() if l.startswith('ERROR:')), '')
    if rc == 0 or bad or first != 'ERROR:  relation "cercly_difusion_privado.configuracion" does not exist':
        problems.append({'suite': 'proximidad_validacion_entrega_test.sql', 'reason': 'MUST_FAIL_ONLY_ON_EXCLUDED_SCHEMA', 'failing': sorted(bad), 'error': first})
    required = {'fcm_promotions_rules_test.sql': {12, 17, 22, 23, 27}, 'geofencing_shared_test.sql': {13, 15, 16}}
    for suite, must in required.items():
        rc, out, err = results[suite]
        _, ok, bad = tap_detail(out)
        first = next((l.strip() for l in err.splitlines() if l.startswith('ERROR:')), '')
        prior_error = before_signatures.get(suite, ['', [], ''])[2]
        if bad or not must <= set(ok) or 'invalid input syntax for type uuid' in err or (rc != 0 and first != prior_error):
            problems.append({'suite': suite, 'reason': 'RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL', 'failing': sorted(bad),
                             'missing_ok': sorted(must - set(ok)), 'error': first})
    return problems


PROXIMITY_EXCLUDED_LINE = "select is((select transporte from cercly_difusion_privado.configuracion),'apagado','Sistema B puede seguir apagado');"
PROXIMITY_EXCLUDED_REPLACEMENT = "select ok(to_regnamespace('cercly_difusion_privado') is null,'Sistema B ausente: migración de difusión excluida del lote');"


def proximity_variant(text):
    """Única sustitución aprobada: la afirmación que lee el esquema de la migración excluida."""
    if text.count(PROXIMITY_EXCLUDED_LINE) != 1:
        raise ValueError('PROXIMITY_VARIANT_CONTRACT_CHANGED')
    return text.replace(PROXIMITY_EXCLUDED_LINE, PROXIMITY_EXCLUDED_REPLACEMENT)


def evaluate_option_a(channels_on, normal_after, variant_result, commercial_rls):
    """Criterio aprobado (opción A). channels_on: {suite: (rc,out,err)} con canales encendidos;
    normal_after: firmas de la ejecución normal; variant_result: (rc,out,err) de la variante de proximidad."""
    problems = []
    rc, out, err = channels_on['monetizacion_planes_test.sql']
    plan, ok, bad = tap_detail(out)
    if rc != 0 or plan is None or sorted(ok + list(bad)) != list(range(1, plan + 1)) or set(bad) != {1}:
        problems.append({'suite': 'monetizacion_planes_test.sql', 'reason': 'ONLY_ASSERTION_1_MAY_FAIL', 'failing': sorted(bad)})
    if not commercial_rls or not all(x['rls'] for x in commercial_rls):
        problems.append({'suite': 'monetizacion_planes_test.sql', 'reason': 'COMMERCIAL_TABLE_WITHOUT_RLS'})
    if normal_after.get('proximidad_validacion_entrega_test.sql') != ['fail', [], 'ERROR:  relation "cercly_difusion_privado.configuracion" does not exist']:
        problems.append({'suite': 'proximidad_validacion_entrega_test.sql', 'reason': 'MUST_FAIL_ONLY_ON_EXCLUDED_SCHEMA'})
    rc, out, err = variant_result
    variant_ok = rc == 0 and check_tap(out) is not None
    if not variant_ok:
        problems.append({'suite': 'proximidad_validacion_entrega_test.sql (variante)', 'reason': 'VARIANT_MUST_PASS_ENTIRELY',
                         'failing': sorted(tap_detail(out)[2]), 'error': next((l.strip() for l in err.splitlines() if l.startswith('ERROR:')), '')})
    allowed_bad = {'fcm_promotions_rules_test.sql': set(), 'geofencing_shared_test.sql': {20} if variant_ok else set()}
    required = {'fcm_promotions_rules_test.sql': {12, 17, 22, 23, 27}, 'geofencing_shared_test.sql': {13, 15, 16}}
    prior = 'ERROR:  Debes aceptar las normas de publicación vigentes antes de aportar contenido.'
    for suite, must in required.items():
        rc, out, err = channels_on[suite]
        _, ok, bad = tap_detail(out)
        first = next((l.strip() for l in err.splitlines() if l.startswith('ERROR:')), '')
        if set(bad) - allowed_bad[suite] or not must <= set(ok) or 'invalid input syntax for type uuid' in err or (rc != 0 and first != prior):
            problems.append({'suite': suite, 'reason': 'RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL', 'failing': sorted(bad), 'error': first})
    return problems
