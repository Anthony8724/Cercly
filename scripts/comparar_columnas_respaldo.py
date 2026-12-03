"""Compara estructura visible de una restauración lógica de Staging."""

import re

REVIEWED_DROPPED_SLOTS = {
    ('auth', 'oauth_clients'): 2,
    ('auth', 'saml_relay_states'): 6,
}


def compare_logical_columns(source, restored):
    """Solo admite compactar las dos posiciones eliminadas y comprobadas."""
    present = {(row['schema'], row['name'], row['attnum']) for row in source}
    for (schema, table), dropped in REVIEWED_DROPPED_SLOTS.items():
        if (schema, table, dropped) in present:
            return source == restored
    projected = []
    for row in source:
        dropped = REVIEWED_DROPPED_SLOTS.get((row['schema'], row['name']))
        if dropped is not None and row['attnum'] > dropped:
            row = dict(row, attnum=row['attnum'] - 1)
        projected.append(row)
    return source == restored or projected == restored


REVIEWED_ARRAY_CAST_CHECKS = {
    ('public', 'evidencias_solicitud', 'evidencias_solicitud_tipo_check'): 'tipo_evidencia',
    ('public', 'promociones_destacadas', 'promociones_destacadas_estado_check'): 'estado',
}


def compare_check_array_cast(original, restored):
    """Solo acepta mover varchar[]::text[] a los mismos literales varchar::text."""
    identity = (original['schema'], original['name'], original['conname'])
    column = REVIEWED_ARRAY_CAST_CHECKS.get(identity)
    if column is None or original['contype'] != 'c':
        return False
    if any(key != 'definition' and value != restored.get(key)
           for key, value in original.items()):
        return False
    pattern = (rf"CHECK \({column}::text = ANY \(ARRAY\["
               r"('[a-z_]+'::character varying(?:, '[a-z_]+'::character varying)*)"
               r"\]::text\[\]\)\)")
    match = re.fullmatch(pattern, original['definition'])
    if not match:
        return False
    values = ', '.join(value + '::text' for value in match[1].split(', '))
    return restored['definition'] == f'CHECK ({column}::text = ANY (ARRAY[{values}]))'
