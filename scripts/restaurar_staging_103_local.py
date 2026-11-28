#!/usr/bin/env python3
"""Restauración local aislada (podman --network none) del respaldo cifrado de Staging 1.0.3.

Herramienta de verificación. Requiere autorización expresa. No exporta ni
conecta a bases remotas: el ensayo del lote de migraciones ocurre solo en el
contenedor local desechable. El resultado nunca autoriza migraciones remotas.

Entradas (sin rutas privadas ni credenciales en el código):
  CERCLY_RESTORE_BACKUP_ROOT  carpeta privada que contiene los respaldos de Staging
  --backup                    respaldo concreto (*-103) dentro de esa carpeta
  --private-dir               carpeta privada en /run/user/<uid> con 'cifrado' y 'remote_privileges.json'
  --approved-plan             plan SQL; debe ser idéntico a su reconstrucción desde el commit base
"""
import argparse,hashlib,json,os,pathlib,re,shutil,subprocess,sys,tarfile,tempfile,time,uuid
SCRIPTS=pathlib.Path(__file__).resolve().parent
ROOT=SCRIPTS.parent
sys.path.insert(0,str(SCRIPTS))
from clasificar_acl_relaciones_local import classify_null_acl_representation,relation_acl_decode_query,verify_reviewed_representation
from recuperar_acl_relaciones_local import plan_postgis_acl_recovery
from comparar_columnas_respaldo import compare_logical_columns,compare_check_array_cast
from comparar_funciones_respaldo import compare_functions,function_acl_decode_query
from cercly_backup_catalog import QUERIES,wrapped,ident,fingerprint
from comparar_esquemas_respaldo import acl_decode_query,compare_schemas,public_schema_details,literal
from recuperar_acl_esquemas_local import plan_graphql_acl_recovery
from recuperar_propietarios_relaciones_local import plan_relation_owner_recovery,compare_relations
from verificacion_restauracion_local import (STAGING_103_ALLOWED,STAGING_103_PLAN_BASE,compare_sequences,
    sequence_state_sql,build_staging_103_plan,verify_rehearsal_output,verify_migration_history,
    verify_recorded_statements,EXPOSURE_SQL,evaluate_exposure,targets_sql,probe_sql,evaluate_probes,
    compare_visibility,summarize_probes,check_tap,ALL_DATA_FINGERPRINT_SQL,build_production_103_plan,
    verify_recorded_cli_statements,PRODUCTION_103_REMAINING,PRODUCTION_103_MARKER,compare_privilege_detail,
    fingerprint_breakdown_sql,data_fingerprint_sql,FINGERPRINT_EXTRA_FLOAT_DIGITS,
    plan_extension_function_owner_recovery,plan_database_acl_recovery,compare_acl_sets,check_approved_exposure,
    PLATFORM_SETTINGS_SQL,platform_setting_overrides,compare_platform_settings,
    PREEXISTING_COLUMNS_SQL,projected_fingerprint_sql,added_columns_nonnull_sql,compare_preexisting_data,tables_keeping_columns,
    CLEAN_TRUNCATE_TARGETS_SQL,migration_seed_statements,clean_truncate_sql,extract_harness_setup,
    NEW_FEATURE_SUITES_103,tap_signature,evaluate_before_after,CHANNELS_ON_PREFIX,CHANNEL_DIAGNOSTIC_SUITES,
    COMMERCIAL_RLS_SQL,evaluate_channel_diagnostic,proximity_variant,evaluate_option_a)
IMAGE='public.ecr.aws/supabase/postgres@sha256:0450166354dc9c1d25f0322ac8b580774d4fb0184d2b087f6e4fe9499c66cf53'
# Suites que dependen de migraciones EXCLUIDAS del lote; no aplican a este estado.
EXCLUDED_SUITES={'monetizacion_difusion_test.sql':'20261126022222 excluida',
                 'monetizacion_play_puerta_licencia_test.sql':'20261126122041/20261128085703 excluidas'}
# Una única afirmación lee el esquema de difusión excluido. Se sustituye por la
# afirmación más estricta que el propio plan exige: que el esquema NO exista.
SUITE_ADAPTATIONS={}  # Las suites se ejecutan sin modificar.
parser=argparse.ArgumentParser(description='Restauración local aislada de un respaldo cifrado existente; sin conexiones a Supabase.')
parser.add_argument('--ejecutar-restauracion-local', action='store_true', help='Solo usar tras autorización explícita del propietario')
parser.add_argument('--diagnosticar-esquemas',action='store_true',help='Detenerse tras comparar esquemas y guardar diagnóstico cifrado; no certificar recuperación completa')
parser.add_argument('--recuperar-acl-archivadas',action='store_true',help='Solo en destino aislado: reponer los grants GraphQL originales del inventario validado; no conceder otros')
parser.add_argument('--recuperar-propietarios-archivados',action='store_true',help='Solo en destino aislado: recuperar los propietarios archivados de los siete miembros de extensiones revisados; verificar después ACL y políticas completas')
parser.add_argument('--backup',required=True,type=pathlib.Path)
parser.add_argument('--private-dir',required=True,type=pathlib.Path)
parser.add_argument('--approved-plan',required=True,type=pathlib.Path)
parser.add_argument('--recuperar-inventario-privilegios',action='store_true',help='Solo en destino aislado: reponer dueños de funciones de extensiones creadas por el operador y la ACL de base, exclusivamente desde el inventario archivado; exigir igualdad exacta')
parser.add_argument('--diagnostico-canales',action='store_true',help='Solo en la base limpia local: si los problemas son exactamente las 4 suites de canales, repetirlas con canales encendidos dentro de una transacción con rollback y aplicar el criterio aprobado')
parser.add_argument('--entorno',choices=('staging','produccion'),default='staging',help='Perfil del respaldo; el ensayo siempre es local')
args=parser.parse_args()
PROFILES={
 'staging':dict(ref='dlajxviqhkdcqnmczhvr',bundle='staging-database-bundle.tar.gpg',cred_prefix='cercly-staging-103-',
   allowed=STAGING_103_ALLOWED,marker='CERCly_51_PASS',image=IMAGE,fingerprint_efd_required=False,
   build=lambda prior,read:build_staging_103_plan(prior,list(STAGING_103_ALLOWED),read),
   recorded=lambda rows,read:verify_recorded_statements(rows,read,STAGING_103_ALLOWED)),
 'produccion':dict(ref='aimubazregckmjchnszf',bundle='production-database-bundle.tar.gpg',cred_prefix='cercly-prod-103-',
   allowed=PRODUCTION_103_REMAINING,marker=PRODUCTION_103_MARKER,fingerprint_efd_required=True,image='docker.io/supabase/postgres@sha256:5a4314708484bec672de2c09653a5c01fb1c84a998564ac231b0325e2238ed5b',
   build=build_production_103_plan,
   recorded=lambda rows,read:verify_recorded_cli_statements(rows,read,PRODUCTION_103_REMAINING))}
