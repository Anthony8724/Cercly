#!/usr/bin/env python3
"""Pruebas de las reglas de verificación de restauración (secuencias, ensayo, RLS, TAP).

Solo fixtures sintéticos: sin respaldo real, sin red (podman --network none).
"""
import copy, json, os, pathlib, subprocess, sys, time, unittest, uuid

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from cercly_backup_catalog import wrapped
from test_correcciones_local import IMAGE
from sql_local_session import clean_environment
from verificacion_restauracion_local import (
    STAGING_103_ALLOWED, STAGING_103_PLAN_BASE, build_staging_103_plan, check_tap, compare_sequences,
    compare_visibility, evaluate_exposure, evaluate_probes, probe_sql, sequence_state_sql, targets_sql,
    verify_migration_history, verify_recorded_statements, verify_rehearsal_output, EXPOSURE_SQL,
    ALL_DATA_FINGERPRINT_SQL, split_cli_statements, build_production_103_plan, verify_recorded_cli_statements,
    PRODUCTION_103_REMAINING, compare_privilege_detail)

ROOT = pathlib.Path(__file__).resolve().parent.parent
SEQS = [{'schemaname': 'a', 'sequencename': 's1'}, {'schemaname': 'b', 'sequencename': 's2'}]
STATE = {'a.s1': {'last_value': 82, 'is_called': True}, 'b.s2': {'last_value': 1, 'is_called': False}}
LIVE = {('a', 's1'): [{'last_value': 82, 'is_called': True}], ('b', 's2'): [{'last_value': 1, 'is_called': False}]}


def reasons(failures):
    return sorted(f['reason'] for f in failures)


class SequenceRules(unittest.TestCase):
    def check(self, live=LIVE, seqs=SEQS, restored=SEQS, state=STATE):
        return compare_sequences(seqs, restored, state, lambda s, n: copy.deepcopy(live[(s, n)]))

    def test_correct_state_passes(self):
        self.assertEqual(self.check(), [])

    def test_last_value_differs_rejected(self):
        live = {**LIVE, ('a', 's1'): [{'last_value': 83, 'is_called': True}]}
        self.assertEqual(reasons(self.check(live)), ['LAST_VALUE_DIFFERS'])

    def test_is_called_differs_rejected(self):
        live = {**LIVE, ('b', 's2'): [{'last_value': 1, 'is_called': True}]}
        self.assertEqual(reasons(self.check(live)), ['IS_CALLED_DIFFERS'])

    def test_zero_rows_rejected(self):
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): []})), ['ROW_COUNT_NOT_ONE'])

    def test_two_rows_rejected(self):
        two = LIVE[('a', 's1')] * 2
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): two})), ['ROW_COUNT_NOT_ONE'])

    def test_object_instead_of_list_rejected(self):
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): LIVE[('a', 's1')][0]})), ['ROW_COUNT_NOT_ONE'])

    def test_missing_sequence_rejected(self):
        self.assertIn('MISSING_IN_RESTORED', reasons(self.check(restored=SEQS[:1])))

    def test_extra_sequence_rejected(self):
        extra = SEQS + [{'schemaname': 'c', 'sequencename': 's3'}]
        self.assertEqual(reasons(self.check(restored=extra)), ['EXTRA_IN_RESTORED'])

    def test_archived_state_missing_rejected(self):
        self.assertEqual(reasons(self.check(state={'a.s1': STATE['a.s1']})), ['ARCHIVED_STATE_MISSING'])

    def test_types_are_strict(self):
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): [{'last_value': '82', 'is_called': True}]})), ['RESTORED_STATE_SHAPE'])
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): [{'last_value': 82, 'is_called': 't'}]})), ['RESTORED_STATE_SHAPE'])
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): [{'last_value': True, 'is_called': True}]})), ['RESTORED_STATE_SHAPE'])
        self.assertEqual(reasons(self.check({**LIVE, ('a', 's1'): [{'last_value': 82.0, 'is_called': True}]})), ['RESTORED_STATE_SHAPE'])


class RehearsalRules(unittest.TestCase):
    def test_marker_exact_last_line(self):
        self.assertTrue(verify_rehearsal_output('CERCly_51_PASS\n'))

    def test_marker_rejections(self):
        self.assertFalse(verify_rehearsal_output(''))
        self.assertFalse(verify_rehearsal_output('CERCly_51_PASS\nextra\n'))
        self.assertFalse(verify_rehearsal_output('CERCly_51_PASS\nCERCly_51_PASS\n'))
        self.assertFalse(verify_rehearsal_output('x CERCly_51_PASS\n'))
        self.assertFalse(verify_rehearsal_output('CERCLY_51_PASS\n'))

    def test_history(self):
        prior = ['1', '2']
        allowed = ('3', '4')
        self.assertTrue(verify_migration_history(prior, ['1', '2', '3', '4'], allowed))
        self.assertFalse(verify_migration_history(prior, ['1', '2', '3'], allowed))
        self.assertFalse(verify_migration_history(prior, ['1', '2', '3', '4', '5'], allowed))
        self.assertFalse(verify_migration_history(prior, ['1', '3', '4'], allowed))
        self.assertFalse(verify_migration_history(prior, ['1', '2', '4', '3'], allowed))
        self.assertFalse(verify_migration_history(['1', '3'], ['1', '3', '4'], allowed))

    def test_recorded_statements(self):
        read = lambda v: ('nombre_' + v, 'begin;\nselect ' + v + ';\ncommit;\n')
        rows = [{'version': v, 'name': 'nombre_' + v, 'statements': [read(v)[1]]} for v in ('3', '4')]
        self.assertTrue(verify_recorded_statements(rows, read, ('3', '4')))
        bad = copy.deepcopy(rows); bad[0]['statements'] = [read('3')[1] + 'drop table x;']
        self.assertFalse(verify_recorded_statements(bad, read, ('3', '4')))
        self.assertFalse(verify_recorded_statements(rows[:1], read, ('3', '4')))
        self.assertFalse(verify_recorded_statements(rows + rows[:1], read, ('3', '4')))
        bad = copy.deepcopy(rows); bad[1]['name'] = 'otro'
        self.assertFalse(verify_recorded_statements(bad, read, ('3', '4')))

    def test_plan_reconstruction_rejects_altered_inputs(self):
        read = lambda v: ('n', 'begin;\nselect 1;\ncommit;\n')
        plan = build_staging_103_plan(['1'], ['2'], read)
        self.assertIn("select 'CERCly_51_PASS';", plan)
        self.assertNotEqual(plan, build_staging_103_plan(['1'], ['2'], lambda v: ('n', 'begin;\nselect 2;\ncommit;\n')))
        with self.assertRaises(ValueError):
            build_staging_103_plan(['2'], ['1'], read)
        with self.assertRaises(ValueError):
            build_staging_103_plan(['1'], ['2'], lambda v: ('n', 'select 1;\n'))
        with self.assertRaises(ValueError):
            build_staging_103_plan(['1'], ['2'], lambda v: ('n', 'begin;\n\\i x\ncommit;\n'))

    def test_allowed_list_is_the_closed_ten(self):
        self.assertEqual(len(STAGING_103_ALLOWED), 10)
        excluded = {'20261125214746', '20261126022222', '20261126122041', '20261128085703'}
        self.assertFalse(excluded & set(STAGING_103_ALLOWED))


class TapRules(unittest.TestCase):
    def test_tap(self):
        self.assertEqual(check_tap('1..2\nok 1 - a\nok 2 - b\n'), 2)
        self.assertEqual(check_tap('ok 1 - a\nok 2 - b\n1..2\n'), 2)
        self.assertIsNone(check_tap('1..2\nok 1 - a\nnot ok 2 - b\n'))
        self.assertIsNone(check_tap('1..3\nok 1\nok 2\n'))
        self.assertIsNone(check_tap('ok 1\n'))
        self.assertIsNone(check_tap('1..1\nok 1\n# Looks like you failed 1 test of 1\n'))


