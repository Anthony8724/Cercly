"""Compara el catálogo de funciones de un respaldo con su restauración local.

Herramienta de verificación: no ejecuta SQL que modifique nada.
Todos los atributos se comparan literalmente salvo `acl`, que se descompone
con aclexplode en PostgreSQL y se compara como conjunto con multiplicidad de
(grantee, grantor, privilegio, puede conceder). El orden de los aclitem no
cambia los permisos; cualquier otra diferencia sí cuenta.

Una ACL NULL (acldefault implícito) frente a una explícita NO se normaliza
aquí: esa equivalencia solo se acepta en casos revisados, y para funciones
no hay ninguno. Tampoco hay excepciones por nombre ni por esquema.
"""

from comparar_esquemas_respaldo import literal


def function_acl_decode_query(raw_acl):
    """Consulta de solo lectura que expande una ACL explícita (no NULL)."""
    if raw_acl is None:
        raise ValueError('NULL_ACL_IS_NOT_DECODED')
    return f"""begin read only; set local standard_conforming_strings=on;
    set local search_path=pg_catalog;
    select coalesce(jsonb_agg(to_jsonb(x) order by grantee,grantor,privilege_type,is_grantable),'[]'::jsonb)
    from (select case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end grantee,
      pg_get_userbyid(a.grantor) grantor,a.privilege_type,a.is_grantable
      from aclexplode({literal(raw_acl)}::aclitem[]) a) x;
    commit;"""


def _entries(rows):
    return sorted((r['grantee'], r['grantor'], r['privilege_type'], bool(r['is_grantable']))
                  for r in rows)


def compare_functions(source, restored, decode_acl):
    """Devuelve {'equivalent': bool, 'differences': [...], 'acl_reordered': [...]}."""
    key = lambda row: (row['schema'], row['signature'])
    src, dst = {}, {}
    for rows, index in ((source, src), (restored, dst)):
        for row in rows:
            if key(row) in index:
                raise ValueError('DUPLICATE_FUNCTION_SIGNATURE')
            index[key(row)] = row
    differences, reordered = [], []
    for k in sorted(set(src) | set(dst)):
        a, b = src.get(k), dst.get(k)
        if a is None or b is None:
            differences.append({'object': list(k), 'missing': 'source' if a is None else 'restored'})
            continue
        fields = [f for f in sorted(set(a) | set(b)) if f != 'acl' and a.get(f) != b.get(f)]
        if fields:
            differences.append({'object': list(k), 'attributes': fields})
        if a.get('acl') == b.get('acl'):
            continue
        if a.get('acl') is None or b.get('acl') is None:
            differences.append({'object': list(k), 'attributes': ['acl'],
                                'reason': 'NULL_VS_EXPLICIT_ACL_NOT_REVIEWED'})
            continue
        ea, eb = _entries(decode_acl(a['acl'])), _entries(decode_acl(b['acl']))
        if ea != eb:
            missing = [e for e in ea if ea.count(e) > eb.count(e)]
            additional = [e for e in eb if eb.count(e) > ea.count(e)]
            differences.append({'object': list(k), 'attributes': ['acl'], 'reason': 'ACL_ENTRIES_DIFFER',
                                'missing_entries': sorted(set(missing)),
                                'additional_entries': sorted(set(additional))})
        elif not fields:
            reordered.append(list(k))
    return {'equivalent': not differences, 'differences': differences, 'acl_reordered': reordered}