PROFILE=PROFILES[args.entorno]
REF=PROFILE['ref'];ALLOWED=PROFILE['allowed']
if not args.ejecutar_restauracion_local:parser.error('Falta autorización operativa explícita; no se descifra el respaldo')
backup_root=os.environ.get('CERCLY_RESTORE_BACKUP_ROOT')
if not backup_root:parser.error('Definir CERCLY_RESTORE_BACKUP_ROOT con la carpeta privada de respaldos')
RUN_DIR=pathlib.Path('/run/user')/str(os.getuid())
DEST=args.backup.resolve()
CIPHER_FILE=args.private_dir.resolve()/'cifrado'
assert DEST.parent==pathlib.Path(backup_root).resolve() and DEST.name.endswith('-103')
assert DEST.stat().st_mode&0o077==0 and DEST.stat().st_uid==os.getuid()
assert CIPHER_FILE.is_relative_to(RUN_DIR) and CIPHER_FILE.parent.name.startswith(PROFILE['cred_prefix'])
assert CIPHER_FILE.stat().st_mode&0o077==0 and CIPHER_FILE.stat().st_uid==os.getuid()
EXPECTED_SHA256=json.loads((DEST/'verification-report.json').read_text())['encrypted_sha256']
FINAL=DEST/PROFILE['bundle']
os.umask(0o077)
env={k:v for k,v in os.environ.items() if k not in ['CONTAINER_HOST','CONTAINER_CONNECTION','DOCKER_HOST','PGPASSWORD','PGSERVICE','PGSERVICEFILE','PGPASSFILE']}
name='cercly-staging-restore-'+uuid.uuid4().hex[:10]
operator='cercly_restore_operator_'+uuid.uuid4().hex[:8]
started=False;scratch=None;stage='cipher_integrity';checks=[]
attempt_id=time.strftime('%Y%m%dT%H%M%SZ',time.gmtime())+'-'+uuid.uuid4().hex[:8]
class Failure(Exception):
 def __init__(self,category,exit_code=None,sqlstate=None,error_bytes=None):
  super().__init__(category);self.exit_code=exit_code;self.sqlstate=sqlstate;self.error_bytes=error_bytes
def run(args,data=None,timeout=180):
 r=subprocess.run(['podman','--remote=false',*args],input=data,capture_output=True,env=env,timeout=timeout)
 if r.returncode:
  message=r.stderr.lower()
  reason='PERMISSION_DENIED' if b'permission denied' in message else 'EXTENSION_OR_PLATFORM_MISMATCH' if b'extension' in message or b'pg_cron' in message else 'LOCAL_RESTORE_COMMAND_FAILED'
  templates=[(b'already exists','OBJECT_ALREADY_EXISTS'),
             (b'must be superuser','SUPERUSER_REQUIRED'),
             (b'must be owner','OBJECT_OWNER_REQUIRED'),
             (b'is not available','EXTENSION_OR_FEATURE_UNAVAILABLE'),
             (b'could not access file','EXTENSION_LIBRARY_UNAVAILABLE'),
             (b'violates foreign key','FOREIGN_KEY_VIOLATION'),
             (b'duplicate key','DUPLICATE_KEY'),
             (b'unrecognized configuration parameter','UNSUPPORTED_CONFIGURATION'),
             (b'role ', 'ROLE_OR_OWNERSHIP_ERROR')]
  for fragment,category in templates:
   if fragment in message:reason=category;break
  state=re.search(rb'(?:ERROR|FATAL):\s+([A-Z0-9]{5})\b',r.stderr)
  raise Failure(reason,r.returncode,state.group(1).decode() if state else None,r.stderr)
 return r.stdout
def sql(query,db='cercly_restore',user=None,verbose=False):
 verbosity=['--set=VERBOSITY=default'] if verbose else ['--set=VERBOSITY=sqlstate','--set=SHOW_CONTEXT=never']
 return run(['exec','-i',name,'psql','-X','-qAt','-h','127.0.0.1','-U',user or operator,'-d',db,'--set=ON_ERROR_STOP=1',*verbosity],query.encode()).decode().strip()
def sql_json(query):
 return json.loads(sql(query).splitlines()[-1])
def cipher(request):
 op=request['operation']
 if op == 'stop':
  return
 args=['gpg','--batch','--no-tty','--pinentry-mode','loopback','--no-symkey-cache',
       '--passphrase-fd','0','--output',request['target']]
 args+=['--decrypt'] if op=='decrypt' else ['--symmetric','--cipher-algo','AES256']
 with CIPHER_FILE.open('rb') as phrase:
  result=subprocess.run(args+[request['source']],stdin=phrase,capture_output=True,timeout=90)
 if result.returncode:raise Failure('CIPHER_'+op.upper()+'_FAILED')
def fail(category,detail=None):raise Failure(category,error_bytes=json.dumps(detail,indent=2,default=str).encode() if detail is not None else None)
def verify(condition,label,detail=None):
 checks.append({'check':label,'passed':bool(condition)})
 if not condition:fail('CHECK_FAILED_'+label.upper(),detail)
def git(*a):
 return subprocess.run(['git','-C',str(ROOT),*a],capture_output=True,text=True,check=True).stdout
def read_base_migration(version):
 paths=[p for p in git('ls-tree','-r','--name-only',STAGING_103_PLAN_BASE,'supabase/migrations/').splitlines() if pathlib.Path(p).name.startswith(version+'_')]
 if len(paths)!=1:raise ValueError('MIGRATION_NOT_UNIQUE_IN_BASE')
 return pathlib.Path(paths[0]).stem.split('_',1)[1],git('show',STAGING_103_PLAN_BASE+':'+paths[0])
DETAIL_SQL={
 'database_acl':"select pg_get_userbyid(datdba) owner,datacl::text acl from pg_database where datname=current_database()",
 'all_function_acl':"select n.nspname schema,p.oid::regprocedure::text signature,pg_get_userbyid(p.proowner) owner,p.proacl::text acl,(select e.extname from pg_depend d join pg_extension e on e.oid=d.refobjid where d.classid='pg_proc'::regclass and d.objid=p.oid and d.refclassid='pg_extension'::regclass and d.deptype='e') extension from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname !~ '^pg_' and n.nspname<>'information_schema' order by 1,2"}
def privilege_detail_diff(differing):
 detail={'differing_scopes':differing}
 if differing and 'privilege_detail' in source:
  restored_detail={k:json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(q)+' commit;')) for k,q in DETAIL_SQL.items()}
  diff=compare_privilege_detail(source['privilege_detail'],restored_detail)
  detail['detail']=diff
  fn=diff.get('functions',{})
  summary={'database_acl_differs':'database_acl' in diff,'functions_missing':len(fn.get('missing',[])),'functions_extra':len(fn.get('extra',[])),
   'function_owner_differs':len(fn.get('owner',[])),'function_acl_differs':len(fn.get('acl',[])),
   'owner_pairs':sorted({(x['source'],'operador_temporal' if x['restored']==operator else x['restored'],x['extension']) for x in fn.get('owner',[])}),
   'acl_by_extension':sorted({(x['extension'] or '-') for x in fn.get('acl',[])})}
  print('Detalle de privilegios:',json.dumps(summary,ensure_ascii=False),flush=True)
 return detail