def role(usage=True, select=False, insert=False, update=False, delete=False, truncate=False):
    return dict(usage=usage, select=select, insert=insert, update=update, delete=delete, truncate=truncate)


class ExposureRules(unittest.TestCase):
    base = dict(schema='public', name='t', relkind='r', rls=True, force_rls=False, extension_member=False,
                security_invoker='false', policies=1)

    def ev(self, **changes):
        row = dict(self.base, roles={'anon': role(select=True), 'authenticated': role(select=True, update=True)})
        row.update(changes)
        return reasons(evaluate_exposure([row])[0])

    def test_rls_table_passes(self):
        self.assertEqual(self.ev(), [])

    def test_exposed_without_rls_rejected(self):
        self.assertEqual(self.ev(rls=False), ['EXPOSED_TABLE_WITHOUT_RLS'])

    def test_unexposed_without_rls_ignored(self):
        self.assertEqual(self.ev(rls=False, roles={'anon': role(usage=False, select=True), 'authenticated': role()}), [])

    def test_truncate_rejected(self):
        self.assertEqual(self.ev(roles={'anon': role(truncate=True), 'authenticated': role()}), ['TRUNCATE_BYPASSES_RLS'])

    def test_extension_table_read_only_allowed_write_rejected(self):
        self.assertEqual(self.ev(rls=False, extension_member=True, roles={'anon': role(select=True), 'authenticated': role()}), [])
        self.assertEqual(self.ev(rls=False, extension_member=True, roles={'anon': role(insert=True), 'authenticated': role()}), ['EXTENSION_TABLE_WRITABLE_BY_APP_ROLE'])

    def test_view_requires_security_invoker(self):
        self.assertEqual(self.ev(relkind='v'), ['EXPOSED_VIEW_WITHOUT_SECURITY_INVOKER'])
        self.assertEqual(self.ev(relkind='v', security_invoker='true'), [])


class ApprovedExposure(unittest.TestCase):
    def rows(self, **changes):
        from verificacion_restauracion_local import APPROVED_PRIOR_EXPOSURE_103
        spec = copy.deepcopy(APPROVED_PRIOR_EXPOSURE_103[('realtime', 'subscription')]['row'])
        row = dict(schema='realtime', name='subscription', security_invoker='false', **spec)
        for k, v in changes.items():
            if k.startswith('role_'):
                rname, priv = k[5:].split('__'); row['roles'][rname][priv] = v
            else:
                row[k] = v
        public = dict(schema='public', name='t', relkind='r', owner='postgres', rls=True, force_rls=False, extension_member=False,
                      security_invoker='false', policies=1, roles={'anon': role(select=True), 'authenticated': role(select=True)})
        return [row, public]

    def check(self, rows):
        from verificacion_restauracion_local import check_approved_exposure
        return reasons(check_approved_exposure(rows, evaluate_exposure(rows)[0]))

    def test_exact_spec_passes(self):
        self.assertEqual(self.check(self.rows()), [])

    def test_extra_privilege_rejected(self):
        self.assertIn('APPROVED_OBJECT_SPEC_DIFFERS', self.check(self.rows(role_anon__insert=True)))
        self.assertIn('APPROVED_OBJECT_SPEC_DIFFERS', self.check(self.rows(role_service_role__update=True)))
        self.assertIn('APPROVED_OBJECT_SPEC_DIFFERS', self.check(self.rows(role_authenticated__truncate=True)))

    def test_owner_policy_rls_changes_rejected(self):
        self.assertEqual(self.check(self.rows(owner='postgres')), ['APPROVED_OBJECT_SPEC_DIFFERS'])
        self.assertEqual(self.check(self.rows(policies=1)), ['APPROVED_OBJECT_SPEC_DIFFERS'])
        self.assertEqual(sorted(self.check(self.rows(rls=True))), ['APPROVED_FINDING_CHANGED_OR_ABSENT', 'APPROVED_OBJECT_SPEC_DIFFERS'])

    def test_new_finding_rejected(self):
        rows = self.rows(); rows[1]['rls'] = False
        self.assertEqual(self.check(rows), ['UNAPPROVED_EXPOSURE_FINDING'])

    def test_missing_object_rejected(self):
        self.assertIn('APPROVED_OBJECT_MISSING', self.check(self.rows()[1:]))


class PlatformSettings(unittest.TestCase):
    def test_rules(self):
        from verificacion_restauracion_local import compare_platform_settings, platform_setting_overrides
        ref = {'shared_preload_libraries': 'a, b', 'supautils.policy_grants': '{"postgres":["storage.objects"]}',
               'supautils.privileged_extensions': 'x, y', 'supautils.restrict_extension_versions': 'warn'}
        img = {'shared_preload_libraries': 'a, b', 'supautils.policy_grants': '{"postgres":["storage.objects"]}', 'supautils.privileged_extensions': 'x'}
        self.assertEqual(platform_setting_overrides(ref, img), [('-c', 'supautils.privileged_extensions=x, y')])
        local = dict(img, **{'supautils.privileged_extensions': 'x, y'})
        problems, tolerated = compare_platform_settings(ref, local)
        self.assertEqual(problems, []); self.assertEqual([t['setting'] for t in tolerated], ['supautils.restrict_extension_versions'])
        self.assertEqual(reasons(compare_platform_settings(ref, img)[0]), ['SETTING_DIFFERS'])
        self.assertEqual(reasons(compare_platform_settings(dict(ref, **{'supautils.restrict_extension_versions': 'error'}), local)[0]), ['ENFORCING_SETTING_ONLY_ON_ONE_SIDE'])
        self.assertEqual(reasons(compare_platform_settings(ref, {'supautils.restrict_extension_versions': 'warn'})[0]), ['ENFORCING_SETTING_ONLY_ON_ONE_SIDE'] * 3)
        self.assertEqual(reasons(compare_platform_settings(ref, dict(local, **{'supautils.nuevo': 'on'}))[0]), ['ENFORCING_SETTING_ONLY_ON_ONE_SIDE'])


def probe(rows):
    return [dict(schema='public', name=n, action=a, result=r) for n, a, r in rows]


class ProbeRules(unittest.TestCase):
    targets = [dict(schema='public', name='t', relkind='r', col='x'), dict(schema='priv', name='p', relkind='r', col=None)]
    exposure = [dict(schema='public', name='t', roles={'anon': role(), 'authenticated': role()}),
                dict(schema='priv', name='p', roles={'anon': role(usage=False), 'authenticated': role(usage=False)})]

    def make(self, t_update='rows:0', t_delete='rows:0', p_select='denied', owner_update='rows:1'):
        def rows(update, delete, ps):
            return [dict(schema='public', name='t', action='select', result='rows:3'),
                    dict(schema='public', name='t', action='update', result=update),
                    dict(schema='public', name='t', action='update_blind', result='rows:0'),
                    dict(schema='public', name='t', action='delete', result=delete),
                    dict(schema='priv', name='p', action='select', result=ps),
                    dict(schema='priv', name='p', action='update', result='no_column_privilege'),
                    dict(schema='priv', name='p', action='update_blind', result='no_column_privilege'),
                    dict(schema='priv', name='p', action='delete', result='denied')]
        return {'anon': rows(t_update, t_delete, p_select), 'stranger': rows(t_update, t_delete, p_select),
                'owner': rows(owner_update, 'rows:0', 'denied')}

    def test_clean_passes(self):
        self.assertEqual(evaluate_probes(self.make(), self.exposure, self.targets), [])

    def test_write_on_existing_rows_rejected(self):
        self.assertEqual(reasons(evaluate_probes(self.make(t_update='rows:2'), self.exposure, self.targets)), ['WRITE_ON_EXISTING_ROWS_ALLOWED'] * 2)
        self.assertEqual(reasons(evaluate_probes(self.make(t_delete='rows:1'), self.exposure, self.targets)), ['WRITE_ON_EXISTING_ROWS_ALLOWED'] * 2)

    def test_denied_or_error_is_not_a_write(self):
        self.assertEqual(evaluate_probes(self.make(t_update='denied', t_delete='error:P0001'), self.exposure, self.targets), [])

    def test_private_read_must_be_denied(self):
        self.assertEqual(reasons(evaluate_probes(self.make(p_select='rows:0'), self.exposure, self.targets)), ['READ_WITHOUT_SCHEMA_USAGE_NOT_DENIED'] * 2)

    def test_vacuous_positive_control_rejected(self):
        self.assertEqual(reasons(evaluate_probes(self.make(owner_update='rows:0'), self.exposure, self.targets)), ['POSITIVE_CONTROL_VACUOUS'])

    def test_incomplete_probe_rejected(self):
        p = self.make(); p['anon'] = p['anon'][:-1]
        self.assertEqual(reasons(evaluate_probes(p, self.exposure, self.targets)), ['PROBE_INCOMPLETE'])

    def test_visibility(self):
        before = {'anon': probe([('t', 'select', 'rows:2'), ('u', 'select', 'denied')]), 'stranger': probe([('t', 'select', 'rows:2')])}
        self.assertEqual(compare_visibility(before, copy.deepcopy(before)), [])
        self.assertEqual(compare_visibility(before, dict(before, anon=probe([('t', 'select', 'rows:1'), ('u', 'select', 'denied')]))), [])
        self.assertEqual(reasons(compare_visibility(before, dict(before, anon=probe([('t', 'select', 'rows:3'), ('u', 'select', 'denied')])))), ['MORE_ROWS_VISIBLE'])
        self.assertEqual(reasons(compare_visibility(before, dict(before, anon=probe([('t', 'select', 'rows:2'), ('u', 'select', 'rows:1')])))), ['NEWLY_READABLE'])
        self.assertEqual(reasons(compare_visibility(before, dict(before, stranger=probe([('t', 'select', 'rows:2'), ('n', 'select', 'rows:1')])))), ['NEW_OBJECT_ROWS_VISIBLE'])
        self.assertEqual(compare_visibility(before, dict(before, stranger=probe([('t', 'select', 'rows:2'), ('n', 'select', 'rows:0')]))), [])


class ExtensionViewVisibility(unittest.TestCase):
    def setUp(self):
        self.exp = [dict(schema='extensions', name='pg_stat_statements', relkind='v', owner='postgres', rls=False, force_rls=False,
                         extension_member=True, security_invoker='false', policies=0, roles={'anon': role(select=True), 'authenticated': role(select=True)}),
                    dict(schema='public', name='vista', relkind='v', owner='postgres', rls=False, force_rls=False,
                         extension_member=False, security_invoker='true', policies=0, roles={'anon': role(select=True), 'authenticated': role(select=True)})]
        mk = lambda a, b: {'anon': [dict(schema='extensions', name='pg_stat_statements', action='select', result=a),
                                     dict(schema='public', name='vista', action='select', result=b)],
                           'stranger': [dict(schema='extensions', name='pg_stat_statements', action='select', result=a),
                                         dict(schema='public', name='vista', action='select', result=b)]}
        self.mk = mk

    def test_extension_view_rows_grow_with_same_exposure_passes(self):
        self.assertEqual(compare_visibility(self.mk('rows:10', 'rows:1'), self.mk('rows:40', 'rows:1'), self.exp, copy.deepcopy(self.exp)), [])

    def test_extension_view_newly_readable_rejected(self):
        self.assertEqual(reasons(compare_visibility(self.mk('denied', 'rows:1'), self.mk('rows:4', 'rows:1'), self.exp, copy.deepcopy(self.exp))), ['NEWLY_READABLE'] * 2)

    def test_extension_view_exposure_change_rejected(self):
        after = copy.deepcopy(self.exp); after[0]['roles']['anon']['insert'] = True
        self.assertIn('EXTENSION_VIEW_EXPOSURE_CHANGED', reasons(compare_visibility(self.mk('rows:10', 'rows:1'), self.mk('rows:40', 'rows:1'), self.exp, after)))

    def test_own_view_rows_growth_still_rejected(self):
        self.assertEqual(reasons(compare_visibility(self.mk('rows:10', 'rows:1'), self.mk('rows:10', 'rows:2'), self.exp, copy.deepcopy(self.exp))), ['MORE_ROWS_VISIBLE'] * 2)

    def test_without_exposure_counts_still_compared(self):
        self.assertEqual(reasons(compare_visibility(self.mk('rows:10', 'rows:1'), self.mk('rows:40', 'rows:1'))), ['MORE_ROWS_VISIBLE'] * 2)


class CleanDatabase(unittest.TestCase):
    def test_seed_statements(self):
        from verificacion_restauracion_local import migration_seed_statements
        sql = ("-- c\nbegin;\ninsert into public.categorias(id) values (1);\n"
               "create function f() returns void language sql as $$ insert into x values (1); $$;\n"
               "/* nota */ insert into storage.buckets(id) values ('b');\nupdate public.t set a=1;\ncommit;\n")
        self.assertEqual(migration_seed_statements(sql), ['insert into public.categorias(id) values (1)', "/* nota */ insert into storage.buckets(id) values ('b')", 'update public.t set a=1'])
        self.assertEqual(migration_seed_statements("begin;\ndelete from public.x where false;\ndo $$ begin insert into y values (1); end $$;\ncommit;\n"), ['delete from public.x where false'])
        tmp = "begin;\ncreate temp table legacy on commit drop as select id from public.t;\ninsert into public.u select id from legacy;\ncreate table public.z(i int);\ncommit;\n"
        self.assertEqual(migration_seed_statements(tmp), ['create temp table legacy on commit drop as select id from public.t', 'insert into public.u select id from legacy'])

    def test_truncate_sql(self):
        from verificacion_restauracion_local import clean_truncate_sql
        self.assertEqual(clean_truncate_sql([{'schema': 'public', 'name': 'a"b'}, {'schema': 'auth', 'name': 'users'}]),
                         'truncate table "public"."a""b", "auth"."users" restrict;')
        with self.assertRaises(ValueError):
            clean_truncate_sql([])


class HarnessSetupExtraction(unittest.TestCase):
    def test_extracts_exact_harness_text(self):
        from verificacion_restauracion_local import extract_harness_setup
        harness = ROOT / 'scripts' / 'test_supabase_security_local.py'
        steps = extract_harness_setup(harness, ROOT)
        self.assertEqual([s[0] for s in steps], ['legacy-fixtures', 'cargar_staging', 'promover_establecimientos', 'habilitar_osm_pruebas_local'])
        self.assertEqual([s[2] for s in steps], ['supabase_admin', 'postgres', 'postgres', 'postgres'])
        src = harness.read_text()
        self.assertIn(steps[0][1], src)  # texto literal idéntico al del harness
        self.assertEqual(steps[2][1], (ROOT / 'supabase/importacion_osm_tulcan/promover_establecimientos.sql').read_text())
        self.assertNotIn("\\copy importacion_osm_tulcan_raw", steps[1][1])
        self.assertIn((ROOT / 'supabase/seed/importacion_osm_tulcan.csv').read_text().rstrip('\n'), steps[1][1])
        self.assertEqual(steps[0][1].count('@cercly.test'), 3)

    def test_contract_change_rejected(self):
        from verificacion_restauracion_local import extract_harness_setup
        import tempfile
        src = (ROOT / 'scripts' / 'test_supabase_security_local.py').read_text()
        for bad in (src.replace("'legacy-fixtures'", "'otros-fixtures'"), src.replace("'habilitar_osm_pruebas_local'):", "):"),
                    src.replace("else 'postgres')", "else 'supabase_admin')")):
            with tempfile.NamedTemporaryFile('w', suffix='.py', delete=False) as f:
                f.write(bad)
            with self.assertRaises(ValueError):
                extract_harness_setup(f.name, ROOT)
            os.unlink(f.name)