def rls_probes(stranger_sub,owner_sub):
 exposure=sql_json(EXPOSURE_SQL)
 targets={role:sql_json(targets_sql(role)) for role in ('anon','authenticated')}
 claims={'anon':literal(json.dumps({'role':'anon'})),
  'stranger':literal(json.dumps({'sub':stranger_sub,'role':'authenticated','aud':'authenticated'})),
  'owner':"(select jsonb_build_object('sub',u.id,'role','authenticated','aud','authenticated','email',u.email,'app_metadata',coalesce(u.raw_app_meta_data,'{}'::jsonb),'user_metadata',coalesce(u.raw_user_meta_data,'{}'::jsonb))::text from auth.users u where u.id="+literal(owner_sub)+"::uuid)"}
 probes={p:sql_json(probe_sql(role,claims[p],targets[role])) for p,role in (('anon','anon'),('stranger','authenticated'),('owner','authenticated'))}
 return exposure,targets,probes
try:
 report=json.loads((DEST/'verification-report.json').read_text())
 report.pop('go_for_remote_migrations',None)
 report.update({'acl_recovery_grants_applied':0,'archived_schema_acl_verified':False,'role_context_matches':None,'recovery_complete':False,'relation_owner_changes_applied':0,'local_restore_checks_passed':False})
 verify(report['project_ref']==REF and report['export']=='PASS','source_project_and_export')
 verify(hashlib.sha256(FINAL.read_bytes()).hexdigest()==EXPECTED_SHA256==report['encrypted_sha256'],'original_sha256')
 verify(git('status','--porcelain','--','supabase/')=='' and git('diff','--name-only',STAGING_103_PLAN_BASE,'HEAD','--','supabase/')=='','supabase_tree_equals_plan_base')
 scratch=pathlib.Path(tempfile.mkdtemp(prefix='cercly-staging-restore-',dir=str(RUN_DIR)))
 plain=scratch/'bundle.tar'
 cipher({'operation':'decrypt','source':str(FINAL),'target':str(plain)})
 with tarfile.open(plain) as t:
  expected={'database.dump','roles-no-passwords.sql','snapshot-catalog.json','snapshot-data.json','manifest.json'}
  members=t.getmembers();verify(len(members)==len(expected) and {x.name for x in members}==expected and all(x.isfile() for x in members),'decrypted_bundle_members')
  for member in members:
   p=scratch/member.name
   with p.open('xb') as f:os.chmod(p,0o600);shutil.copyfileobj(t.extractfile(member),f)
 manifest=json.loads((scratch/'manifest.json').read_text());verify(manifest['project_ref']==REF,'bundle_project')
 for i,(path,digest) in enumerate(manifest['files'].items(),1):verify(hashlib.sha256((scratch/path).read_bytes()).hexdigest()==digest,'component_sha256_'+str(i))
 source=json.loads((scratch/'snapshot-catalog.json').read_text());source_data=json.loads((scratch/'snapshot-data.json').read_text())
 print('Integridad del respaldo cifrado y del bundle descifrado: PASS',flush=True)
 stage='approved_plan_reconstruction'
 source_versions=[m['version'] for m in source['migrations']]
 plan=args.approved_plan.read_text()
 rebuilt=PROFILE['build'](source_versions,read_base_migration)
 verify(plan==rebuilt,'approved_plan_equals_reconstruction_from_base')
 report['approved_plan_sha256']=hashlib.sha256(plan.encode()).hexdigest()
 stage='local_instance_start'
 def wait_ready(container):
  for _ in range(120):
   r=subprocess.run(['podman','--remote=false','exec',container,'pg_isready','-h','127.0.0.1','-U','supabase_admin'],capture_output=True,env=env)
   if r.returncode==0:return
   time.sleep(.5)
  fail('LOCAL_POSTGRES_START_TIMEOUT')
 # Fase 1: restaurar y verificar con la configuración simple. Fase 2 (más abajo):
 # reiniciar el MISMO directorio de datos (en RAM) con la configuración de plataforma.
 pgdata=scratch/'pgdata';pgdata.mkdir(mode=0o700)
 mounts=['-v',str(scratch)+':/backup:ro,Z','-v',str(pgdata)+':/var/lib/postgresql/data:Z']
 run(['run','-d','--rm','--pull=never','--log-driver=none','--network','none','--name',name,*mounts,
  '-e','POSTGRES_HOST_AUTH_METHOD=trust',PROFILE['image'],
  'postgres','-c','cron.database_name=cercly_restore','-c','cron.launch_active_jobs=off','-c','logging_collector=off','-c','log_min_error_statement=panic']);started=True
 wait_ready(name)
 verify(run(['inspect',name,'--format','{{.HostConfig.NetworkMode}}']).strip()==b'none','network_none')
 stage='restore_roles_prepare.bootstrap_identity'
 verify(sql("select rolsuper from pg_roles where rolname=current_user;",db='postgres',user='supabase_admin')=='t','bootstrap_superuser')
 stage='restore_roles_prepare.create_local_operator'
 sql('create role '+ident(operator)+' login superuser;',db='postgres',user='supabase_admin')
 verify(sql("select current_user = '"+operator+"' and rolsuper from pg_roles where rolname=current_user;",db='postgres')=='t','local_maintenance_operator')
 stage='restore_roles_prepare.inventory'
 present={x['rolname'] for x in json.loads(sql(wrapped("select rolname from pg_roles where rolname !~ '^pg_'"),db='postgres'))}
 source_roles={x['rolname'] for x in source['roles']}
 verify(operator not in source_roles,'maintenance_role_not_in_source')
 stage='restore_roles_prepare.create_missing_roles'
 for role in sorted(source_roles-present):sql('create role '+ident(role)+';',db='postgres')
 stage='restore_roles_prepare.create_database'
 verify(source.get('database_owner') in source_roles,'database_owner_in_source_roles')
 sql('create database cercly_restore with template template0 owner '+ident(source['database_owner'])+';',db='postgres')
 verify(sql("select datdba::regrole::text from pg_database where datname=current_database();")==source['database_owner'],'restored_database_owner_exact')
 verify(sql("select current_setting('cron.launch_active_jobs'), current_setting('server_version_num');")=='off|'+source['server_version'],'cron_disabled_and_database_version')
 stage='database_restore'
 restored_sql=subprocess.run(['pg_restore','--file=-',str(scratch/'database.dump')],capture_output=True,timeout=180)
 if restored_sql.returncode:
  raise Failure('LOCAL_ARCHIVE_CONVERSION_FAILED',error_bytes=restored_sql.stderr)
 try:
  run(['exec','-i',name,'psql','-X','-q','-h','127.0.0.1','-U',operator,'-d','cercly_restore','-v','ON_ERROR_STOP=1','--single-transaction'],restored_sql.stdout)
 finally:
  del restored_sql
 verify(True,'pg_restore_completed')
 print('pg_restore completó la transacción en PostgreSQL local sin red',flush=True)
 stage='restore_roles_apply'
 roles_sql=(scratch/'roles-no-passwords.sql').read_text()
 pattern=r'^CREATE ROLE ((?:"(?:[^"\n]|"")*"|[A-Za-z_][A-Za-z_0-9$]*));\s*$'
 matches=list(re.finditer(pattern,roles_sql,re.MULTILINE))
 unquote=lambda x:x[1:-1].replace('""','"') if x.startswith('"') else x
 verify({unquote(x.group(1)) for x in matches}==source_roles,'role_file_coverage')
 roles_sql=re.sub(pattern,'',roles_sql,flags=re.MULTILINE)
 sql(roles_sql,db='postgres')
 stage='catalog_verification'
 restored={}
 for label,query in QUERIES.items():
  restored[label]=json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(query)+' commit;'))
 restored['roles']=[x for x in restored['roles'] if x['rolname']!=operator]
 role_context_matches=(source['roles']==restored['roles'] and source['memberships']==restored['memberships'])
 report['role_context_matches']=role_context_matches
 if args.recuperar_propietarios_archivados:
  stage='archived_relation_owner_recovery'
  verify(role_context_matches,'source_role_context_before_owner_recovery')
  member_query="select n.nspname schema,c.relname name,e.extname from pg_depend d join pg_class c on d.classid='pg_class'::regclass and d.objid=c.oid join pg_namespace n on n.oid=c.relnamespace join pg_extension e on d.refclassid='pg_extension'::regclass and d.refobjid=e.oid where d.deptype='e' order by 1,2"
  members=json.loads(sql(wrapped(member_query)))
  owner_plan=plan_relation_owner_recovery(source['relations'],restored['relations'],members,operator,source['extensions'],restored['extensions'])
  sql(owner_plan['sql'])
  report['relation_owner_changes_applied']=owner_plan['change_count']
  for label in ('relations','relation_acl','column_acl','policies'):
   restored[label]=json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(QUERIES[label])+' commit;'))
  verify(source['relations']==restored['relations'],'archived_relation_owner_recovery_exact')
  def normalized_relation_acl():
   raw_query="select n.nspname schema,c.relname name,pg_get_userbyid(c.relowner) owner,c.relacl::text raw_acl from pg_class c join pg_namespace n on n.oid=c.relnamespace"
   raw=json.loads(sql(wrapped(raw_query)))
   acl_comparison=classify_null_acl_representation(source['relations'],restored['relations'],source['relation_acl'],
      restored['relation_acl'],raw,lambda acl,owner,kind:json.loads(sql(relation_acl_decode_query(acl,owner,kind))))
   verify_reviewed_representation(acl_comparison)
   report['equivalent_default_acl_entries']=acl_comparison['representation_entry_count']
   return acl_comparison['restored_acl_normalized']
  if source['relation_acl']!=restored['relation_acl']:
   exact_acl=normalized_relation_acl()
   if source['relation_acl']!=exact_acl:
    acl=plan_postgis_acl_recovery(source['relations'],restored['relations'],source['relation_acl'],exact_acl,members,source['extensions'],restored['extensions'],role_context_matches=role_context_matches)
    sql(acl['sql'])
    restored['relation_acl']=json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(QUERIES['relation_acl'])+' commit;'))
    report['postgis_acl_grants_applied']=acl['grant_count']
    exact_acl=normalized_relation_acl()
   restored['relation_acl']=exact_acl
  verify(source['relation_acl']==restored['relation_acl'],'relation_acl_after_owner_recovery')
  verify(source['column_acl']==restored['column_acl'],'column_acl_after_owner_recovery')
  verify(source['policies']==restored['policies'],'policies_after_owner_recovery')
 acl_cache={}
 def decode_schema_acl(row):
  cache_key=(row['owner'],row['acl'])
  if cache_key not in acl_cache:
   acl_cache[cache_key]=json.loads(sql(acl_decode_query(row,source_roles)))
  return acl_cache[cache_key]
 if args.recuperar_acl_archivadas:
  stage='archived_schema_acl_recovery'
  verify(role_context_matches,'source_role_context_before_acl_recovery')
  plan_acl=plan_graphql_acl_recovery(source['schemas'],restored['schemas'],decode_schema_acl)
  sql(plan_acl['sql'])
  report['acl_recovery_grants_applied']=plan_acl['grant_count']
  acl_cache.clear()
  restored['schemas']=json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(QUERIES['schemas'])+' commit;'))
  verify(compare_schemas(source['schemas'],restored['schemas'],decode_schema_acl)['equivalent_catalog'],'archived_schema_acl_recovery_exact')
  report['archived_schema_acl_verified']=True
 stage='schema_comparison'
 schema_result=compare_schemas(source['schemas'],restored['schemas'],decode_schema_acl)
 schema_result['role_context_matches']=role_context_matches
 schema_result['source_database_owner_recorded']=True
 schema_result['restored_database_owner']=sql("select pg_get_userbyid(datdba) from pg_database where datname=current_database();")
 report['schema_summary']=schema_result['summary']
 schema_result['source_raw']=source['schemas'];schema_result['restored_raw']=restored['schemas']
 schema_result['source_roles']=source['roles'];schema_result['restored_roles']=restored['roles']
 schema_result['source_memberships']=source['memberships'];schema_result['restored_memberships']=restored['memberships']
 private_diff=scratch/'schema-comparison-private.json'
 private_diff.write_text(json.dumps(schema_result,indent=2)+'\n');os.chmod(private_diff,0o600)
 schema_diagnostic=DEST/('restore-diagnostic-'+attempt_id+'-schemas.gpg')
 cipher({'operation':'encrypt_diagnostic','source':str(private_diff),'target':str(schema_diagnostic)})
 if args.diagnosticar_esquemas:
  diagnostic={'attempt_id':attempt_id,'project_ref':REF,'original_sha256':EXPECTED_SHA256,
   'network':'none','pg_restore_completed':True,'full_validation_complete':False,
   'comparison_equivalent':schema_result['equivalent_catalog'],
   'summary':schema_result['summary'],'safe_details':public_schema_details(schema_result),
   'role_context_matches':role_context_matches,'source_database_owner_recorded':False,
   'restored_migrations_count':len(restored['migrations']),
   'migration_catalog_matches':source['migrations']==restored['migrations'],
   'encrypted_diagnostic':str(schema_diagnostic),
   'pending':['data fingerprints','functions','triggers','RLS','other ACL','sequences','source database-owner context']}
  (DEST/('schema-diagnostic-'+attempt_id+'.json')).write_text(json.dumps(diagnostic,indent=2)+'\n')
  print('SCHEMA_DIAGNOSTIC_COMPLETE; '+json.dumps(diagnostic,ensure_ascii=False),flush=True)
  sys.exit(0)
 stage='catalog_verification'
 for label in QUERIES:
  if label=='schemas':
   verify(schema_result['equivalent_catalog'],'catalog_schemas')
  elif label=='columns':
   verify(compare_logical_columns(source['columns'],restored['columns']),'catalog_visible_columns')
  elif label=='constraints' and len(source[label])==len(restored[label]) and all(a==b or compare_check_array_cast(a,b) for a,b in zip(source[label],restored[label])):
   verify(True,'catalog_constraints')
  elif label=='functions':
   function_result=compare_functions(source[label],restored[label],lambda raw:json.loads(sql(function_acl_decode_query(raw))))
   report['function_acl_reordered_only']=len(function_result['acl_reordered'])
   verify(function_result['equivalent'],'catalog_functions',{'catalog':label,'comparison':function_result})
  elif source[label]!=restored[label]:
   detail={'catalog':label,'source':source[label],'restored':restored[label]}
   if label=='relations':
    detail['comparison']=compare_relations(source[label],restored[label])
    detail['security_context']={key:{'source':source[key],'restored':restored[key]} for key in ('relation_acl','column_acl','policies')}
   checks.append({'check':'catalog_'+label,'passed':False})
   fail('CATALOG_MISMATCH_'+label.upper(),detail)
  else:verify(True,'catalog_'+label)
 stage='data_verification'
 efd=source.get('fingerprint_extra_float_digits')
 verify(efd in (None,FINGERPRINT_EXTRA_FLOAT_DIGITS) and (efd is not None or not PROFILE['fingerprint_efd_required']),'fingerprint_float_representation_exact')
 data_check_index=0
 for x in source['relations']:
  key=x['schema']+'.'+x['name']
  if key not in source_data:continue
  actual=json.loads(sql('begin read only; set local search_path=pg_catalog; '+data_fingerprint_sql(x['schema'],x['name'],efd)+' commit;'))
  data_check_index+=1
  if actual!=source_data[key]:
   cols=[c['attname'] for c in source['columns'] if c['schema']==x['schema'] and c['name']==x['name']]
   breakdown=json.loads(sql('begin read only; set local search_path=pg_catalog; '+fingerprint_breakdown_sql(x['schema'],x['name'],cols)+' commit;'))
   print('Huella distinta',key,'count_src/rest',source_data[key]['count'],actual['count'],'desglose_restaurado(hashes):',json.dumps(breakdown,ensure_ascii=False),flush=True)
   exact=json.loads(sql('begin read only; set local search_path=pg_catalog; set local extra_float_digits=3; '+fingerprint_breakdown_sql(x['schema'],x['name'],cols)+' commit;'))
   print('Huella exacta',key,'desglose_restaurado_efd3(hashes):',json.dumps(exact,ensure_ascii=False),flush=True)
  verify(actual==source_data[key],'data_fingerprint_'+str(data_check_index))
 verify(data_check_index==len(source_data),'all_archived_fingerprints')
 stage='sequences_verification'
 sequence_failures=compare_sequences(source['sequences'],restored['sequences'],source['sequence_state'],
   lambda s,n:json.loads(sql('begin read only; '+sequence_state_sql(s,n)+' commit;')))
 verify(not sequence_failures,'sequence_state_exact',{'failures':sequence_failures})
 if args.recuperar_inventario_privilegios:
  stage='archived_privilege_inventory_recovery'
  verify('privilege_detail' in source,'archived_privilege_inventory_present')
  fn_kind_sql=DETAIL_SQL['all_function_acl'].replace(" extension from pg_proc"," extension,p.prokind::text prokind from pg_proc")
  read=lambda q:json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(q)+' commit;'))
  decode=lambda raw:json.loads(sql(function_acl_decode_query(raw)))
  owner_plan_fn=plan_extension_function_owner_recovery(source['privilege_detail']['all_function_acl'],read(fn_kind_sql),operator)
  if owner_plan_fn['sql']:sql('begin; set local search_path=pg_catalog;\n'+owner_plan_fn['sql']+'\ncommit;')
  db_plan=plan_database_acl_recovery(source['privilege_detail']['database_acl'],read(DETAIL_SQL['database_acl']),decode)
  sql(db_plan['sql'])
  fn_diffs=compare_acl_sets(source['privilege_detail']['all_function_acl'],read(DETAIL_SQL['all_function_acl']),('schema','signature'),decode)
  verify(not fn_diffs,'archived_function_owner_and_acl_exact',{'differences':fn_diffs})
  db_diffs=compare_acl_sets(source['privilege_detail']['database_acl'],read(DETAIL_SQL['database_acl']),('owner',),decode)
  verify(not db_diffs,'archived_database_acl_exact',{'differences':db_diffs})
  report['archived_function_owner_changes_applied']=owner_plan_fn['change_count']
  report['archived_database_acl_grants_applied']=db_plan['grant_count']
 stage='effective_privileges_verification'
 privilege_sql=(SCRIPTS/'sql'/'privilegios_efectivos_restauracion.sql').read_text()
 privilege_rows=json.loads(sql('begin read only; set local search_path=pg_catalog; '+privilege_sql+' commit;'))
 privilege_ref=CIPHER_FILE.parent/'remote_privileges.json'
 if not privilege_ref.is_file():fail('REMOTE_PRIVILEGE_COMPARISON_NOT_AVAILABLE')
 source_privileges=json.loads(privilege_ref.read_text())
 verify(isinstance(source_privileges,list) and isinstance(privilege_rows,list),'privilege_fingerprint_shapes')
 key_of=lambda a:(a['scope'],a['kind'])
 src_map={key_of(a):a for a in source_privileges};dst_map={key_of(a):a for a in privilege_rows}
 privilege_differences=sorted(k for k in set(src_map)|set(dst_map) if src_map.get(k)!=dst_map.get(k))
 print('Comparación de privilegios:',json.dumps({'checks':sum(a['checked'] for a in privilege_rows if a['scope']=='effective'),
     'differing_scopes':privilege_differences},ensure_ascii=False),flush=True)
 verify(len(src_map)==len(source_privileges) and len(dst_map)==len(privilege_rows) and not privilege_differences,
   'role_effective_and_canonical_privileges',privilege_detail_diff(privilege_differences))
 report['effective_privilege_observations']=sum(a['checked'] for a in privilege_rows if a['scope']=='effective')
 stage='platform_config_restart'
 settings_ref_path=CIPHER_FILE.parent/'remote_settings.json'
 settings_ref=json.loads(settings_ref_path.read_text()) if settings_ref_path.is_file() else None
 verify(settings_ref is not None or args.entorno=='staging','platform_settings_reference_present')
 platform_args=['postgres','-D','/etc/postgresql','-c','cron.database_name=cercly_restore','-c','cron.launch_active_jobs=off','-c','logging_collector=off','-c','log_min_error_statement=panic']
 overrides=[]
 if settings_ref is not None:
  probe_name=name+'-probe'
  run(['run','-d','--rm','--pull=never','--log-driver=none','--network','none','--name',probe_name,'-e','POSTGRES_HOST_AUTH_METHOD=trust',PROFILE['image'],*platform_args])
  try:
   wait_ready(probe_name)
   image_defaults=json.loads(run(['exec','-i',probe_name,'psql','-X','-qAt','-h','127.0.0.1','-U','supabase_admin','-d','postgres'],PLATFORM_SETTINGS_SQL.encode()).decode().strip())
  finally:
   subprocess.run(['podman','--remote=false','stop','--time','2',probe_name],capture_output=True,env=env,timeout=30)
  overrides=[x for pair in platform_setting_overrides(settings_ref,image_defaults) for x in pair]
 run(['stop','--time','20',name]);started=False
 name=name+'-plataforma'
 run(['run','-d','--rm','--pull=never','--log-driver=none','--network','none','--name',name,*mounts,
  '-e','POSTGRES_HOST_AUTH_METHOD=trust',PROFILE['image'],*platform_args,*overrides]);started=True
 wait_ready(name)
 verify(run(['inspect',name,'--format','{{.HostConfig.NetworkMode}}']).strip()==b'none','network_none_platform')
 verify(sql("select current_setting('cron.launch_active_jobs');")=='off','cron_disabled_platform')
 if settings_ref is not None:
  local_settings=json.loads(sql(PLATFORM_SETTINGS_SQL,db='postgres',user='supabase_admin'))
  setting_problems,setting_tolerated=compare_platform_settings(settings_ref,local_settings)
  verify(not setting_problems,'platform_settings_equal_reference',{'problems':setting_problems})
  report['platform_settings_tolerated_non_enforcing']=setting_tolerated
 privilege_rows=json.loads(sql('begin read only; set local search_path=pg_catalog; '+privilege_sql+' commit;'))
 dst_map={key_of(a):a for a in privilege_rows}
 again=sorted(k for k in set(src_map)|set(dst_map) if src_map.get(k)!=dst_map.get(k))
 verify(not again,'privileges_identical_after_platform_restart',{'differing_scopes':again})
 stage='rls_behavior_before_migrations'
 users=set(sql_json("select coalesce(jsonb_agg(id::text),'[]'::jsonb) from auth.users;"))
 stranger_sub=str(uuid.uuid4())
 verify(stranger_sub not in users,'stranger_is_not_a_user')
 owner_sub=sql("""create or replace function pg_temp.cercly_owner() returns text language plpgsql as $$
declare f record; best text; best_n bigint:=0; r record;
begin
 for f in select n.nspname s,c.relname t,a.attname col from pg_constraint k join pg_class c on c.oid=k.conrelid
   join pg_namespace n on n.oid=c.relnamespace join pg_attribute a on a.attrelid=k.conrelid and a.attnum=k.conkey[1]
   where k.contype='f' and k.confrelid='auth.users'::regclass and cardinality(k.conkey)=1 and n.nspname not in ('auth','storage','realtime')
 loop
  for r in execute format('select %I::text u,count(*) n from %I.%I where %I is not null group by 1',f.col,f.s,f.t,f.col) loop
   if r.n>best_n or (r.n=best_n and r.u<best) then best:=r.u;best_n:=r.n; end if;
  end loop;
 end loop;
 return best;
end $$;
select coalesce(pg_temp.cercly_owner(),'');""")
 verify(owner_sub in users,'owner_control_user_exists')
 exposure,targets,probes_before=rls_probes(stranger_sub,owner_sub)
 exposure_failures,exposure_notes=evaluate_exposure(exposure)
 exposure_problems=check_approved_exposure(exposure,exposure_failures)
 verify(not exposure_problems,'rls_exposure_invariants_exactly_approved_findings',{'problems':exposure_problems,'failures':exposure_failures})
 probe_failures=evaluate_probes(probes_before,exposure,targets['anon'])
 verify(not probe_failures,'rls_behavior_anon_stranger_owner',{'failures':probe_failures,'summary':summarize_probes(probes_before)})
 report['rls_before']={'exposure':exposure_notes,'summary':summarize_probes(probes_before),
   'force_rls_tables':sum(1 for r in exposure if r['relkind'] in ('r','p') and r['force_rls'])}
 stage='clean_database_before_clone'
 sql("select count(pg_terminate_backend(pid)) from pg_stat_activity where datname='cercly_restore' and pid<>pg_backend_pid();\ncreate database cercly_limpia_antes with template cercly_restore;",db='postgres')
 catalog_before_lote={label:json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(q)+' commit;')) for label,q in QUERIES.items()}
 stage='migration_rehearsal_local'
 fingerprints_before_migrations=sql_json(ALL_DATA_FINGERPRINT_SQL)
 columns_before=sql_json(PREEXISTING_COLUMNS_SQL)
 projected_before=sql_json('begin read only; '+projected_fingerprint_sql(columns_before)+' commit;')
 migration_log=run(['exec','-i',name,'psql','-X','-qAt','-h','127.0.0.1','-U',operator,'-d','cercly_restore','-v','ON_ERROR_STOP=1'],plan.encode()).decode()
 verify(verify_rehearsal_output(migration_log,PROFILE['marker']),'migration_plan_rehearsal_marker_exact')
 after_versions=[x['version'] for x in sql_json("select coalesce(jsonb_agg(to_jsonb(x) order by version),'[]'::jsonb) from (select version from supabase_migrations.schema_migrations) x;")]
 verify(verify_migration_history(source_versions,after_versions,ALLOWED),'migration_history_base_plus_exact_lote')
 recorded=sql_json("select coalesce(jsonb_agg(to_jsonb(x) order by version),'[]'::jsonb) from (select version,name,statements from supabase_migrations.schema_migrations where version = any("+literal('{'+','.join(ALLOWED)+'}')+"::text[])) x;")
 verify(PROFILE['recorded'](recorded,read_base_migration),'recorded_statements_equal_base_files')
 fingerprints_after_migrations=sql_json(ALL_DATA_FINGERPRINT_SQL)
 changed=sorted(k for k in fingerprints_before_migrations if fingerprints_after_migrations.get(k)!=fingerprints_before_migrations[k])
 columns_after=sql_json(PREEXISTING_COLUMNS_SQL)
 present_after={(t['schema'],t['name']) for t in columns_after}
 projected_after=sql_json('begin read only; '+projected_fingerprint_sql(tables_keeping_columns(columns_before,columns_after))+' commit;')
 after_index={(t['schema'],t['name']):[c[0] for c in t['columns']] for t in columns_after}
 added_nonnull={}
 for t in columns_before:
  k=(t['schema'],t['name'])
  added=[c for c in after_index.get(k,[]) if c not in [x[0] for x in t['columns']]]
  if added:added_nonnull['.'.join(k)]=int(sql('begin read only; '+added_columns_nonnull_sql(t,added)+' commit;').splitlines()[-1])
 data_problems=compare_preexisting_data(columns_before,columns_after,projected_before,projected_after,added_nonnull)
 verify(not data_problems,'preexisting_public_auth_data_unchanged_by_migrations',{'problems':data_problems,'changed_raw':changed})
 report['tables_with_added_null_columns']=sorted(added_nonnull)
 report['migration_rehearsal']={'versions_after':len(after_versions),'new_tables':len(set(fingerprints_after_migrations)-set(fingerprints_before_migrations)),
   'preexisting_tables_changed_outside_public_auth':changed}
 stage='post_migration_rls'
 exposure2,targets2,probes_after=rls_probes(stranger_sub,owner_sub)
 exposure_failures,exposure_notes2=evaluate_exposure(exposure2)
 exposure_problems=check_approved_exposure(exposure2,exposure_failures)
 verify(not exposure_problems,'post_migration_rls_exposure_exactly_approved_findings',{'problems':exposure_problems,'failures':exposure_failures})
 probe_failures=evaluate_probes(probes_after,exposure2,targets2['anon'])
 verify(not probe_failures,'post_migration_rls_behavior',{'failures':probe_failures,'summary':summarize_probes(probes_after)})
 visibility_failures=compare_visibility(probes_before,probes_after,exposure,exposure2)
 verify(not visibility_failures,'post_migration_no_new_visibility_for_anon_or_stranger',{'failures':visibility_failures})
 report['rls_after']={'exposure':exposure_notes2,'summary':summarize_probes(probes_after)}
 stage='staging_functions_unchanged_by_lote'
 src_fn={(f['schema'],f['signature']):f for f in source['functions']}
 after_fn={(f['schema'],f['signature']):f for f in json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(QUERIES['functions'])+' commit;'))}
 for sig in ('staging.configurar_osm_pruebas_local(boolean,uuid)','staging.promover_establecimientos_osm(uuid)'):
  k=('staging',sig)
  same=k in src_fn and k in after_fn and hashlib.md5(src_fn[k]['definition'].encode()).hexdigest()==hashlib.md5(after_fn[k]['definition'].encode()).hexdigest()
  verify(same,'production_definition_kept_'+sig.split('(')[0].split('.')[1])
 harness_steps=extract_harness_setup(SCRIPTS/'test_supabase_security_local.py',ROOT)
 def build_clean(db,versions,expected_catalog):
  def q(text):return sql(text,db=db,verbose=True)
  def qj(text):return json.loads(q(text).splitlines()[-1])
  targets=qj(CLEAN_TRUNCATE_TARGETS_SQL)
  q('begin; '+clean_truncate_sql(targets)+' commit;')
  seed=0
  for version in versions:
   stmts=migration_seed_statements(read_base_migration(version)[1])
   if stmts:q('begin; set local search_path=public,extensions;\n'+';\n'.join(stmts)+';\ncommit;');seed+=len(stmts)
  catalog={label:json.loads(q('begin read only; set local search_path=pg_catalog; '+wrapped(x)+' commit;')) for label,x in QUERIES.items()}
  diff=sorted(label for label in QUERIES if catalog[label]!=expected_catalog[label])
  verify(not diff,'clean_structure_equals_copy_'+db,{'differing_catalogs':diff})
  for label,text,user in harness_steps:sql(text,db=db,user=user,verbose=True)
  users=qj("select coalesce(jsonb_agg(email order by email),'[]'::jsonb) from auth.users;")
  verify(users and all(e.endswith('@cercly.test') for e in users),'clean_only_synthetic_users_'+db,{'users':users})
  after_h={(f['schema'],f['signature']):f for f in json.loads(q('begin read only; set local search_path=pg_catalog; '+wrapped(QUERIES['functions'])+' commit;'))}
  before_h={(f['schema'],f['signature']) for f in catalog['functions']}
  verify(before_h<=set(after_h),'harness_removes_no_function_'+db)
  q('create extension if not exists pgtap with schema extensions;')
  return {'tables_truncated':len(targets),'seed_statements':seed,'synthetic_users':len(users)}
 def run_suites(db):
  before=json.loads(sql(ALL_DATA_FINGERPRINT_SQL,db=db).splitlines()[-1])
  out={}
  for path in sorted((ROOT/'supabase'/'tests').glob('*_test.sql')):
   if path.name in EXCLUDED_SUITES:continue
   r=subprocess.run(['podman','--remote=false','exec','-i',name,'psql','-X','-At','-h','127.0.0.1','-U','supabase_admin','-d',db,'-v','ON_ERROR_STOP=1'],input=path.read_text().encode(),capture_output=True,env=env,timeout=300)
   out[path.name]=tap_signature(r.returncode,r.stdout.decode(),r.stderr.decode())
   print('pgTAP',db,path.name,out[path.name][:2] if out[path.name][0]=='pass' else ['fail',len(out[path.name][1]),out[path.name][2][:90]],flush=True)
  verify(before==json.loads(sql(ALL_DATA_FINGERPRINT_SQL,db=db).splitlines()[-1]),'pgtap_suites_left_data_unchanged_'+db)
  return out
 stage='clean_database_build'
 sql("select count(pg_terminate_backend(pid)) from pg_stat_activity where datname='cercly_restore' and pid<>pg_backend_pid();\ncreate database cercly_limpia with template cercly_restore;",db='postgres')
 migrated_catalog={label:json.loads(sql('begin read only; set local search_path=pg_catalog; '+wrapped(x)+' commit;')) for label,x in QUERIES.items()}
 info_after=build_clean('cercly_limpia',list(source_versions)+list(ALLOWED),migrated_catalog)
 info_before=build_clean('cercly_limpia_antes',list(source_versions),catalog_before_lote)
 stage='post_migration_pgtap_before_after'
 suites_before=run_suites('cercly_limpia_antes')
 suites_after=run_suites('cercly_limpia')
 regressions,prior_failures,new_failures=evaluate_before_after(suites_before,suites_after,NEW_FEATURE_SUITES_103)
 report['post_migration_pgtap']={'before':suites_before,'after':suites_after,'prior_identical_failures':[x['suite'] for x in prior_failures],
   'clean_before':info_before,'clean_after':info_after,
   'assertions_after':sum(v[1] for v in suites_after.values() if v[0]=='pass'),'excluded':EXCLUDED_SUITES}
 print('Evaluación antes/después:',json.dumps({'regresiones':regressions,'fallos_previos_identicos':[x['suite'] for x in prior_failures],'nuevas_que_no_pasan':new_failures},ensure_ascii=False)[:6000],flush=True)
 problem_suites=sorted({x['suite'] for x in regressions+new_failures})
 if problem_suites and args.diagnostico_canales and problem_suites==sorted(CHANNEL_DIAGNOSTIC_SUITES) and all(x.get('reason')=='FAILS_DIFFERENTLY' for x in regressions):
  stage='channel_diagnostic_clean_after'
  diag_results={}
  for suite in CHANNEL_DIAGNOSTIC_SUITES:
   text=CHANNELS_ON_PREFIX+(ROOT/'supabase'/'tests'/suite).read_text()
   r=subprocess.run(['podman','--remote=false','exec','-i',name,'psql','-X','-At','-h','127.0.0.1','-U','supabase_admin','-d','cercly_limpia','-v','ON_ERROR_STOP=1'],input=text.encode(),capture_output=True,env=env,timeout=300)
   diag_results[suite]=(r.returncode,r.stdout.decode(),r.stderr.decode())
  verify(sql("select radar or geofencing or fcm from cercly_notification_private.proximidad_controles;",db='cercly_limpia').splitlines()[-1]=='f','channels_back_off_after_rollback')
  commercial_rls=json.loads(sql(COMMERCIAL_RLS_SQL,db='cercly_limpia').splitlines()[-1])
  variant_text=proximity_variant((ROOT/'supabase'/'tests'/'proximidad_validacion_entrega_test.sql').read_text())
  rv=subprocess.run(['podman','--remote=false','exec','-i',name,'psql','-X','-At','-h','127.0.0.1','-U','supabase_admin','-d','cercly_limpia','-v','ON_ERROR_STOP=1'],input=variant_text.encode(),capture_output=True,env=env,timeout=300)
  variant_result=(rv.returncode,rv.stdout.decode(),rv.stderr.decode())
  print('Variante de proximidad (canales apagados, rollback):',json.dumps({'exit':rv.returncode,'plan_completo':check_tap(variant_result[1]),
    'not_ok':sorted(int(n) for n in re.findall(r'^not ok (\d+)',variant_result[1],re.M)),'error':next((l.strip() for l in variant_result[2].splitlines() if l.startswith('ERROR:')),'')},ensure_ascii=False),flush=True)
  channel_problems=evaluate_option_a(diag_results,suites_after,variant_result,commercial_rls)
  summary={s_:{'exit':v[0],'not_ok':sorted(int(n) for n in re.findall(r'^not ok (\d+)',v[1],re.M)),'ok':len(re.findall(r'^ok \d+',v[1],re.M)),
    'error':next((l.strip() for l in v[2].splitlines() if l.startswith('ERROR:')),'')} for s_,v in diag_results.items()}
  print('Diagnóstico con canales encendidos (rollback):',json.dumps(summary,ensure_ascii=False),flush=True)
  print('Tablas comerciales/métricas y RLS:',json.dumps(commercial_rls,ensure_ascii=False),flush=True)
  verify(not channel_problems,'channel_diagnostic_meets_approved_criteria',{'problems':channel_problems,'summary':summary})
  report['channel_diagnostic']={'summary':summary,'commercial_rls':commercial_rls,'known_incompatibilities':problem_suites}
 else:
  verify(not regressions and not new_failures,'pgtap_no_regression_and_new_features_pass',{'regressions':regressions,'new_failures':new_failures,'prior':prior_failures})
 pending=['PostgREST/HTTP, Auth GoTrue, Storage y Edge no se ejercitan en este contenedor',
  'Suites de difusión y puerta Play omitidas: dependen de migraciones excluidas']
 for key in ['failed_stage','failure_category','failure_exit_code','failure_sqlstate','encrypted_diagnostic']:
  report.pop(key,None)
 report.update({'restoration':'VERIFIED','recovery_complete':True,'local_restore_checks_passed':True,
  'network':'none','historical_migrations':len(restored['migrations']),
  'checks_passed':sum(x['passed'] for x in checks),'checks_failed':sum(not x['passed'] for x in checks),
  'checks_pending':len(pending),'pending_checks':pending,'checks':checks,'attempt_id':attempt_id,
  'data_relations_verified':data_check_index,'sequences_verified':len(source['sequences']),
  'functions_verified':len(source['functions']),'triggers_verified':len(source['triggers']),
  'policies_verified':len(source['policies']),'schema_diagnostic':str(schema_diagnostic),
  'limitations':['Storage bytes excluded','External settings and secrets excluded',
  'Custom role passwords excluded','OAuth/SMTP/Auth services not exercised',
  'Encrypted Vault secrets may require platform key not provided by database dump']})
 (DEST/('restore-attempt-'+attempt_id+'.json')).write_text(json.dumps(report,indent=2)+'\n')
 (DEST/'verification-report.json').write_text(json.dumps(report,indent=2)+'\n')
 print('LOCAL_CHECKS_COMPLETE; '+json.dumps({k:report[k] for k in [
  'restoration','local_restore_checks_passed','checks_passed','checks_failed','checks_pending','data_relations_verified','sequences_verified',
  'functions_verified','triggers_verified','policies_verified','historical_migrations','rls_before','migration_rehearsal','rls_after','post_migration_pgtap']},ensure_ascii=False),flush=True)