class BeforeAfterSuites(unittest.TestCase):
    def test_signature(self):
        from verificacion_restauracion_local import tap_signature
        self.assertEqual(tap_signature(0, '1..2\nok 1 - a\nok 2 - b\n', ''), ['pass', 2])
        self.assertEqual(tap_signature(3, 'ok 1 - a\nnot ok 2 - b\n', 'ERROR:  Sesión no vigente\nCONTEXT: x'), ['fail', ['2 - b'], 'ERROR:  Sesión no vigente'])

    def test_rules(self):
        from verificacion_restauracion_local import evaluate_before_after
        P = lambda n: ['pass', n]; F = lambda *e: ['fail', list(e), 'ERROR: x']
        before = {'a': P(5), 'b': F('2 - y'), 'n': F('1 - z'), 'c': P(3)}
        ok_after = {'a': P(5), 'b': F('2 - y'), 'n': P(7), 'c': P(3)}
        r, prior, new = evaluate_before_after(before, ok_after, ('n',))
        self.assertEqual((r, [x['suite'] for x in prior], new), ([], ['b'], []))
        self.assertEqual(len(evaluate_before_after(before, dict(ok_after, a=F('1 - q')), ('n',))[0]), 1)   # regresión
        self.assertEqual(len(evaluate_before_after(before, dict(ok_after, a=P(4)), ('n',))[0]), 1)         # distinto número
        self.assertEqual(evaluate_before_after(before, dict(ok_after, b=F('3 - w')), ('n',))[0][0]['reason'], 'FAILS_DIFFERENTLY')
        self.assertEqual(len(evaluate_before_after(before, dict(ok_after, n=F('1 - z')), ('n',))[2]), 1)   # nueva no pasa
        self.assertEqual(evaluate_before_after(before, {k: v for k, v in ok_after.items() if k != 'c'}, ('n',))[0][0]['reason'], 'SUITE_MISSING_ON_ONE_SIDE')


class ChannelDiagnostic(unittest.TestCase):
    def results(self, **over):
        planes = '1..3\nnot ok 1 - siete\nok 2 - a\nok 3 - b\n'
        prox = 'ok 1 - a\n'
        fcm = ''.join(f'ok {i} - x\n' for i in range(1, 30)) + '1..29\n'
        geo = ''.join(f'ok {i} - x\n' for i in range(1, 18)) + '1..17\n'
        r = {'monetizacion_planes_test.sql': (0, planes, ''),
             'proximidad_validacion_entrega_test.sql': (3, prox, 'ERROR:  relation "cercly_difusion_privado.configuracion" does not exist\n'),
             'fcm_promotions_rules_test.sql': (0, fcm, ''), 'geofencing_shared_test.sql': (0, geo, '')}
        r.update(over); return r

    def ev(self, results, rls=None, before=None):
        from verificacion_restauracion_local import evaluate_channel_diagnostic
        return reasons(evaluate_channel_diagnostic(results, before or {}, rls if rls is not None else [{'table': 'cercly_comercial_privado.planes', 'rls': True}]))

    def test_success(self):
        self.assertEqual(self.ev(self.results()), [])

    def test_prior_identical_error_tolerated_only_if_required_pass(self):
        fcm = ''.join(f'ok {i} - x\n' for i in range(1, 28))
        before = {'fcm_promotions_rules_test.sql': ['fail', [], 'ERROR:  Debes aceptar las normas']}
        self.assertEqual(self.ev(self.results(**{'fcm_promotions_rules_test.sql': (3, fcm, 'ERROR:  Debes aceptar las normas\n')}), before=before), [])
        self.assertEqual(self.ev(self.results(**{'fcm_promotions_rules_test.sql': (3, fcm, 'ERROR:  otro\n')}), before=before), ['RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL'])

    def test_rejections(self):
        self.assertEqual(self.ev(self.results(**{'monetizacion_planes_test.sql': (0, '1..3\nnot ok 1 - s\nnot ok 2 - a\nok 3 - b\n', '')})), ['ONLY_ASSERTION_1_MAY_FAIL'])
        self.assertEqual(self.ev(self.results(), rls=[{'table': 'x', 'rls': False}]), ['COMMERCIAL_TABLE_WITHOUT_RLS'])
        self.assertEqual(self.ev(self.results(**{'proximidad_validacion_entrega_test.sql': (3, 'not ok 1 - a\n', 'ERROR:  relation "cercly_difusion_privado.configuracion" does not exist\n')})), ['MUST_FAIL_ONLY_ON_EXCLUDED_SCHEMA'])
        self.assertEqual(self.ev(self.results(**{'proximidad_validacion_entrega_test.sql': (3, 'ok 1 - a\n', 'ERROR:  otra cosa\n')})), ['MUST_FAIL_ONLY_ON_EXCLUDED_SCHEMA'])
        self.assertEqual(self.ev(self.results(**{'geofencing_shared_test.sql': (3, 'ok 1 - x\n', 'ERROR:  invalid input syntax for type uuid: ""\n')})), ['RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL'])
        self.assertEqual(self.ev(self.results(**{'fcm_promotions_rules_test.sql': (0, '1..2\nok 1 - a\nnot ok 2 - b\n', '')})), ['RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL'])


class OptionA(unittest.TestCase):
    def base(self):
        fcm = ''.join(f'ok {i} - x\n' for i in range(1, 30))
        geo = ''.join(f'ok {i} - x\n' for i in range(1, 20)) + 'not ok 20 - repeat keeps first status\n' + ''.join(f'ok {i} - x\n' for i in range(21, 22))
        on = {'monetizacion_planes_test.sql': (0, '1..3\nnot ok 1 - siete\nok 2 - a\nok 3 - b\n', ''),
              'fcm_promotions_rules_test.sql': (3, fcm, 'ERROR:  Debes aceptar las normas de publicación vigentes antes de aportar contenido.\n'),
              'geofencing_shared_test.sql': (3, geo, 'ERROR:  Debes aceptar las normas de publicación vigentes antes de aportar contenido.\n')}
        normal = {'proximidad_validacion_entrega_test.sql': ['fail', [], 'ERROR:  relation "cercly_difusion_privado.configuracion" does not exist']}
        return on, normal

    def test_variant_pass_allows_only_20(self):
        from verificacion_restauracion_local import evaluate_option_a
        on, normal = self.base()
        rls = [{'table': 't', 'rls': True}]
        self.assertEqual(evaluate_option_a(on, normal, (0, '1..2\nok 1 - a\nok 2 - b\n', ''), rls), [])
        self.assertEqual(reasons(evaluate_option_a(on, normal, (3, 'ok 1 - a\nnot ok 2 - b\n', 'ERROR:  x\n'), rls)),
                         ['RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL', 'VARIANT_MUST_PASS_ENTIRELY'])
        on2 = dict(on, **{'geofencing_shared_test.sql': (3, on['geofencing_shared_test.sql'][1] + 'not ok 22 - y\n', on['geofencing_shared_test.sql'][2])})
        self.assertEqual(reasons(evaluate_option_a(on2, normal, (0, '1..1\nok 1 - a\n', ''), rls)), ['RESERVATIONS_OR_REQUIRED_ASSERTIONS_FAIL'])
        self.assertEqual(reasons(evaluate_option_a(on, {}, (0, '1..1\nok 1 - a\n', ''), rls)), ['MUST_FAIL_ONLY_ON_EXCLUDED_SCHEMA'])

    def test_variant_contract(self):
        from verificacion_restauracion_local import proximity_variant
        text = (ROOT / 'supabase/tests/proximidad_validacion_entrega_test.sql').read_text()
        v = proximity_variant(text)
        self.assertEqual(len(v.splitlines()), len(text.splitlines()))
        self.assertEqual(sum(a != b for a, b in zip(v.splitlines(), text.splitlines())), 1)
        with self.assertRaises(ValueError): proximity_variant(text + text)


class PlanAgainstRepository(unittest.TestCase):
    def test_closed_plan_reconstructs_from_base(self):
        git = lambda *a: subprocess.run(['git', '-C', str(ROOT), *a], capture_output=True, text=True, check=True).stdout
        files = git('ls-tree', '-r', '--name-only', STAGING_103_PLAN_BASE, 'supabase/migrations/').splitlines()
        def read(v):
            p, = [p for p in files if pathlib.Path(p).name.startswith(v + '_')]
            return pathlib.Path(p).stem.split('_', 1)[1], git('show', STAGING_103_PLAN_BASE + ':' + p)
        prior = sorted(pathlib.Path(p).name[:14] for p in files if pathlib.Path(p).name[:14] <= '20261119001108')
        self.assertEqual(len(prior), 41)
        plan = build_staging_103_plan(prior, list(STAGING_103_ALLOWED), read)
        self.assertEqual(plan.count('insert into supabase_migrations.schema_migrations'), 10)
        for v in ('20261126022222', '20261125214746', '20261126122041', '20261128085703'):
            self.assertNotIn("values ('" + v + "'", plan)


class CliFormatAndProduction(unittest.TestCase):
    def test_splitter_edge_cases(self):
        sql = ("-- c1\nbegin;\nselect 'a;b', \"x;y\", E'it\\'s;';\n/* c; /* n; */ */ select 2;\n"
               "create function f() returns int language sql as $f$ select 1; $f$;\n"
               "do $$ begin perform $q$;$q$; end $$;\ncommit;\n")
        self.assertEqual(split_cli_statements(sql), [
            "-- c1\nbegin", "select 'a;b', \"x;y\", E'it\\'s;'", "/* c; /* n; */ */ select 2",
            "create function f() returns int language sql as $f$ select 1; $f$",
            "do $$ begin perform $q$;$q$; end $$", "commit"])
        with self.assertRaises(ValueError):
            split_cli_statements("select $a$ x")

    def test_splitter_matches_repo_files_shape(self):
        for f in sorted((ROOT / 'supabase' / 'migrations').glob('*.sql'))[-14:]:
            parts = split_cli_statements(f.read_text())
            self.assertTrue(parts and all(p == p.strip() and not p.endswith(';') for p in parts), f.name)

    def read(self, v):
        git = lambda *a: subprocess.run(['git', '-C', str(ROOT), *a], capture_output=True, text=True, check=True).stdout
        p, = [p for p in git('ls-tree', '-r', '--name-only', STAGING_103_PLAN_BASE, 'supabase/migrations/').splitlines()
              if pathlib.Path(p).name.startswith(v + '_')]
        return pathlib.Path(p).stem.split('_', 1)[1], git('show', STAGING_103_PLAN_BASE + ':' + p)

    def prior44(self):
        files = sorted(p.name[:14] for p in (ROOT / 'supabase' / 'migrations').glob('*.sql'))
        return [v for v in files if v <= '20261119001108'] + ['20261119231916', '20261120034446', '20261125180000']

    def test_production_plan(self):
        prior = self.prior44()
        self.assertEqual(len(prior), 44)
        plan = build_production_103_plan(prior, self.read)
        self.assertEqual(plan.count('insert into supabase_migrations.schema_migrations'), 7)
        for v in PRODUCTION_103_REMAINING:
            self.assertIn("values ('" + v + "'", plan)
        for v in ('20261119231916', '20261120034446', '20261125180000', '20261126022222', '20261125214746', '20261126122041', '20261128085703'):
            self.assertNotIn("values ('" + v + "'", plan)
        self.assertTrue(plan.rstrip().endswith("select 'CERCLY_PROD_51_PASS';"))
        with self.assertRaises(ValueError):
            build_production_103_plan(prior[:-1], self.read)
        with self.assertRaises(ValueError):
            build_production_103_plan(prior[:41] + ['20261119231916', '20261120034446', '20261125213337'], self.read)

    def test_recorded_cli_statements(self):
        rows = [{'version': v, 'name': self.read(v)[0], 'statements': split_cli_statements(self.read(v)[1])} for v in PRODUCTION_103_REMAINING]
        self.assertTrue(verify_recorded_cli_statements(rows, self.read, PRODUCTION_103_REMAINING))
        bad = copy.deepcopy(rows); bad[3]['statements'].append('drop table x')
        self.assertFalse(verify_recorded_cli_statements(bad, self.read, PRODUCTION_103_REMAINING))
        bad = copy.deepcopy(rows); bad[0]['statements'] = [self.read(PRODUCTION_103_REMAINING[0])[1]]
        self.assertFalse(verify_recorded_cli_statements(bad, self.read, PRODUCTION_103_REMAINING))
        self.assertFalse(verify_recorded_cli_statements(rows[:-1], self.read, PRODUCTION_103_REMAINING))

    def test_privilege_detail(self):
        src = {'database_acl': [{'owner': 'postgres', 'acl': '{=Tc/postgres,postgres=CTc/postgres}'}],
               'all_function_acl': [dict(schema='extensions', signature='extensions.f()', owner='supabase_admin', acl=None, extension='x'),
                                    dict(schema='public', signature='public.g()', owner='postgres', acl='{postgres=X/postgres}', extension=None)]}
        self.assertEqual(compare_privilege_detail(src, copy.deepcopy(src)), {})
        dst = copy.deepcopy(src); dst['database_acl'][0]['acl'] = None
        dst['all_function_acl'][0]['owner'] = 'op'; dst['all_function_acl'][1]['acl'] = '{postgres=X/postgres,anon=X/postgres}'
        diff = compare_privilege_detail(src, dst)
        self.assertIn('database_acl', diff)
        self.assertEqual([x['function'] for x in diff['functions']['owner']], ['extensions.f()'])
        self.assertEqual([x['function'] for x in diff['functions']['acl']], ['public.g()'])
        dst = copy.deepcopy(src); dst['all_function_acl'].pop()
        self.assertEqual(compare_privilege_detail(src, dst)['functions']['missing'], ['public.public.g()'])