except Exception as error:
 reason=str(error) if isinstance(error,Failure) or (isinstance(error,ValueError) and re.fullmatch(r'[A-Z_]{5,90}',str(error))) else type(error).__name__
 if not checks or checks[-1]['passed']:checks.append({'check':stage,'passed':False})
 diagnostic_path=None
 if isinstance(error,Failure) and error.error_bytes and scratch:
  try:
   private_error=scratch/'restore-error-private.txt';private_error.write_bytes(error.error_bytes);os.chmod(private_error,0o600)
   diagnostic_path=DEST/('restore-diagnostic-'+attempt_id+'.gpg')
   cipher({'operation':'encrypt_diagnostic','source':str(private_error),'target':str(diagnostic_path)})
  except Exception:diagnostic_path=None
 print('STOPPED; stage='+stage+'; reason='+reason+'; exit='+str(getattr(error,'exit_code',None))+'; SQLSTATE='+str(getattr(error,'sqlstate',None))+'; sin reintento ni cambios remotos',flush=True)
 if (DEST/'verification-report.json').exists():
  if 'report' not in locals():report=json.loads((DEST/'verification-report.json').read_text())
  report.pop('go_for_remote_migrations',None)
  report.update({'restoration':'FAILED','recovery_complete':False,'local_restore_checks_passed':False,'failed_stage':stage,'failure_category':reason,'failure_exit_code':getattr(error,'exit_code',None),'failure_sqlstate':getattr(error,'sqlstate',None)})
  report.update({'checks_passed':sum(x['passed'] for x in checks),'checks_failed':sum(not x['passed'] for x in checks),'checks':checks,'attempt_id':attempt_id,'encrypted_diagnostic':str(diagnostic_path) if diagnostic_path else None})
  (DEST/('restore-attempt-'+attempt_id+'.json')).write_text(json.dumps(report,indent=2)+'\n')
  (DEST/'verification-report.json').write_text(json.dumps(report,indent=2)+'\n')
 sys.exit(1)
finally:
 if started:subprocess.run(['podman','--remote=false','stop','--time','2',name],capture_output=True,env=env,timeout=30)
 if scratch and scratch.exists():
  if (scratch/'pgdata').exists():subprocess.run(['podman','unshare','rm','-rf',str(scratch/'pgdata')],capture_output=True,env=env,timeout=120)
  shutil.rmtree(scratch)
 try:cipher({'operation':'stop'})
 except Exception:pass