class RealPostgres(unittest.TestCase):
    """Comportamiento real en la imagen Supabase con roles anon/authenticated."""

    @classmethod
    def setUpClass(cls):
        os.umask(0o077)
        cls.env = clean_environment()
        cls.name = 'cercly-verif-restore-' + uuid.uuid4().hex[:10]
        cls.podman(['run', '-d', '--rm', '--pull=never', '--network', 'none', '--log-driver=none', '--name', cls.name,
                    '-e', 'POSTGRES_HOST_AUTH_METHOD=trust', IMAGE, 'postgres', '-c', 'logging_collector=off'])
        for _ in range(120):
            if subprocess.run(['podman', '--remote=false', 'exec', cls.name, 'pg_isready', '-h', '127.0.0.1', '-U', 'supabase_admin'],
                              capture_output=True, env=cls.env).returncode == 0:
                break
            time.sleep(.5)
        else:
            raise RuntimeError('SYNTHETIC_START_TIMEOUT')
        assert cls.podman(['inspect', cls.name, '--format', '{{.HostConfig.NetworkMode}}']).strip() == b'none'
        cls.owner = str(uuid.uuid4()); cls.other = str(uuid.uuid4()); cls.stranger = str(uuid.uuid4())
        cls.sql(f"""
create schema qa_priv; create schema qa_pub; grant usage on schema qa_pub to anon, authenticated;
create sequence qa_pub.s; select setval('qa_pub.s', 82, true); create sequence qa_pub.z;
insert into auth.users(id,instance_id,aud,role,email) values ('{cls.owner}','00000000-0000-0000-0000-000000000000','authenticated','authenticated','o@qa.invalid'),('{cls.other}','00000000-0000-0000-0000-000000000000','authenticated','authenticated','x@qa.invalid');
create table qa_pub.notas(id int primary key, usuario uuid references auth.users(id), texto text);
alter table qa_pub.notas enable row level security;
create policy leer_propias on qa_pub.notas for select to authenticated using (usuario = auth.uid());
create policy editar_propias on qa_pub.notas for update to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid());
create policy borrar_propias on qa_pub.notas for delete to authenticated using (usuario = auth.uid());
grant select, update, delete on qa_pub.notas to authenticated; grant select on qa_pub.notas to anon;
insert into qa_pub.notas values (1,'{cls.owner}','a'),(2,'{cls.owner}','b'),(3,'{cls.other}','c');
create table qa_pub.publica(id int primary key, texto text); alter table qa_pub.publica enable row level security;
create policy leer_todo on qa_pub.publica for select to anon, authenticated using (true);
grant select on qa_pub.publica to anon, authenticated; insert into qa_pub.publica values (1,'p');
create table qa_priv.secreta(id int); insert into qa_priv.secreta values (1); grant select on qa_priv.secreta to anon, authenticated;
""")

    @classmethod
    def tearDownClass(cls):
        subprocess.run(['podman', '--remote=false', 'stop', '--time', '2', cls.name], capture_output=True, env=cls.env)

    @classmethod
    def podman(cls, args, data=None):
        r = subprocess.run(['podman', '--remote=false', *args], input=data, capture_output=True, env=cls.env, timeout=180)
        if r.returncode:
            raise RuntimeError('SYNTHETIC_SQL_FAILED: ' + r.stderr.decode())
        return r.stdout

    @classmethod
    def sql(cls, q):
        return cls.podman(['exec', '-i', cls.name, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', 'supabase_admin', '-d', 'postgres',
                           '--set=ON_ERROR_STOP=1'], q.encode()).decode().strip()

    def sql_json(self, q):
        return json.loads(self.sql(q).splitlines()[-1])

    def qa(self, rows):
        return [r for r in rows if r['schema'] in ('qa_pub', 'qa_priv')]

    def probes(self):
        claims = {'anon': "'{\"role\":\"anon\"}'",
                  'stranger': "'" + json.dumps({'sub': self.stranger, 'role': 'authenticated'}) + "'",
                  'owner': "'" + json.dumps({'sub': self.owner, 'role': 'authenticated'}) + "'"}
        targets = {r: self.qa(self.sql_json(targets_sql(r))) for r in ('anon', 'authenticated')}
        out = {p: self.sql_json(probe_sql(r, claims[p], targets[r])) for p, r in (('anon', 'anon'), ('stranger', 'authenticated'), ('owner', 'authenticated'))}
        return out, targets

    def result(self, probes, principal, name, action):
        return next(r['result'] for r in probes[principal] if r['name'] == name and r['action'] == action)

    def test_sequence_reader_returns_one_row_list(self):
        read = lambda s, n: json.loads(self.sql(sequence_state_sql(s, n)))
        seqs = [{'schemaname': 'qa_pub', 'sequencename': 's'}, {'schemaname': 'qa_pub', 'sequencename': 'z'}]
        state = {'qa_pub.s': {'last_value': 82, 'is_called': True}, 'qa_pub.z': {'last_value': 1, 'is_called': False}}
        self.assertEqual(read('qa_pub', 's'), [{'last_value': 82, 'is_called': True}])
        self.assertEqual(compare_sequences(seqs, seqs, state, read), [])
        wrong = dict(state, **{'qa_pub.s': {'last_value': 81, 'is_called': True}})
        self.assertEqual(reasons(compare_sequences(seqs, seqs, wrong, read)), ['LAST_VALUE_DIFFERS'])
        wrong = dict(state, **{'qa_pub.z': {'last_value': 1, 'is_called': True}})
        self.assertEqual(reasons(compare_sequences(seqs, seqs, wrong, read)), ['IS_CALLED_DIFFERS'])
        # La lectura antigua (lista frente a objeto) nunca podía coincidir.
        self.assertNotEqual(json.loads(self.sql(wrapped('select last_value,is_called from qa_pub.s'))), state['qa_pub.s'])

    def test_real_cli_plan_executes_and_records_statements(self):
        from verificacion_restauracion_local import build_cli_plan, verify_rehearsal_output
        db = 'plan_cli_' + uuid.uuid4().hex[:6]
        self.sql(f'create database {db} owner postgres;')
        q = lambda text: self.podman(['exec', '-i', self.name, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', 'supabase_admin', '-d', db,
                                       '--set=ON_ERROR_STOP=1'], text.encode()).decode()
        q("create schema supabase_migrations; create table supabase_migrations.schema_migrations(version text primary key, statements text[], name text); insert into supabase_migrations.schema_migrations(version) values ('1'),('2'); alter schema supabase_migrations owner to postgres; alter table supabase_migrations.schema_migrations owner to postgres;")
        files = {'3': ('crea', "-- c\nbegin;\ncreate table t(x text);\ninsert into t values ('a;b');\ncommit;\n"),
                 '4': ('fn', "begin;\ncreate function f() returns int language sql as $$ select 1; $$;\ncommit;\n")}
        plan = build_cli_plan(['1', '2'], ['3', '4'], lambda v: files[v], 'prueba', ' if f() <> 1 then raise exception \'x\'; end if;', 'MARCA_OK')
        self.assertTrue(verify_rehearsal_output(q(plan), 'MARCA_OK'))
        rows = json.loads(q("select jsonb_agg(to_jsonb(x) order by version) from (select version,name,statements from supabase_migrations.schema_migrations where version in ('3','4')) x;").strip())
        self.assertTrue(verify_recorded_cli_statements(rows, lambda v: files[v], ['3', '4']))
        self.assertEqual(rows[0]['statements'], ['-- c\nbegin', 'create table t(x text)', "insert into t values ('a;b')", 'commit'])
        # La guarda inicial rechaza una base distinta y no deja nada aplicado.
        r = subprocess.run(['podman', '--remote=false', 'exec', '-i', self.name, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', 'supabase_admin',
                            '-d', db, '--set=ON_ERROR_STOP=1'], input=plan.encode(), capture_output=True, env=self.env)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(q("select count(*) from supabase_migrations.schema_migrations;").strip(), '4')

    def test_real_float_fingerprint_exact(self):
        from verificacion_restauracion_local import data_fingerprint_sql
        self.sql("create table qa_pub.coords(id int, lat float8); insert into qa_pub.coords values (1, 0.1::float8+0.2::float8), (2, -0.5817653);"
                 "create table qa_pub.coords_mal(id int, lat float8); insert into qa_pub.coords_mal values (1, 0.3::float8), (2, -0.5817653);")
        try:
            fp = lambda t, efd, src_efd=None: json.loads(self.sql(('set extra_float_digits=%d; ' % src_efd if src_efd is not None else '') + 'begin; ' + data_fingerprint_sql('qa_pub', t, efd) + ' commit;').splitlines()[-1])
            # Con efd=0 (como Producción) 0.1+0.2 y 0.3 son indistinguibles: la huella con pérdida no detecta el cambio.
            self.assertEqual(fp('coords', None, 0)['md5'], fp('coords_mal', None, 0)['md5'])
            # Con efd=3 la huella es exacta y rechaza el valor que difiere en la última cifra.
            self.assertNotEqual(fp('coords', 3)['md5'], fp('coords_mal', 3)['md5'])
            # La huella exacta no depende del ajuste de la sesión.
            self.assertEqual(fp('coords', 3, 0), fp('coords', 3, 1))
            # La huella con pérdida (fuente efd=0) difiere de la exacta del destino: el fallo observado.
            self.assertNotEqual(fp('coords', None, 0)['md5'], fp('coords', 3)['md5'])
            with self.assertRaises(ValueError):
                data_fingerprint_sql('qa_pub', 'coords', 0)
        finally:
            self.sql('drop table qa_pub.coords, qa_pub.coords_mal;')

    def test_real_archived_privilege_inventory_recovery(self):
        from verificacion_restauracion_local import (plan_extension_function_owner_recovery, plan_database_acl_recovery,
                                                     compare_acl_sets, function_acl_decode_query_any)
        op = 'cercly_restore_operator_' + uuid.uuid4().hex[:8]
        src, dst = 'inv_src_' + uuid.uuid4().hex[:6], 'inv_dst_' + uuid.uuid4().hex[:6]
        fn_sql = ("select coalesce(jsonb_agg(to_jsonb(x) order by x.schema,x.signature),'[]'::jsonb) from (select n.nspname schema,p.oid::regprocedure::text signature,"
                  "pg_get_userbyid(p.proowner) owner,p.proacl::text acl,p.prokind::text prokind,(select e.extname from pg_depend d join pg_extension e on e.oid=d.refobjid "
                  "where d.classid='pg_proc'::regclass and d.objid=p.oid and d.refclassid='pg_extension'::regclass and d.deptype='e') extension from pg_proc p "
                  "join pg_namespace n on n.oid=p.pronamespace where n.nspname='inv') x;")
        db_sql = "select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (select pg_get_userbyid(datdba) owner,datacl::text acl from pg_database where datname=current_database()) x;"
        q = lambda db, text, user='supabase_admin': self.podman(['exec', '-i', self.name, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', user, '-d', db, '--set=ON_ERROR_STOP=1'], text.encode()).decode().strip()
        j = lambda db, text: json.loads(q(db, text).splitlines()[-1])
        decode = lambda raw: json.loads(q(dst, function_acl_decode_query_any(raw)))
        strip = lambda rows: [{k: v for k, v in r.items() if k != 'prokind'} for r in rows]
        self.sql(f'create role {op} login superuser; create database {src} owner postgres; create database {dst} owner postgres;')
        q(src, "create schema inv; create extension pgcrypto with schema inv;"
               "grant execute on all functions in schema inv to postgres with grant option; grant execute on all functions in schema inv to authenticated;"
               "do $$ declare f regprocedure; begin for f in select p.oid::regprocedure from pg_proc p join pg_depend d on d.objid=p.oid and d.classid='pg_proc'::regclass and d.deptype='e' "
               "join pg_extension e on e.oid=d.refobjid and e.extname='pgcrypto' loop execute format('alter routine %s owner to postgres',f); end loop; end $$;"
               f"grant create on database {src} to authenticated; revoke temporary on database {src} from public;")
        inv_fn, inv_db = strip(j(src, fn_sql)), j(src, db_sql)
        self.assertTrue(any('postgres=X*/postgres' in (r['acl'] or '') for r in inv_fn))  # entradas fusionadas del dueño
        dump = self.podman(['exec', self.name, 'pg_dump', '-h', '127.0.0.1', '-U', 'supabase_admin', '-d', src, '-Fc'])
        self.podman(['exec', '-i', self.name, 'pg_restore', '-h', '127.0.0.1', '-U', op, '-d', dst, '--single-transaction', '--exit-on-error'], dump)
        restored = j(dst, fn_sql)
        self.assertTrue(all(r['owner'] == op for r in restored))  # el fallo observado: dueño = operador
        self.assertTrue(compare_acl_sets(inv_fn, strip(restored), ('schema', 'signature'), decode))
        self.assertTrue(compare_acl_sets(inv_db, j(dst, db_sql), ('owner',), decode))
        # Rechazos del planificador.
        bad = copy.deepcopy(restored); bad[0]['owner'] = 'supabase_admin'
        with self.assertRaises(ValueError): plan_extension_function_owner_recovery(inv_fn, bad, op)
        with self.assertRaises(ValueError): plan_extension_function_owner_recovery(inv_fn[1:], restored, op)
        bad = copy.deepcopy(restored); bad[0]['extension'] = None
        with self.assertRaises(ValueError): plan_extension_function_owner_recovery(inv_fn, bad, op)
        bad = copy.deepcopy(inv_db); bad[0]['acl'] = bad[0]['acl'].replace('authenticated=C/postgres', 'authenticated=C/supabase_admin')
        with self.assertRaises(ValueError): plan_database_acl_recovery(bad, j(dst, db_sql), decode)
        # Caso real: se repone desde el inventario y coincide EXACTAMENTE como conjunto.
        plan = plan_extension_function_owner_recovery(inv_fn, restored, op)
        self.assertEqual(plan['change_count'], len(restored))
        q(dst, 'begin; set local search_path=pg_catalog;\n' + plan['sql'] + '\ncommit;')
        q(dst, plan_database_acl_recovery(inv_db, j(dst, db_sql), decode)['sql'])
        self.assertEqual(compare_acl_sets(inv_fn, strip(j(dst, fn_sql)), ('schema', 'signature'), decode), [])
        self.assertEqual(compare_acl_sets(inv_db, j(dst, db_sql), ('owner',), decode), [])
        # Un grant extra o faltante después de reponer se detecta.
        q(dst, f'grant create on database {dst} to anon;')
        self.assertEqual([d['reason'] for d in compare_acl_sets(inv_db, j(dst, db_sql), ('owner',), decode)], ['ACL_ENTRIES_DIFFER'])
        q(dst, f'revoke create on database {dst} from anon; revoke create on database {dst} from authenticated;')
        self.assertEqual([d['reason'] for d in compare_acl_sets(inv_db, j(dst, db_sql), ('owner',), decode)], ['ACL_ENTRIES_DIFFER'])
        q(dst, "grant execute on function inv.armor(bytea) to anon;")
        self.assertEqual([d['reason'] for d in compare_acl_sets(inv_fn, strip(j(dst, fn_sql)), ('schema', 'signature'), decode)], ['ACL_ENTRIES_DIFFER'])
        self.sql(f'drop database {src}; drop database {dst};')

    def test_real_image_config_loads_supautils_and_default_config_does_not(self):
        from verificacion_restauracion_local import PLATFORM_SETTINGS_SQL, compare_platform_settings
        img = 'docker.io/supabase/postgres@sha256:5a4314708484bec672de2c09653a5c01fb1c84a998564ac231b0325e2238ed5b'
        out = {}
        for mode, args in (('imagen', ['postgres', '-D', '/etc/postgresql', '-c', 'cron.launch_active_jobs=off']), ('sin_config', ['postgres'])):
            n = 'cercly-cfg-' + mode.replace('_', '') + '-' + uuid.uuid4().hex[:6]
            self.podman(['run', '-d', '--rm', '--pull=never', '--network', 'none', '--log-driver=none', '--name', n, '-e', 'POSTGRES_HOST_AUTH_METHOD=trust', img, *args])
            try:
                for _ in range(120):
                    if subprocess.run(['podman', '--remote=false', 'exec', n, 'pg_isready', '-h', '127.0.0.1', '-U', 'supabase_admin'], capture_output=True, env=self.env).returncode == 0: break
                    time.sleep(.5)
                psql = lambda q: subprocess.run(['podman', '--remote=false', 'exec', '-i', n, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', 'supabase_admin', '-d', 'postgres', '--set=ON_ERROR_STOP=1'], input=q.encode(), capture_output=True, env=self.env)
                out[mode] = json.loads(psql(PLATFORM_SETTINGS_SQL).stdout.decode().strip())
                setup = psql("create schema if not exists storage; create table if not exists storage.objects(id int); alter table storage.objects owner to supabase_storage_admin; alter table storage.objects enable row level security; grant usage on schema storage to postgres; grant select on storage.objects to postgres;")
                self.assertEqual(setup.returncode, 0, setup.stderr.decode())
                r = psql("set role postgres; begin; create policy cercly_qa_probe on storage.objects as restrictive for update to authenticated using (true); rollback;")
                out[mode + '_policy_ok'] = r.returncode == 0
            finally:
                subprocess.run(['podman', '--remote=false', 'stop', '--time', '2', n], capture_output=True, env=self.env)
        self.assertTrue(out['imagen_policy_ok'])
        self.assertFalse(out['sin_config_policy_ok'])
        self.assertTrue(compare_platform_settings(out['imagen'], out['sin_config'])[0])
        self.assertEqual(compare_platform_settings(out['imagen'], out['imagen'])[0], [])

    def test_real_preexisting_data_projection(self):
        from verificacion_restauracion_local import (PREEXISTING_COLUMNS_SQL, projected_fingerprint_sql, added_columns_nonnull_sql,
                                                     compare_preexisting_data)
        db = 'proj_' + uuid.uuid4().hex[:6]
        self.sql(f'create database {db};')
        q = lambda text: json.loads(self.podman(['exec', '-i', self.name, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', 'supabase_admin', '-d', db,
                                                  '--set=ON_ERROR_STOP=1'], text.encode()).decode().strip().splitlines()[-1]) if text.strip().startswith(('select', 'begin', 'set')) else \
            self.podman(['exec', '-i', self.name, 'psql', '-X', '-qAt', '-h', '127.0.0.1', '-U', 'supabase_admin', '-d', db, '--set=ON_ERROR_STOP=1'], text.encode())
        def scenario(change):
            q("drop table if exists public.p; create table public.p(id int, v float8, t text); insert into public.p values (1, 0.1::float8+0.2::float8, 'a'), (2, -0.5817653, null);")
            cols = q(PREEXISTING_COLUMNS_SQL); before = q('begin; ' + projected_fingerprint_sql(cols) + ' commit;')
            q(change)
            after_cols = q(PREEXISTING_COLUMNS_SQL)
            names = {(t['schema'], t['name']) for t in after_cols}
            from verificacion_restauracion_local import tables_keeping_columns
            after = q('begin; ' + projected_fingerprint_sql(tables_keeping_columns(cols, after_cols)) + ' commit;')
            idx = {(t['schema'], t['name']): [c[0] for c in t['columns']] for t in after_cols}
            nonnull = {}
            for t in cols:
                added = [c for c in idx.get((t['schema'], t['name']), []) if c not in [x[0] for x in t['columns']]]
                if added: nonnull[t['schema'] + '.' + t['name']] = q(added_columns_nonnull_sql(t, added))
            return reasons(compare_preexisting_data(cols, after_cols, before, after, nonnull))
        self.assertEqual(scenario('alter table public.p add column nueva timestamptz, add column otra bytea;'), [])
        self.assertEqual(scenario("alter table public.p add column bandera boolean not null default false;"), ['ADDED_COLUMNS_POPULATED_IN_EXISTING_ROWS'])
        self.assertEqual(scenario("update public.p set v = 0.3 where id = 1;"), ['PREEXISTING_VALUES_OR_ROWS_CHANGED'])
        self.assertEqual(scenario("delete from public.p where id = 2;"), ['PREEXISTING_VALUES_OR_ROWS_CHANGED'])
        self.assertEqual(scenario("insert into public.p values (3, 1, 'c');"), ['PREEXISTING_VALUES_OR_ROWS_CHANGED'])
        self.assertEqual(scenario("alter table public.p drop column t;"), ['PREEXISTING_COLUMNS_CHANGED'])
        self.assertEqual(scenario("alter table public.p alter column v type numeric;"), ['PREEXISTING_COLUMNS_CHANGED'])
        self.assertEqual(scenario("drop table public.p;"), ['TABLE_REMOVED'])
        self.sql(f'drop database {db};')

    def test_real_probes_clean_fixture(self):
        probes, targets = self.probes()
        exposure = self.qa(self.sql_json(EXPOSURE_SQL))
        self.assertEqual(evaluate_exposure(exposure)[0], [])
        self.assertEqual(evaluate_probes(probes, exposure, targets['anon']), [])
        self.assertEqual(self.result(probes, 'owner', 'notas', 'select'), 'rows:2')
        self.assertEqual(self.result(probes, 'owner', 'notas', 'update'), 'rows:2')
        self.assertEqual(self.result(probes, 'stranger', 'notas', 'select'), 'rows:0')
        self.assertEqual(self.result(probes, 'stranger', 'notas', 'update'), 'rows:0')
        self.assertEqual(self.result(probes, 'stranger', 'notas', 'delete'), 'rows:0')
        self.assertEqual(self.result(probes, 'anon', 'notas', 'select'), 'rows:0')
        self.assertEqual(self.result(probes, 'anon', 'notas', 'delete'), 'denied')
        self.assertEqual(self.result(probes, 'anon', 'publica', 'select'), 'rows:1')
        self.assertEqual(self.result(probes, 'anon', 'secreta', 'select'), 'denied')
        # Todo terminó en rollback: los datos siguen intactos.
        self.assertEqual(self.sql('select count(*) from qa_pub.notas;'), '3')
        self.assertEqual(self.sql("select string_agg(texto,',' order by id) from qa_pub.notas;"), 'a,b,c')

    def test_real_permissive_policy_detected_and_reverted(self):
        before = self.sql_json(ALL_DATA_FINGERPRINT_SQL)
        self.sql("create policy anon_borra on qa_pub.publica for delete to anon using (true); grant delete on qa_pub.publica to anon;")
        try:
            probes, targets = self.probes()
            exposure = self.qa(self.sql_json(EXPOSURE_SQL))
            failures = evaluate_probes(probes, exposure, targets['anon'])
            self.assertIn({'principal': 'anon', 'object': 'qa_pub.publica', 'action': 'delete',
                           'reason': 'WRITE_ON_EXISTING_ROWS_ALLOWED', 'rows': 1}, failures)
            self.assertEqual(self.sql('select count(*) from qa_pub.publica;'), '1')
        finally:
            self.sql("drop policy anon_borra on qa_pub.publica; revoke delete on qa_pub.publica from anon;")
        self.assertEqual(before, self.sql_json(ALL_DATA_FINGERPRINT_SQL))

    def test_real_stranger_policy_leak_detected(self):
        self.sql("create policy todos_editan on qa_pub.notas for update to authenticated using (true);")
        try:
            probes, targets = self.probes()
            failures = evaluate_probes(probes, self.qa(self.sql_json(EXPOSURE_SQL)), targets['anon'])
            leaks = [f for f in failures if f['principal'] == 'stranger']
            self.assertEqual([(f['action'], f['reason'], f['rows']) for f in leaks], [('update_blind', 'WRITE_ON_EXISTING_ROWS_ALLOWED', 3)])
            self.assertEqual(self.result(probes, 'stranger', 'notas', 'update'), 'rows:0')  # set c=c también exige SELECT
            self.assertEqual(self.sql("select string_agg(texto,',' order by id) from qa_pub.notas;"), 'a,b,c')
        finally:
            self.sql("drop policy todos_editan on qa_pub.notas;")

    def test_real_exposure_rules(self):
        self.sql("create table qa_pub.sin_rls(id int); grant select on qa_pub.sin_rls to anon; grant truncate on qa_pub.publica to authenticated; create view qa_pub.v as select 1 x; grant select on qa_pub.v to anon;")
        try:
            got = reasons(evaluate_exposure(self.qa(self.sql_json(EXPOSURE_SQL)))[0])
            self.assertEqual(got, ['EXPOSED_TABLE_WITHOUT_RLS', 'EXPOSED_VIEW_WITHOUT_SECURITY_INVOKER', 'TRUNCATE_BYPASSES_RLS'])
            self.sql("alter view qa_pub.v set (security_invoker=true);")
            self.assertNotIn('EXPOSED_VIEW_WITHOUT_SECURITY_INVOKER', reasons(evaluate_exposure(self.qa(self.sql_json(EXPOSURE_SQL)))[0]))
        finally:
            self.sql("drop table qa_pub.sin_rls; drop view qa_pub.v; revoke truncate on qa_pub.publica from authenticated;")

    def test_vacuous_control_detected_for_user_without_rows(self):
        original = self.owner
        self.__class__.owner = str(uuid.uuid4())  # usuario sin ninguna fila propia
        try:
            probes, targets = self.probes()
            self.assertIn('POSITIVE_CONTROL_VACUOUS', reasons(evaluate_probes(probes, self.qa(self.sql_json(EXPOSURE_SQL)), targets['anon'])))
        finally:
            self.__class__.owner = original


if __name__ == '__main__':
    result = unittest.main(verbosity=2, exit=False).result
    sys.exit(0 if result.wasSuccessful() else 1)
